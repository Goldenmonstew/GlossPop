import Darwin
import Foundation

enum InstantSentenceEngine: String, Sendable {
    case macOS
    case localModel

    static func choices(supportsSystemTranslation: Bool) -> [Self] {
        supportsSystemTranslation ? [.macOS, .localModel] : [.localModel]
    }

    var label: String {
        switch self {
        case .macOS: return String(localized: "macOS")
        case .localModel: return String(localized: "Local model")
        }
    }
}

struct LocalTranslationSettings: Equatable, Sendable {
    var modelPath: String? = nil
    var serverPath: String? = nil

    struct Configuration: Equatable, Sendable {
        let model: URL
        let executable: URL
    }

    private static let engineKey = "translation.instantEngine"
    private static let modelKey = "translation.localModelPath"
    private static let serverKey = "translation.llamaServerPath"

    static func engine(defaults: UserDefaults, supportsSystemTranslation: Bool) -> InstantSentenceEngine {
        let choices = InstantSentenceEngine.choices(supportsSystemTranslation: supportsSystemTranslation)
        if let rawValue = defaults.string(forKey: engineKey),
           let saved = InstantSentenceEngine(rawValue: rawValue), choices.contains(saved) {
            return saved
        }
        return supportsSystemTranslation ? .macOS : .localModel
    }

    static func setEngine(_ engine: InstantSentenceEngine, defaults: UserDefaults) {
        defaults.set(engine.rawValue, forKey: engineKey)
    }

    static func load(defaults: UserDefaults) -> Self {
        Self(modelPath: defaults.string(forKey: modelKey), serverPath: defaults.string(forKey: serverKey))
    }

    func save(defaults: UserDefaults) {
        defaults.set(modelPath, forKey: Self.modelKey)
        defaults.set(serverPath, forKey: Self.serverKey)
    }

    static let homebrewServerPaths = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]

    /// The pinned llama-server inside the app bundle, Apple silicon only. Builds made without
    /// `make llama-server` lack it and fall back to Homebrew.
    static var bundledServerPath: String? {
        guard isAppleSilicon else { return nil }
        return Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/llama-server").path
    }

    static var automaticServerPaths: [String] {
        [bundledServerPath].compactMap { $0 } + homebrewServerPaths
    }

    /// True on Apple silicon even when GlossPop itself runs under Rosetta.
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    static func usesBundledServer(_ path: String?) -> Bool {
        guard let path, let bundled = bundledServerPath else { return false }
        return path == bundled
    }

    func resolveServer(
        automaticPaths: [String] = LocalTranslationSettings.automaticServerPaths,
        isExecutable: (String) -> Bool = LocalTranslationSettings.isExecutable
    ) -> URL? {
        let paths = serverPath.map { [$0] } ?? automaticPaths
        return paths.first { $0.hasPrefix("/") && isExecutable($0) }
            .map { URL(fileURLWithPath: $0) }
    }

    func configuration(
        automaticPaths: [String] = LocalTranslationSettings.automaticServerPaths,
        isReadableModel: (String) -> Bool = LocalTranslationSettings.isReadableModel,
        isExecutable: (String) -> Bool = LocalTranslationSettings.isExecutable
    ) -> Result<Configuration, InstantSentenceTranslationUnavailable> {
        let executable = resolveServer(automaticPaths: automaticPaths, isExecutable: isExecutable)
        if serverPath != nil, executable == nil { return .failure(.localServerInvalid) }
        guard let modelPath, !modelPath.isEmpty else { return .failure(.localModelNotChosen) }
        guard modelPath.hasPrefix("/"), isReadableModel(modelPath) else { return .failure(.localModelMissing) }
        guard let executable else {
            return .failure(.localServerNotFound)
        }
        return .success(Configuration(model: URL(fileURLWithPath: modelPath), executable: executable))
    }

    static func shouldStopServer(
        running: Configuration, savedConfiguration: Configuration?,
        engine: InstantSentenceEngine, mode: SentenceTranslationMode
    ) -> Bool {
        engine != .localModel || mode == .modelOnly || running != savedConfiguration
    }

    private static func isReadableModel(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        return url.pathExtension.lowercased() == "gguf" && isRegularFile(url)
            && FileManager.default.isReadableFile(atPath: path)
    }

    private static func isExecutable(_ path: String) -> Bool {
        isRegularFile(URL(fileURLWithPath: path)) && FileManager.default.isExecutableFile(atPath: path)
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
}
