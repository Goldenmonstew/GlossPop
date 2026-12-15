import Foundation
import Observation

/// The translation model GlossPop can download for the local engine: where it lives, what state the
/// download is in, and the instant-engine setting that points at it.
@MainActor @Observable
final class LocalModelLibrary {
    enum Phase: Equatable {
        case absent(partialBytes: Int64)
        case downloading(receivedBytes: Int64)
        case verifying
        case installed
        case failed(LocalModelDownloadFailure, partialBytes: Int64)
    }

    /// What the library last wrote to the saved model path, for a Settings window that holds its own copy.
    struct ModelPathChange: Equatable {
        let serial: Int
        /// The new path, or nil when the setting was cleared.
        let path: String?
        /// The path that was cleared.
        let replacing: String?
    }

    static let shared = LocalModelLibrary(directory: defaultDirectory(), defaults: .standard)

    let artifact: LocalModelArtifact
    let directory: URL
    private(set) var phase: Phase = .absent(partialBytes: 0)
    private(set) var modelPathChange: ModelPathChange?

    @ObservationIgnored var onSettingsChange: (@MainActor () -> Void)?
    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let transport: any LocalModelTransport
    @ObservationIgnored private let availableCapacity: @Sendable (URL) -> Int64?
    @ObservationIgnored private let isDemo: Bool
    @ObservationIgnored private var worker: Task<URL, Error>?
    @ObservationIgnored private var job: Task<Void, Never>?

    init(
        artifact: LocalModelArtifact = .hyMT2, directory: URL, defaults: UserDefaults?,
        transport: any LocalModelTransport = URLSessionLocalModelTransport(),
        availableCapacity: @escaping @Sendable (URL) -> Int64? = LocalModelDownloader.volumeCapacity
    ) {
        self.artifact = artifact
        self.directory = directory
        self.defaults = defaults
        self.transport = transport
        self.availableCapacity = availableCapacity
        isDemo = false
        phase = scan()
    }

    private init(demo phase: Phase) {
        artifact = .hyMT2
        directory = URL(fileURLWithPath: "/nonexistent/GlossPop Models", isDirectory: true)
        defaults = nil
        transport = URLSessionLocalModelTransport()
        availableCapacity = { _ in nil }
        isDemo = true
        self.phase = phase
    }

    /// A fixed state for the Settings snapshot aid; it never touches the disk, defaults or network.
    static func demo(_ phase: Phase) -> LocalModelLibrary {
        LocalModelLibrary(demo: phase)
    }

    static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        let folder = VocabularyStore.applicationSupportDirectoryName(
            bundleIdentifier: Bundle.main.bundleIdentifier, isProductionIdentity: AppIdentity.isCurrentOfficialBuild
        )
        return base.appendingPathComponent(folder).appendingPathComponent("Models", isDirectory: true)
    }

    var modelURL: URL { directory.appendingPathComponent(artifact.fileName) }
    private var partialURL: URL { directory.appendingPathComponent(artifact.partialFileName) }

    var isBusy: Bool {
        switch phase {
        case .downloading, .verifying: return true
        case .absent, .installed, .failed: return false
        }
    }

    /// Bytes of a finished or partial download on disk, which Delete would free.
    var storedBytes: Int64 {
        switch phase {
        case .installed: return artifact.size
        case .absent(let partial), .failed(_, let partial): return partial
        case .downloading(let received): return received
        case .verifying: return artifact.size
        }
    }

    /// Re-reads the disk, keeping a failure on screen until the next attempt.
    func refresh() {
        guard !isDemo, job == nil else { return }
        let current = scan()
        if case .failed(let failure, _) = phase, case .absent(let partial) = current {
            phase = .failed(failure, partialBytes: partial)
        } else {
            phase = current
        }
    }

    func download() {
        guard !isDemo, job == nil else { return }
        if case .installed = scan() {
            phase = .installed
            adopt(modelURL)
            return
        }
        let downloader = LocalModelDownloader(
            artifact: artifact, directory: directory, transport: transport, availableCapacity: availableCapacity
        )
        let (events, sink) = AsyncStream.makeStream(of: LocalModelDownloader.Event.self)
        let worker = Task.detached(priority: .utility) {
            defer { sink.finish() }
            return try await downloader.run { _ = sink.yield($0) }
        }
        self.worker = worker
        phase = .downloading(receivedBytes: storedBytes)
        job = Task { [weak self] in
            for await event in events { self?.apply(event) }
            let result = await worker.result
            self?.finish(result)
        }
    }

    /// Stops the download and keeps the partial file for a later resume.
    func cancel() {
        worker?.cancel()
    }

    /// Waits for a running download to settle; tests use it to observe the final phase.
    func waitForDownload() async {
        await job?.value
    }

    func delete() {
        guard !isDemo, job == nil else { return }
        for url in [modelURL, partialURL] where FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        phase = scan()
        // A file that could not be removed stays selected, so the setting keeps matching the disk.
        if !FileManager.default.fileExists(atPath: modelURL.path) { forget(modelURL) }
    }

    private func apply(_ event: LocalModelDownloader.Event) {
        switch event {
        case .progress(let received): phase = .downloading(receivedBytes: received)
        case .verifying: phase = .verifying
        }
    }

    private func finish(_ result: Result<URL, Error>) {
        job = nil
        worker = nil
        switch result {
        case .success(let url):
            phase = .installed
            adopt(url)
        case .failure(let error):
            let partial = min(LocalModelDownloader.fileSize(at: partialURL) ?? 0, artifact.size)
            if error is CancellationError {
                phase = .absent(partialBytes: partial)
            } else {
                phase = .failed(error as? LocalModelDownloadFailure ?? .network, partialBytes: partial)
            }
        }
    }

    private func scan() -> Phase {
        if LocalModelDownloader.fileSize(at: modelURL) == artifact.size { return .installed }
        return .absent(partialBytes: min(LocalModelDownloader.fileSize(at: partialURL) ?? 0, artifact.size))
    }

    /// Points the local engine at the downloaded model.
    private func adopt(_ url: URL) {
        guard let defaults else { return }
        var settings = LocalTranslationSettings.load(defaults: defaults)
        guard settings.modelPath != url.path else { return }
        settings.modelPath = url.path
        settings.save(defaults: defaults)
        modelPathChange = ModelPathChange(serial: (modelPathChange?.serial ?? 0) + 1, path: url.path, replacing: nil)
        onSettingsChange?()
    }

    private func forget(_ url: URL) {
        guard let defaults else { return }
        var settings = LocalTranslationSettings.load(defaults: defaults)
        guard settings.modelPath == url.path else { return }
        settings.modelPath = nil
        settings.save(defaults: defaults)
        modelPathChange = ModelPathChange(serial: (modelPathChange?.serial ?? 0) + 1, path: nil, replacing: url.path)
        onSettingsChange?()
    }
}
