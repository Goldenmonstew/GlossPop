import Foundation
import XCTest
@testable import GlossPop

final class LocalTranslationSettingsTests: XCTestCase {
    func testSavedEngineFallsBackToTheDefaultAmongTheAvailableChoices() throws {
        let suite = "LocalTranslationSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(InstantSentenceEngine.choices(supportsSystemTranslation: true), [.macOS, .localModel])
        XCTAssertEqual(InstantSentenceEngine.choices(supportsSystemTranslation: false), [.localModel])
        XCTAssertEqual(LocalTranslationSettings.engine(defaults: defaults, supportsSystemTranslation: true), .macOS)
        XCTAssertEqual(LocalTranslationSettings.engine(defaults: defaults, supportsSystemTranslation: false), .localModel)

        LocalTranslationSettings.setEngine(.localModel, defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(LocalTranslationSettings.engine(defaults: reopened, supportsSystemTranslation: true), .localModel)
        LocalTranslationSettings.setEngine(.macOS, defaults: defaults)
        XCTAssertEqual(LocalTranslationSettings.engine(defaults: reopened, supportsSystemTranslation: false), .localModel)
    }

    func testLocalPathsPersistAndCanBeCleared() throws {
        let suite = "LocalTranslationSettings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LocalTranslationSettings.load(defaults: defaults), .init())
        let directory = FileManager.default.temporaryDirectory
        let chosen = LocalTranslationSettings(
            modelPath: directory.appendingPathComponent("translation model.gguf").path,
            serverPath: directory.appendingPathComponent("llama-server").path
        )
        chosen.save(defaults: defaults)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(LocalTranslationSettings.load(defaults: reopened), chosen)
        LocalTranslationSettings().save(defaults: defaults)
        XCTAssertEqual(LocalTranslationSettings.load(defaults: reopened), .init())
    }

    func testConfigurationPrefersTheChosenExecutableAndReportsAnInvalidChoice() {
        let directory = FileManager.default.temporaryDirectory
        let model = directory.appendingPathComponent("translation.gguf")
        let homebrew = directory.appendingPathComponent("homebrew/llama-server")
        let intel = directory.appendingPathComponent("intel/llama-server")
        let manual = directory.appendingPathComponent("chosen/llama-server")
        let paths = [homebrew.path, intel.path]
        var settings = LocalTranslationSettings()
        func resolve(readable: Bool, executable: [String]) -> Result<
            LocalTranslationSettings.Configuration, InstantSentenceTranslationUnavailable
        > {
            settings.configuration(automaticPaths: paths, isReadableModel: { _ in readable },
                                   isExecutable: { executable.contains($0) })
        }
        XCTAssertEqual(resolve(readable: false, executable: []), .failure(.localModelNotChosen))
        settings.modelPath = model.path
        XCTAssertEqual(resolve(readable: false, executable: []), .failure(.localModelMissing))
        XCTAssertEqual(resolve(readable: true, executable: []), .failure(.localServerNotFound))
        XCTAssertEqual(resolve(readable: true, executable: [intel.path]), .success(.init(model: model, executable: intel)))
        XCTAssertEqual(resolve(readable: true, executable: [intel.path, homebrew.path]),
                       .success(.init(model: model, executable: homebrew)))
        settings.serverPath = manual.path
        XCTAssertEqual(resolve(readable: true, executable: [manual.path]), .success(.init(model: model, executable: manual)))
        XCTAssertEqual(resolve(readable: true, executable: [manual.path, intel.path, homebrew.path]),
                       .success(.init(model: model, executable: manual)))
        XCTAssertEqual(resolve(readable: true, executable: [homebrew.path]), .failure(.localServerInvalid))
        XCTAssertEqual(resolve(readable: false, executable: [homebrew.path]), .failure(.localServerInvalid))
    }

    func testRunningServerStopsOnlyWhenSavedSettingsNoLongerSelectIt() {
        let directory = FileManager.default.temporaryDirectory
        let model = directory.appendingPathComponent("translation.gguf")
        let executable = directory.appendingPathComponent("llama-server")
        let running = LocalTranslationSettings.Configuration(model: model, executable: executable)
        func shouldStop(
            _ saved: LocalTranslationSettings.Configuration?, engine: InstantSentenceEngine = .localModel,
            mode: SentenceTranslationMode = .instantFirst
        ) -> Bool {
            LocalTranslationSettings.shouldStopServer(
                running: running, savedConfiguration: saved, engine: engine, mode: mode
            )
        }
        XCTAssertFalse(shouldStop(running))
        XCTAssertFalse(shouldStop(running, mode: .offlineOnly))
        XCTAssertTrue(shouldStop(running, engine: .macOS))
        XCTAssertTrue(shouldStop(running, mode: .modelOnly))
        XCTAssertTrue(shouldStop(nil))
        XCTAssertTrue(shouldStop(.init(model: directory.appendingPathComponent("new.gguf"), executable: executable)))
        XCTAssertTrue(shouldStop(.init(model: model, executable: directory.appendingPathComponent("another-server"))))
    }

    func testEveryLocalFailureNamesTheReasonAndOffersGlossPopSettings() {
        let titles: [(InstantSentenceTranslationUnavailable, String)] = [
            (.localModelNotChosen, String(localized: "No local model file chosen.")),
            (.localModelMissing, String(localized: "The local model file is missing or unreadable.")),
            (.localServerNotFound, String(localized: "llama-server wasn't found.")),
            (.localServerInvalid, String(localized: "The chosen llama-server is missing or not executable.")),
            (.localServerStartFailed, String(localized: "llama-server couldn't start.")),
            (.localServerNotReady, String(localized: "llama-server didn't become ready in time.")),
            (.localRequestFailed, String(localized: "Local model translation failed.")),
            (.unsupportedPair, String(localized: "This language pair isn't supported.")),
        ]
        for (reason, title) in titles {
            XCTAssertEqual(SentenceTranslationPolicy.unavailableCard(for: reason).title, title)
            XCTAssertEqual(SentenceTranslationPolicy.settingsDestination(for: reason), .glossPop)
        }
    }
}

final class LocalTranslationServerPathTests: XCTestCase {
    func testAutomaticSearchTriesTheBundledServerBeforeHomebrewOnAppleSilicon() throws {
        let homebrew = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
        XCTAssertEqual(LocalTranslationSettings.homebrewServerPaths, homebrew)
        guard LocalTranslationSettings.isAppleSilicon else {
            XCTAssertNil(LocalTranslationSettings.bundledServerPath)
            XCTAssertEqual(LocalTranslationSettings.automaticServerPaths, homebrew)
            return
        }
        let bundled = try XCTUnwrap(LocalTranslationSettings.bundledServerPath)
        XCTAssertEqual(bundled, Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/llama-server").path)
        XCTAssertEqual(LocalTranslationSettings.automaticServerPaths, [bundled] + homebrew)
        XCTAssertTrue(LocalTranslationSettings.usesBundledServer(bundled))
        XCTAssertFalse(LocalTranslationSettings.usesBundledServer(homebrew[0]))
        XCTAssertFalse(LocalTranslationSettings.usesBundledServer(nil))

        let settings = LocalTranslationSettings(modelPath: nil, serverPath: nil)
        XCTAssertEqual(settings.resolveServer(isExecutable: { $0 == bundled || $0 == homebrew[0] })?.path, bundled)
        XCTAssertEqual(settings.resolveServer(isExecutable: { $0 == homebrew[0] })?.path, homebrew[0])
    }
}
