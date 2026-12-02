import Darwin
import Foundation

struct LocalServerCommand: Equatable, Sendable {
    static let contextSize = 8_192

    let configuration: LocalTranslationSettings.Configuration
    let port: UInt16
    let keyFile: URL
    let modelID: String
    let webUIFlag: String?

    var arguments: [String] {
        [
            "-m", configuration.model.path, "--host", "127.0.0.1", "--port", String(port),
            "--api-key-file", keyFile.path, "--alias", modelID,
            "--sleep-idle-seconds", "600", "-ngl", "99", "-c", String(Self.contextSize), "-np", "1", "--log-disable",
        ] + [webUIFlag].compactMap { $0 }
    }

    static func webUIFlag(in help: String) -> String? {
        let words = help.split { $0.isWhitespace || $0 == "," }
        return ["--no-webui", "--no-ui"].first { words.contains(Substring($0)) }
    }
}

struct LocalServerProcessIdentity: Codable, Equatable {
    let pid: Int32
    let startedSeconds: UInt64
    let startedMicroseconds: UInt64
    let executablePath: String
}

struct LocalServerRecord: Codable, Equatable {
    let identity: LocalServerProcessIdentity
    let keyPath: String

    func identifies(_ process: LocalServerProcessIdentity, arguments: [String], keyFile: URL) -> Bool {
        guard identity.pid > 1, identity == process, keyPath == keyFile.path,
              let flag = arguments.firstIndex(of: "--api-key-file"),
              arguments.indices.contains(flag + 1) else { return false }
        return arguments[flag + 1] == keyPath
    }
}

@MainActor
protocol LocalServerChild: AnyObject {
    var pid: Int32 { get }
    var isRunning: Bool { get }
    var exitedSuccessfully: Bool { get }
    func send(signal: Int32)
}

extension LocalServerChild {
    func stop(
        now: () -> ContinuousClock.Instant = { ContinuousClock().now },
        pause: () -> Void = { Thread.sleep(forTimeInterval: 0.01) }
    ) -> Bool {
        for signal in [SIGTERM, SIGKILL] {
            guard isRunning else { return true }
            send(signal: signal)
            if waitForLocalServerExit(isRunning: { isRunning }, now: now, pause: pause) { return true }
        }
        return false
    }
}

private func waitForLocalServerExit(
    isRunning: () -> Bool,
    now: () -> ContinuousClock.Instant = { ContinuousClock().now },
    pause: () -> Void = { Thread.sleep(forTimeInterval: 0.01) }
) -> Bool {
    let deadline = now().advanced(by: .milliseconds(150))
    while isRunning() && now() < deadline { pause() }
    return !isRunning()
}

@MainActor
protocol LocalServerProcesses {
    func launch(executable: URL, arguments: [String], standardOutput: FileHandle) throws -> any LocalServerChild
    func identity(pid: Int32) -> LocalServerProcessIdentity?
    func arguments(pid: Int32) -> [String]?
    func exists(pid: Int32) -> Bool
    func stopStale(pid: Int32) throws
}

@MainActor
struct DarwinLocalServerProcesses: LocalServerProcesses {
    private final class Child: LocalServerChild {
        let process: Process

        init(_ process: Process) { self.process = process }

        var pid: Int32 { process.processIdentifier }
        var isRunning: Bool { process.isRunning }
        var exitedSuccessfully: Bool {
            !process.isRunning && process.terminationReason == .exit && process.terminationStatus == 0
        }

        func send(signal: Int32) {
            _ = kill(process.processIdentifier, signal)
        }
    }

    func launch(executable: URL, arguments: [String], standardOutput: FileHandle) throws -> any LocalServerChild {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = standardOutput
        process.standardError = FileHandle.nullDevice
        process.environment = ProcessInfo.processInfo.environment.filter { key, _ in
            !key.hasPrefix("LLAMA_ARG_") && !key.hasPrefix("LLAMA_LOG_")
        }
        try process.run()
        return Child(process)
    }

    func identity(pid: Int32) -> LocalServerProcessIdentity? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard pid > 1, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_uid == getuid() else { return nil }
        var path = [UInt8](repeating: 0, count: 4096)
        let bytes = path.withUnsafeMutableBytes { buffer in
            proc_pidpath(pid, buffer.baseAddress, UInt32(buffer.count))
        }
        guard bytes > 0 else { return nil }
        let executable = String(decoding: path.prefix { $0 != 0 }, as: UTF8.self)
        return LocalServerProcessIdentity(
            pid: pid, startedSeconds: info.pbi_start_tvsec, startedMicroseconds: info.pbi_start_tvusec,
            executablePath: URL(fileURLWithPath: executable).resolvingSymlinksInPath().path
        )
    }

    func arguments(pid: Int32) -> [String]? {
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        let nameCount = u_int(name.count)
        var size = 0
        guard sysctl(&name, nameCount, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: size)
        let status = bytes.withUnsafeMutableBytes { buffer in
            sysctl(&name, nameCount, buffer.baseAddress, &size, nil, 0)
        }
        guard status == 0 else { return nil }
        return Self.decodeArguments(bytes.prefix(size))
    }

    static func decodeArguments(_ bytes: ArraySlice<UInt8>) -> [String]? {
        let countSize = MemoryLayout<Int32>.size
        guard bytes.count > countSize else { return nil }
        let count = bytes.withUnsafeBufferPointer {
            Int(UnsafeRawBufferPointer($0).loadUnaligned(as: Int32.self))
        }
        guard count > 0, count <= bytes.count else { return nil }
        // Darwin prefixes argv with argc, the executable path and NUL padding.
        guard let endOfPath = bytes.dropFirst(countSize).firstIndex(of: 0) else { return nil }
        var remaining = bytes[bytes.index(after: endOfPath)...].drop(while: { $0 == 0 })
        var arguments: [String] = []
        for _ in 0..<count {
            guard let end = remaining.firstIndex(of: 0) else { return nil }
            arguments.append(String(decoding: remaining[..<end], as: UTF8.self))
            remaining = remaining[remaining.index(after: end)...]
        }
        return arguments
    }

    func exists(pid: Int32) -> Bool {
        pid > 1 && (kill(pid, 0) == 0 || errno == EPERM)
    }

    func stopStale(pid: Int32) throws {
        guard kill(pid, SIGKILL) == 0 || errno == ESRCH,
              waitForLocalServerExit(isRunning: { exists(pid: pid) }) else {
            throw InstantSentenceTranslationUnavailable.localServerStartFailed
        }
    }
}

protocol LocalServerProvisioning: Sendable {
    func freePort() throws -> UInt16
    func makeKey() throws -> String
}

struct DarwinLocalServerProvisioning: LocalServerProvisioning {
    func freePort() throws -> UInt16 {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                guard bind(descriptor, socketAddress, length) == 0 else { return -1 as Int32 }
                return getsockname(descriptor, socketAddress, &length)
            }
        }
        guard status == 0 else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
        return UInt16(bigEndian: address.sin_port)
    }

    func makeKey() throws -> String {
        UUID().uuidString + UUID().uuidString
    }
}

@MainActor
protocol LocalServerFiles {
    var keyURL: URL { get }
    func prepare() throws
    func openHelpOutput() throws -> FileHandle
    func readHelp() throws -> String
    func writeKey(_ key: String) throws
    func readRecord() throws -> LocalServerRecord?
    func writeRecord(_ record: LocalServerRecord) throws
    func removeArtifacts() throws
}

@MainActor
struct PrivateLocalServerFiles: LocalServerFiles {
    let directory: URL
    var keyURL: URL { directory.appendingPathComponent("api-key") }
    private var pidURL: URL { directory.appendingPathComponent("server.json") }
    private var helpURL: URL { directory.appendingPathComponent("help") }

    func prepare() throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try checkPrivateDirectory()
    }

    private func checkPrivateDirectory() throws {
        var info = stat()
        guard lstat(directory.path, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR), info.st_mode & 0o077 == 0,
              info.st_uid == getuid() else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
    }

    func openHelpOutput() throws -> FileHandle {
        try openPrivateFile(helpURL)
    }

    func readHelp() throws -> String {
        let handle = try FileHandle(forReadingFrom: helpURL)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 512 * 1024) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func writeKey(_ key: String) throws {
        let handle = try openPrivateFile(keyURL)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data((key + "\n").utf8))
    }

    private func openPrivateFile(_ url: URL) throws -> FileHandle {
        try checkPrivateDirectory()
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw InstantSentenceTranslationUnavailable.localServerStartFailed }
        guard fchmod(descriptor, 0o600) == 0 else {
            close(descriptor)
            throw InstantSentenceTranslationUnavailable.localServerStartFailed
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func readRecord() throws -> LocalServerRecord? {
        guard FileManager.default.fileExists(atPath: directory.path) else { return nil }
        try checkPrivateDirectory()
        guard FileManager.default.fileExists(atPath: pidURL.path) else { return nil }
        return try JSONDecoder().decode(LocalServerRecord.self, from: Data(contentsOf: pidURL))
    }

    func writeRecord(_ record: LocalServerRecord) throws {
        try JSONEncoder().encode(record).write(to: pidURL, options: .atomic)
    }

    func removeArtifacts() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try checkPrivateDirectory()
        for url in [keyURL, helpURL, pidURL] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}
