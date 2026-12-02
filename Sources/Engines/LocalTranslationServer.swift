import Darwin
import Foundation

struct LocalServerConnection: Equatable, Sendable {
    let port: UInt16
    let key: String
    let modelID: String

    func request(path: String, timeout: TimeInterval) -> URLRequest {
        // The port is assigned by the kernel and the host is fixed.
        let url = URL(string: "http://127.0.0.1:\(port)\(path)")!
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }
}

protocol LocalTranslationHTTP: Sendable {
    func isReady(_ connection: LocalServerConnection) async -> Bool
    func data(for request: URLRequest) async throws -> Data
    func frames(for request: URLRequest) -> AsyncThrowingStream<SSEFrame, Error>
}

struct LoopbackTranslationHTTP: LocalTranslationHTTP {
    private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [
            "HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0, "ProxyAutoConfigEnable": 0,
            "ProxyAutoDiscoveryEnable": 0,
        ]
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    func isReady(_ connection: LocalServerConnection) async -> Bool {
        do {
            _ = try await data(for: connection.request(path: "/health", timeout: 0.4))

            // The listener can lose the port race between allocation and server launch.
            let response = try await data(for: connection.request(path: "/v1/models", timeout: 0.4))
            struct Models: Decodable {
                struct Model: Decodable { let id: String }
                let data: [Model]
            }
            return try JSONDecoder().decode(Models.self, from: response).data.contains { $0.id == connection.modelID }
        } catch {
            return false
        }
    }

    func data(for request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw InstantSentenceTranslationUnavailable.localRequestFailed
        }
        return data
    }

    func frames(for request: URLRequest) -> AsyncThrowingStream<SSEFrame, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    defer { bytes.task.cancel() }
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw InstantSentenceTranslationUnavailable.localRequestFailed
                    }
                    streaming: for try await line in bytes.lines {
                        let frame = SSE.parse(line: line)
                        if frame == .ignore { continue }
                        continuation.yield(frame)
                        switch frame {
                        case .done, .error, .lengthLimit: break streaming
                        case .delta, .ignore: break
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

@MainActor
protocol LocalServerClock {
    var now: ContinuousClock.Instant { get }
    func sleep(until deadline: ContinuousClock.Instant) async throws
}

struct ContinuousLocalServerClock: LocalServerClock {
    var now: ContinuousClock.Instant { ContinuousClock().now }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await ContinuousClock().sleep(until: deadline)
    }
}

@MainActor
protocol LocalTranslationServing: Sendable {
    func connection(
        for configuration: LocalTranslationSettings.Configuration, deadline: ContinuousClock.Instant
    ) async throws -> LocalServerConnection
}

@MainActor
final class LocalTranslationServer: LocalTranslationServing {
    private struct Startup {
        let id: UUID
        let configuration: LocalTranslationSettings.Configuration
        let deadline: ContinuousClock.Instant
        let task: Task<Void, Never>
        var waiters: [CheckedContinuation<LocalServerConnection, Error>]

        func resumeWaiters(with result: Result<LocalServerConnection, Error>) {
            for waiter in waiters { waiter.resume(with: result) }
        }
    }

    private let processes: any LocalServerProcesses
    private let files: any LocalServerFiles
    private let provisioning: any LocalServerProvisioning
    private let http: any LocalTranslationHTTP
    private let clock: any LocalServerClock
    private var child: (any LocalServerChild)?
    private var startup: Startup?
    private var ready: (LocalTranslationSettings.Configuration, LocalServerConnection)?
    private var ownsArtifacts = false

    var activeConfiguration: LocalTranslationSettings.Configuration? {
        ready?.0 ?? startup?.configuration
    }

    init(
        processes: any LocalServerProcesses, files: any LocalServerFiles,
        provisioning: any LocalServerProvisioning, http: any LocalTranslationHTTP, clock: any LocalServerClock
    ) {
        self.processes = processes
        self.files = files
        self.provisioning = provisioning
        self.http = http
        self.clock = clock
    }

    static func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let directory = VocabularyStore.applicationSupportDirectoryName(
            bundleIdentifier: Bundle.main.bundleIdentifier, isProductionIdentity: AppIdentity.isCurrentOfficialBuild
        )
        return base.appendingPathComponent(directory).appendingPathComponent("Local Translation", isDirectory: true)
    }

    static func cleanUpOrphanedDemos(in directory: URL) {
        let processes = DarwinLocalServerProcesses()
        guard let folders = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]
        ) else { return }
        for folder in folders {
            let parts = folder.lastPathComponent.split(separator: "-", maxSplits: 2)
            guard parts.count == 3, parts[0] == "demo", let owner = Int32(parts[1]), owner > 1,
                  UUID(uuidString: String(parts[2])) != nil, !processes.exists(pid: owner) else { continue }
            removeDemoDirectory(folder, processes: processes)
        }
    }

    static func removeDemoDirectory(_ directory: URL, processes: any LocalServerProcesses = DarwinLocalServerProcesses()) {
        do {
            try cleanUpStaleServer(processes: processes, files: PrivateLocalServerFiles(directory: directory))
            // rmdir preserves the directory if it contains anything beyond the run artefacts.
            _ = rmdir(directory.path)
        } catch {
            return
        }
    }

    func cleanUpPreviousServer() {
        try? Self.cleanUpStaleServer(processes: processes, files: files)
    }

    static func cleanUpStaleServer(processes: any LocalServerProcesses, files: any LocalServerFiles) throws {
        if let record = try files.readRecord(), processes.exists(pid: record.identity.pid) {
            let pid = record.identity.pid
            guard let process = processes.identity(pid: pid) else {
                if processes.exists(pid: pid) { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
                try files.removeArtifacts()
                return
            }
            if process == record.identity {
                guard let arguments = processes.arguments(pid: pid) else {
                    if processes.exists(pid: pid) { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
                    try files.removeArtifacts()
                    return
                }
                if record.identifies(process, arguments: arguments, keyFile: files.keyURL),
                   processes.identity(pid: pid) == process {
                    try processes.stopStale(pid: pid)
                }
            }
        }
        try files.removeArtifacts()
    }

    func connection(
        for configuration: LocalTranslationSettings.Configuration, deadline: ContinuousClock.Instant
    ) async throws -> LocalServerConnection {
        try Task.checkCancellation()
        if let (current, connection) = ready, current == configuration, child?.isRunning == true {
            return connection
        }
        return try await withCheckedThrowingContinuation { waiter in
            if let current = startup, current.configuration == configuration, clock.now < current.deadline {
                startup?.waiters.append(waiter)
                return
            }
            guard stop() else {
                waiter.resume(throwing: InstantSentenceTranslationUnavailable.localServerStartFailed)
                return
            }

            let id = UUID()
            let task = Task<Void, Never> {
                let result: Result<LocalServerConnection, Error>
                do {
                    result = .success(try await start(configuration, deadline: deadline))
                } catch {
                    result = .failure(error)
                }
                guard let current = startup, current.id == id else { return }
                startup = nil
                switch result {
                case .success(let connection): ready = (configuration, connection)
                case .failure: stop()
                }
                current.resumeWaiters(with: result)
            }
            startup = Startup(id: id, configuration: configuration, deadline: deadline, task: task, waiters: [waiter])
        }
    }

    @discardableResult
    func stop() -> Bool {
        let interrupted = startup
        startup = nil
        ready = nil
        // A cancelled worker may still be suspended in a readiness probe or a sleep.
        interrupted?.resumeWaiters(with: .failure(CancellationError()))
        interrupted?.task.cancel()
        guard child?.stop() != false else { return false }
        child = nil
        if ownsArtifacts {
            try? files.removeArtifacts()
            ownsArtifacts = false
        }
        return true
    }

    private func start(
        _ configuration: LocalTranslationSettings.Configuration, deadline: ContinuousClock.Instant
    ) async throws -> LocalServerConnection {
        try checkDeadline(deadline)
        try Self.cleanUpStaleServer(processes: processes, files: files)
        try files.prepare()
        ownsArtifacts = true

        let output = try files.openHelpOutput()
        let probe: any LocalServerChild
        do {
            defer { try? output.close() }
            probe = try processes.launch(executable: configuration.executable, arguments: ["--help"], standardOutput: output)
        }
        child = probe
        while probe.isRunning { try await pause(until: deadline) }
        try checkDeadline(deadline)
        guard probe.exitedSuccessfully else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
        let webUIFlag = LocalServerCommand.webUIFlag(in: try files.readHelp())

        let connection = try LocalServerConnection(
            port: provisioning.freePort(), key: provisioning.makeKey(), modelID: UUID().uuidString
        )
        try files.writeKey(connection.key)
        let command = LocalServerCommand(
            configuration: configuration, port: connection.port, keyFile: files.keyURL,
            modelID: connection.modelID, webUIFlag: webUIFlag
        )
        let server = try processes.launch(
            executable: configuration.executable, arguments: command.arguments, standardOutput: .nullDevice
        )
        child = server
        guard let identity = processes.identity(pid: server.pid),
              identity.executablePath == configuration.executable.resolvingSymlinksInPath().path else {
            throw InstantSentenceTranslationUnavailable.localServerStartFailed
        }
        try files.writeRecord(LocalServerRecord(identity: identity, keyPath: files.keyURL.path))

        while true {
            try checkDeadline(deadline)
            guard server.isRunning else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
            let attemptDeadline = min(deadline, clock.now.advanced(by: .milliseconds(800)))
            let healthy = await checkReadiness(connection, until: attemptDeadline)
            try checkDeadline(deadline)
            if healthy, server.isRunning { return connection }
            try await pause(until: deadline)
        }
    }

    private func checkReadiness(_ connection: LocalServerConnection, until deadline: ContinuousClock.Instant) async -> Bool {
        // The request's idle timeout can reset on each byte, so the exchange needs an absolute deadline.
        let (results, complete) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let timeout = Task { [clock] in
            try? await clock.sleep(until: deadline)
            _ = complete.yield(false)
        }
        let probe = Task { [http] in
            guard !Task.isCancelled else { return }
            _ = complete.yield(await http.isReady(connection))
        }
        defer {
            complete.finish()
            timeout.cancel()
            probe.cancel()
        }
        let healthy = await withTaskCancellationHandler {
            var iterator = results.makeAsyncIterator()
            return await iterator.next() ?? false
        } onCancel: {
            complete.finish()
        }
        return healthy && clock.now < deadline
    }

    private func checkDeadline(_ deadline: ContinuousClock.Instant) throws {
        let now = clock.now
        try Task.checkCancellation()
        guard now < deadline else { throw InstantSentenceTranslationUnavailable.localServerNotReady }
    }

    private func pause(until deadline: ContinuousClock.Instant) async throws {
        try checkDeadline(deadline)
        try await clock.sleep(until: min(deadline, clock.now.advanced(by: .milliseconds(100))))
        try checkDeadline(deadline)
    }
}
