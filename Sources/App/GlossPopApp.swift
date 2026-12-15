import AppKit
import AVFAudio
import Carbon.HIToolbox
import Darwin
import Dispatch
import Observation
import Sparkle

// GlossPop app entry and AppDelegate: launch, status menu, hotkey, and the capture → dictionary /
// translation / sentence-analysis flow that fills the non-activating result card near the cursor.

struct AppLaunchMode: Equatable {
    private static let demoWordFlag = "--demo-word"
    private static let demoTranslationFlag = "--demo-translate"
    private static let demoTranslationReportFlag = "--demo-translate-report"
    private static let demoLocalModelFlag = "--demo-local-model"
    private static let demoLlamaServerFlag = "--demo-llama-server"
    private static let demoTargetFlag = "--demo-target"
    private static let settingsSnapshotFlag = "--settings-snapshot"
    private static let speechSelfTestFlag = "--self-test-speech"
    private static let tokenLayoutMeasurementFlag = "--measure-token-layout"
    private static let demoEntryFlags: Set<String> = [
        "--demo-card",
        "--demo-sentence",
        demoWordFlag,
        demoTranslationFlag,
        demoTranslationReportFlag,
        demoLocalModelFlag,
        demoLlamaServerFlag,
        demoTargetFlag,
        "--demo-vocabulary",
        "--demo-vocabulary-empty",
        "--demo-vocabulary-small",
        "--demo-vocabulary-export",
        "--demo-vocabulary-recovery",
        "--demo-vocabulary-clear",
    ]

    let isDemo: Bool
    let demoWord: String?
    let demoTranslation: String?
    let demoTranslationReportDirectory: String?
    let demoLocalModelPath: String?
    let demoLlamaServerPath: String?
    let demoTarget: String?
    let demoTranslationError: String?
    let settingsDemo: SettingsAssessmentDemo?
    let settingsSnapshotPath: String?
    let settingsSnapshotError: String?
    let mutesSpeech: Bool
    let allowsSentenceAutoRead: Bool
    let speechSelfTestDirectory: String?
    let refusesSpeechSelfTest: Bool
    let tokenLayoutMeasurementDirectory: String?
    let refusesTokenLayoutMeasurement: Bool

    init(arguments: [String]) {
        speechSelfTestDirectory = Self.value(after: Self.speechSelfTestFlag, in: arguments).flatMap { directory in
            directory.hasPrefix("-") ? nil : directory
        }
        refusesSpeechSelfTest = speechSelfTestDirectory == nil && arguments.contains(Self.speechSelfTestFlag)
        let measuresTokenLayout = arguments.contains(Self.tokenLayoutMeasurementFlag)
        tokenLayoutMeasurementDirectory = Self.verificationValue(after: Self.tokenLayoutMeasurementFlag, in: arguments)
        refusesTokenLayoutMeasurement = measuresTokenLayout && tokenLayoutMeasurementDirectory == nil
        settingsDemo = SettingsAssessmentDemo(arguments: arguments)
        isDemo = measuresTokenLayout || speechSelfTestDirectory != nil || settingsDemo != nil
            || arguments.contains { Self.demoEntryFlags.contains($0) }
        demoWord = Self.demoWordArgument(in: arguments)
        let translation = Self.value(after: Self.demoTranslationFlag, in: arguments)
        let report = Self.value(after: Self.demoTranslationReportFlag, in: arguments).flatMap { directory in
            directory.hasPrefix("-") ? nil : directory
        }
        demoTranslation = translation
        demoTranslationReportDirectory = report
        demoLocalModelPath = Self.verificationValue(after: Self.demoLocalModelFlag, in: arguments)
        demoLlamaServerPath = Self.verificationValue(after: Self.demoLlamaServerFlag, in: arguments)
        demoTarget = Self.verificationValue(after: Self.demoTargetFlag, in: arguments)
        let options = [
            (Self.demoLocalModelFlag, demoLocalModelPath, "a GGUF path"),
            (Self.demoLlamaServerFlag, demoLlamaServerPath, "an executable path"),
            (Self.demoTargetFlag, demoTarget, "a language code"),
        ]
        if translation == nil, arguments.contains(Self.demoTranslationFlag) {
            demoTranslationError = "--demo-translate requires source text."
        } else if report == nil, arguments.contains(Self.demoTranslationReportFlag) {
            demoTranslationError = "--demo-translate-report requires an output directory."
        } else if report != nil, translation == nil {
            demoTranslationError = "--demo-translate-report requires --demo-translate <text>."
        } else if let (flag, _, description) = options.first(where: { arguments.contains($0.0) && $0.1 == nil }) {
            demoTranslationError = "\(flag) requires \(description)."
        } else if translation == nil, let (flag, _, _) = options.first(where: { $0.1 != nil }) {
            demoTranslationError = "\(flag) requires --demo-translate <text>."
        } else if demoLlamaServerPath != nil, demoLocalModelPath == nil {
            demoTranslationError = "--demo-llama-server requires --demo-local-model <path>."
        } else {
            demoTranslationError = nil
        }
        let snapshotPath = Self.value(after: Self.settingsSnapshotFlag, in: arguments).flatMap { path in
            path.hasPrefix("-") ? nil : path
        }
        if snapshotPath == nil, arguments.contains(Self.settingsSnapshotFlag) {
            settingsSnapshotError = "--settings-snapshot requires a PNG path."
        } else if snapshotPath != nil, settingsDemo == nil {
            settingsSnapshotError = "--settings-snapshot requires a --demo-settings-* flag."
        } else {
            settingsSnapshotError = nil
        }
        settingsSnapshotPath = settingsSnapshotError == nil ? snapshotPath : nil
        mutesSpeech = measuresTokenLayout || speechSelfTestDirectory != nil
            || translation != nil || arguments.contains("--mute-speech")
        allowsSentenceAutoRead = !isDemo && !mutesSpeech && !refusesSpeechSelfTest
            && !arguments.contains("--render-card") && !arguments.contains("--open-settings")
    }

    static func demoWordArgument(in arguments: [String]) -> String? {
        value(after: demoWordFlag, in: arguments)
    }

    private static func value(after name: String, in arguments: [String]) -> String? {
        guard let flag = arguments.firstIndex(of: name), arguments.indices.contains(flag + 1) else { return nil }
        let text = arguments[flag + 1]
        guard !text.hasPrefix("--"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    private static func verificationValue(after name: String, in arguments: [String]) -> String? {
        value(after: name, in: arguments).flatMap { $0.hasPrefix("-") ? nil : $0 }
    }

    var allowsAIWordLookup: Bool { !isDemo }

    func wordDictionaryMode(saved: DictionaryMode) -> DictionaryMode {
        allowsAIWordLookup ? saved : .offline
    }

    func selectionKind(classifiedAs kind: InputKind) -> InputKind {
        if demoTranslation != nil { return .sentence }
        return demoWord != nil && kind == .sentence ? .phrase : kind
    }

    func sentenceTranslationPlan(saved: SentenceTranslationMode) -> SentenceTranslationPolicy.Plan {
        if demoTranslation != nil { return .instantOnly }
        return SentenceTranslationPolicy.plan(mode: isDemo ? .modelOnly : saved)
    }

    var demoTranslationEngine: InstantSentenceEngine { demoLocalModelPath == nil ? .macOS : .localModel }
    var demoTranslationReportTimeout: Duration { .seconds(demoTranslationEngine == .localModel ? 60 : 30) }
    var monitorsPanelDismissal: Bool {
        // Dismissal cancels the translation before the demo can write its report.
        tokenLayoutMeasurementDirectory == nil && speechSelfTestDirectory == nil
            && demoTranslationReportDirectory == nil
    }
}

enum AppLifecycleDisposition: Equatable {
    case run
    case remainIdleForXCTest
    case terminateDetachedTestHost
}

struct AppRuntimeGuard {
    static func lifecycleDisposition(
        isXCTestLoaded: Bool,
        isTestHostBuild: Bool
    ) -> AppLifecycleDisposition {
        if isXCTestLoaded { return .remainIdleForXCTest }
        if isTestHostBuild { return .terminateDetachedTestHost }
        return .run
    }
}

@main
enum GlossPopApp {
    @MainActor static func main() {
        let launchMode = AppLaunchMode(arguments: CommandLine.arguments)
        if launchMode.refusesTokenLayoutMeasurement {
            FileHandle.standardError.write(Data("--measure-token-layout requires an output directory.\n".utf8))
            Darwin.exit(EXIT_FAILURE)
        }
        if launchMode.refusesSpeechSelfTest {
            FileHandle.standardError.write(Data("--self-test-speech requires an output directory.\n".utf8))
            Darwin.exit(EXIT_FAILURE)
        }
        if let error = launchMode.demoTranslationError ?? launchMode.settingsSnapshotError {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            Darwin.exit(EXIT_FAILURE)
        }
        if launchMode.tokenLayoutMeasurementDirectory != nil {
            // Enforce the deadline even if synchronous rendering blocks the main actor.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + .seconds(120)) {
                Darwin._exit(124)
            }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate(launchMode: launchMode)
        app.delegate = delegate            // NSApplication.delegate is weak…
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {   // …so keep it alive past ARC's last-use release
            app.run()
        }
    }
}

// Dev aid: vivid stripes for --demo-card screenshots (proves the card's behind-window blur).
private final class DemoStripesView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let colors: [NSColor] = [.systemRed, .systemOrange, .systemYellow, .systemGreen, .systemBlue, .systemPurple]
        let stripe = bounds.width / CGFloat(colors.count)
        for (i, c) in colors.enumerated() {
            c.setFill()
            NSRect(x: CGFloat(i) * stripe, y: 0, width: stripe, height: bounds.height).fill()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static var hotKeyDisplay: String { HotKeyConfig.displayString }

    private var statusItem: NSStatusItem?
    private var sourceAppBeforeMenu: NSRunningApplication?   // last non-self frontmost app, for menu-triggered capture
    private var hotKey: HotKey?
    // Created on first use, so an XCTest host never builds a synthesiser.
    private var speechController: SpeechController<CardSpeechID>?
    private var speech: SpeechController<CardSpeechID> {
        if let speechController { return speechController }
        let build = Self.speechUtteranceBuilder(muted: launchMode.mutesSpeech)
        let created: SpeechController<CardSpeechID>
        if launchMode.speechSelfTestDirectory != nil {
            created = SpeechController(makeUtterance: { [weak self] input in
                let utterance = build(input)
                self?.speechSelfTest?.recordUtterance(input, utterance: utterance)
                return utterance
            })
        } else if launchMode.demoTranslation != nil {
            created = SpeechController(
                synthesiser: SilentSpeechSynthesiser(),
                makeUtterance: build,
                calibrator: SilentSampleRenderer.isolatedCalibrator(),
                notificationCenter: NotificationCenter()
            )
        } else {
            created = SpeechController(makeUtterance: build)
        }
        speechController = created
        return created
    }

    static func speechUtteranceBuilder(muted: Bool) -> SpeechUtteranceBuilder {
        { input in
            let utterance = SpeechUtteranceFactory.utterance(for: input)
            if muted { utterance.volume = 0 }
            return utterance
        }
    }

    private lazy var panel: TranslatePanelController = {
        let controller = TranslatePanelController(speech: speech, monitorsDismissal: launchMode.monitorsPanelDismissal)
        // Demo cards and the speech self-test click both accents' speakers, whatever this Mac's setting is.
        if launchMode.isDemo { controller.model.accentDisplay = { .both } }
        return controller
    }()
    private var speechSelfTest: SpeechSelfTest?
    private var pronunciationLookup: Task<Void, Never>?
    private var lastAutoPlayedCardID: UUID?
    private var lastAutoReadCardID: UUID?
    private var pendingAutoReadGeneration: UInt64?
    private var wordLookup: Task<Void, Never>?
    private var defaultsObservation: NotificationObservation?
    private var lastPassageSettings: PassageSpans.Settings?
    private let fmEngine = FoundationModelsEngine()
    private let systemSentenceTranslator: any SystemSentenceTranslating = AppleSentenceTranslator()
    private lazy var localTranslationHTTP = LoopbackTranslationHTTP()
    private var localTranslationServer: LocalTranslationServer?
    private weak var localInstantStage: SentenceInstantStage?
    private var localServerTerminationSignals: [any DispatchSourceSignal] = []
    private var terminatingFromSignal = false
    private var demoServerDirectory: URL?
    private var demoReportDeadline: Task<Void, Never>?
    private var notifiedDownloadPairs: Set<SentenceTranslationPolicy.LanguagePair> = []
    private let settingsController = SettingsWindowController()
    private let launchMode: AppLaunchMode
    private lazy var vocabularyStore = launchMode.isDemo
        ? VocabularyStore.transient()
        : VocabularyStore.shared
    private lazy var vocabularyController = VocabularyWindowController(store: vocabularyStore)
    private var demoVocabularyController: VocabularyWindowController?
    private var activeUserWindows: Set<ObjectIdentifier> = []
    // Sparkle auto-update (M6). startingUpdater:false → started in didFinishLaunching (skipped under XCTest).
    // Sparkle holds its user driver delegate weakly, so the reminder controller is owned here.
    private let updateReminder = UpdateReminderController()
    private lazy var updaterController = SPUStandardUpdaterController(startingUpdater: false,
                                                                      updaterDelegate: nil, userDriverDelegate: updateReminder)
    private var currentTranslation: Task<Void, Never>?
    private var requestSeq = 0
    /// The lookup behind the offline-miss card's "Explain with AI" button; `likely` is the card's
    /// `likelySourceLanguage`, so the rebuilt card reads an undetected source in the same voice.
    private var pendingAIWord: (source: String, kind: InputKind, src: String, tgt: String, likely: String?)?
    let state = AppState()

    private var hotKeyOK = false

    init(launchMode: AppLaunchMode) {
        self.launchMode = launchMode
        super.init()
    }

    private static var isTestHostBuild: Bool {
#if GLOSSPOP_TEST_HOST
        true
#else
        false
#endif
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        switch AppRuntimeGuard.lifecycleDisposition(
            isXCTestLoaded: NSClassFromString("XCTestCase") != nil,
            isTestHostBuild: Self.isTestHostBuild
        ) {
        case .remainIdleForXCTest:
            return
        case .terminateDetachedTestHost:
            NSApp.terminate(nil)
            return
        case .run:
            break
        }
        if let directory = launchMode.tokenLayoutMeasurementDirectory {
            Task { @MainActor in
                do {
                    try await CardRenderAid.measureTokenLayout(into: directory)
                    Darwin.exit(EXIT_SUCCESS)
                } catch {
                    Self.failVerification("--measure-token-layout: \(error.localizedDescription)")
                }
            }
            return
        }
        if CommandLine.arguments.contains("--dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        if let path = launchMode.settingsSnapshotPath, let demo = launchMode.settingsDemo {
            presentSettingsSnapshot(demo: demo, path: path)
            return
        }
        if let demo = launchMode.settingsDemo, demo.isLocalModel {
            NSApp.mainMenu = Self.makeMainMenu()
            settingsController.show(demo: demo)
            return
        }
        if let source = launchMode.demoTranslation {
            if launchMode.demoTranslationEngine == .localModel { installLocalServerTerminationHandlers() }
            presentDemoTranslation(source, reportDirectory: launchMode.demoTranslationReportDirectory)
            return
        }
        if let directory = launchMode.speechSelfTestDirectory {
            precondition(launchMode.mutesSpeech && panel.speech === speech)
            let test = SpeechSelfTest(
                directory: directory, panel: panel, speech: speech,
                showSentence: { [weak self] cardID in self?.presentDemoSentence(cardID: cardID ?? UUID()) },
                showWord: { [weak self] in self?.presentDemoWord($0) }
            )
            speechSelfTest = test
            configurePanelCallbacks()
            observeVoicePublications()
            observePassageSpans()
            speech.loadVoices()
            Task { await test.run() }
            return
        }
        // Dev aid: render cards to PNG and exit — verifies layout without screen capture. A `.png` path
        // renders the sentence card; any other path is a directory for the pronunciation renders.
        if let i = CommandLine.arguments.firstIndex(of: "--render-card"), i + 1 < CommandLine.arguments.count {
            let target = CommandLine.arguments[i + 1]
            if target.lowercased().hasSuffix(".png") {
                _ = renderSentenceCardPNG(Self.demoSentenceAnalysis(), to: target)
                NSApp.terminate(nil)
            } else {
                Task { @MainActor in
                    await CardRenderAid.renderAll(into: target)
                    NSApp.terminate(nil)
                }
            }
            return
        }
        // Single-instance: a 2nd launch adds a 2nd menu icon and silently fails to grab the hotkey.
        // Isolated demo entry points deliberately skip normal lifecycle setup and may run beside the app.
        let bundleID = Bundle.main.bundleIdentifier ?? "com.wanruncong.glosspop"
        if !launchMode.isDemo,
           NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
            NSApp.terminate(nil); return
        }
        NSApp.mainMenu = Self.makeMainMenu() // text fields need standard Edit commands
        configurePanelCallbacks()
        // A card that arrived before the voices can gain its speech controls and auto-play together.
        observeVoicePublications()
        observePassageSpans()
        speech.loadVoices()
        if launchMode.isDemo {
            presentRequestedDemos()
            return
        }
        installLocalServerTerminationHandlers()
        let localDirectory = LocalTranslationServer.supportDirectory()
        LocalTranslationServer.cleanUpOrphanedDemos(in: localDirectory)
        localServer(directory: localDirectory).cleanUpPreviousServer()
        LocalModelLibrary.shared.onSettingsChange = { [weak self] in self?.localTranslationSettingsDidChange() }
        BYOKConfig.migrateURLSplitIfNeeded()   // split a legacy full base URL into host + path (one-time)
        BYOKConfig.migrateLegacyAPIKeyIfNeeded()   // legacy single API key → the saved endpoint's key (one-time)
        TargetLanguage.migrate()               // legacy single target.override → first/second language (one-time)
        DictionaryConfig.migrate()             // legacy dictionary on/off → DictionaryMode (one-time)
        LoginItem.reconcileAtLaunch()          // re-register a login item the OS dropped (upgrade reset) + migrate intent
        // No bare TCC dialog at launch — the prompt fires on FIRST USE from handleHotKey,
        // where our card explains WHY alongside the system dialog.
        registerHotKey()   // before the menu so it can reflect registration failure
        setUpMenuBar()
        // Track the app the user is actually working in, so "Translate Selection" from our menu reads ITS
        // selection — opening the status menu steals focus, which otherwise breaks AX + the copy fallback.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        updaterController.startUpdater()   // Sparkle: begin background update checks (not under XCTest)
        if CommandLine.arguments.contains("--open-settings") { settingsController.show() } // dev/verify aid
    }

    func applicationWillTerminate(_ notification: Notification) {
        currentTranslation?.cancel()
        stopLocalServer()
        speechController?.stop()
    }

    private func localServer(directory: URL) -> LocalTranslationServer {
        if let localTranslationServer { return localTranslationServer }
        let server = LocalTranslationServer(
            processes: DarwinLocalServerProcesses(), files: PrivateLocalServerFiles(directory: directory),
            provisioning: DarwinLocalServerProvisioning(), http: localTranslationHTTP, clock: ContinuousLocalServerClock()
        )
        localTranslationServer = server
        return server
    }

    private func installLocalServerTerminationHandlers() {
        localServerTerminationSignals = [SIGTERM, SIGINT].map { number in
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            Self.deferTerminationToDispatch(number)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.terminateFromSignal(number) }
            }
            source.activate()
            return source
        }
    }

    private nonisolated static func deferTerminationToDispatch(_ number: Int32) {
        // A caught disposition is reset on exec, so the child keeps its own signal behaviour.
        Darwin.signal(number, { _ in })
    }

    private func terminateFromSignal(_ number: Int32) {
        guard !terminatingFromSignal else { return }
        terminatingFromSignal = true
        demoReportDeadline?.cancel()
        currentTranslation?.cancel()
        stopLocalServer()
        Darwin.signal(number, SIG_DFL)
        Darwin.raise(number)
        Darwin._exit(128 + number)
    }

    private func stopLocalServer() {
        guard localTranslationServer?.stop() != false else { return }
        if let demoServerDirectory {
            LocalTranslationServer.removeDemoDirectory(demoServerDirectory)
            self.demoServerDirectory = nil
        }
    }

    func localTranslationSettingsDidChange() {
        let running = localTranslationServer?.activeConfiguration
        let inFlight = localInstantStage?.localConfiguration
        guard running != nil || inFlight != nil else { return }
        let engine = LocalTranslationSettings.engine(
            defaults: .standard, supportsSystemTranslation: AppleSentenceTranslator.isSupported
        )
        let mode = SentenceTranslationConfig.mode
        let saved = engine == .localModel && mode != .modelOnly
            ? (try? LocalTranslationSettings.load(defaults: .standard).configuration().get()) : nil
        func shouldStop(_ configuration: LocalTranslationSettings.Configuration) -> Bool {
            LocalTranslationSettings.shouldStopServer(
                running: configuration, savedConfiguration: saved, engine: engine, mode: mode
            )
        }
        if let inFlight, shouldStop(inFlight) { localInstantStage?.cancelLocalTranslation() }
        if let running, shouldStop(running) { stopLocalServer() }
    }

    private func configurePanelCallbacks() {
        panel.onDismiss = { [weak self] in self?.cancelCurrentTranslation() }
        panel.onResultEvent = { [weak self] in self?.handleResultEvent($0) }
        guard speechSelfTest == nil else { return }
        panel.onRunAIDictionary = { [weak self] in self?.runAIDictionaryButton() }
    }

    private func presentRequestedDemos() {
        if CommandLine.arguments.contains("--demo-card") { presentDemoCard() }   // dev/verify aid: silent screenshots
        if CommandLine.arguments.contains("--demo-sentence") { presentDemoSentence() } // dev/verify aid: the sentence card
        if let word = launchMode.demoWord { presentDemoWord(word) }
        if let demo = launchMode.settingsDemo {
            settingsController.show(demo: demo)
        }
        if CommandLine.arguments.contains("--demo-vocabulary")
            || CommandLine.arguments.contains("--demo-vocabulary-empty")
            || CommandLine.arguments.contains("--demo-vocabulary-small")
            || CommandLine.arguments.contains("--demo-vocabulary-export")
            || CommandLine.arguments.contains("--demo-vocabulary-recovery")
            || CommandLine.arguments.contains("--demo-vocabulary-clear") {
            let store = CommandLine.arguments.contains("--demo-vocabulary-recovery")
                ? VocabularyDemo.makeRecoveryStore()
                : VocabularyDemo.makeStore(
                    empty: CommandLine.arguments.contains("--demo-vocabulary-empty")
                )
            let controller = VocabularyWindowController(
                store: store,
                frameAutosaveName: nil,
                presentsClearConfirmationForDemo: CommandLine.arguments.contains(
                    "--demo-vocabulary-clear"
                )
            )
            demoVocabularyController = controller
            controller.show()
            if CommandLine.arguments.contains("--demo-vocabulary-small") {
                controller.setContentSizeForDemo(NSSize(width: 680, height: 440))
            }
            if CommandLine.arguments.contains("--demo-vocabulary-export") {
                DispatchQueue.main.async {
                    controller.showExportPanelForDemo()
                }
            }
        }
    }

    private func presentSettingsSnapshot(demo: SettingsAssessmentDemo, path: String) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 15) {
            Self.failVerification("--settings-snapshot timed out.")
        }
        NSApp.mainMenu = Self.makeMainMenu()
        settingsController.show(demo: demo) { png in
            do {
                try png.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                Self.failVerification("Couldn't write the settings snapshot: \(error.localizedDescription)")
            }
            Darwin.exit(EXIT_SUCCESS)
        }
    }

    private func presentDemoWord(_ source: String) {
        let classified = classifySelection(source)
        let context = selectionContext(for: source, classified: classified)
        panel.model.beginCard(context: context)
        let id = requestSeq
        let start = ContinuousClock().now
        currentTranslation = Task { [weak self] in
            guard let self else { return }
            await self.runWordPhrase(
                id: id, context: context,
                recognisedSource: classified.confident ? classified.source : nil,
                startedAt: start
            )
            guard !Task.isCancelled, id == self.requestSeq else { return }
            self.panel.disarmDismissForDemo()
        }
    }

    private func presentDemoTranslation(_ source: String, reportDirectory: String?) {
        let clock = ContinuousClock()
        let start = clock.now
        if reportDirectory != nil {
            let deadline = start.advanced(by: launchMode.demoTranslationReportTimeout)
            demoReportDeadline = Task { [weak self] in
                do { try await clock.sleep(until: deadline) } catch { return }
                self?.stopLocalServer()
                Self.failVerification("--demo-translate-report timed out.")
            }
        }
        configurePanelCallbacks()
        let usesLocalEngine = launchMode.demoTranslationEngine == .localModel
        let first = usesLocalEngine ? TargetLanguage.defaultFirst() : TargetLanguage.firstLanguage
        let second = usesLocalEngine ? TargetLanguage.defaultSecond(for: first) : TargetLanguage.secondLanguage
        if !usesLocalEngine {
            observePassageSpans()
            speech.loadVoices()
        }
        let classified = InputClassifier.classify(source, first: first, second: second)
        let target = launchMode.demoTarget ?? TargetLanguage.displayCode(
            TargetLanguage.resolve(source: classified.source, first: first, second: second)
        )
        let context = PanelRequestContext(
            cardID: UUID(), source: source, kind: .sentence,
            sourceLanguage: classified.confident ? classified.sourceCode : "auto", targetLanguage: target,
            likelySourceLanguage: classified.unconfidentGuess
        )
        let plan = launchMode.sentenceTranslationPlan(saved: .offlineOnly)
        if usesLocalEngine {
            let directory = LocalTranslationServer.supportDirectory()
            LocalTranslationServer.cleanUpOrphanedDemos(in: directory)
            demoServerDirectory = directory.appendingPathComponent(
                "demo-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)", isDirectory: true
            )
        }
        let id = requestSeq
        panel.model.beginCard(context: context)
        currentTranslation = Task { [weak self] in
            guard let self else { return }
            let run = await self.runSentenceRequest(
                id: id, context: context, recognisedSource: classified.confident ? classified.source : nil,
                plan: plan, startedAt: start, demoLanguages: (first, second)
            )
            guard !Task.isCancelled, id == self.requestSeq, let run else { return }
            self.panel.disarmDismissForDemo()
            if let reportDirectory {
                self.demoReportDeadline?.cancel()
                self.stopLocalServer()
                self.writeDemoTranslationReport(
                    result: run.result, progress: run.progress, source: source,
                    directory: reportDirectory, startedAt: start, finishedAt: clock.now
                )
                NSApp.terminate(nil)
            }
        }
    }

    private func writeDemoTranslationReport(
        result: InstantSentenceTranslationResult, progress: InstantSentenceProgress, source: String,
        directory: String, startedAt: ContinuousClock.Instant, finishedAt: ContinuousClock.Instant
    ) {
        let outcome: String
        let translatedText: Any
        switch result {
        case .translated(let translation):
            outcome = translation.wasCutShort ? "lengthLimit" : "translated"
            translatedText = translation.text
        case .unavailable(let reason, _, _):
            outcome = reason.rawValue
            translatedText = NSNull()
        }
        func milliseconds(until instant: ContinuousClock.Instant) -> Double {
            let elapsed = startedAt.duration(to: instant).components
            return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
        }
        func timing(_ instant: ContinuousClock.Instant?) -> Any {
            instant.map { milliseconds(until: $0) as Any } ?? NSNull()
        }
        let report: [String: Any] = [
            "sourceText": source,
            "sourceLanguage": result.sourceCode.map { $0 as Any } ?? NSNull(),
            "targetLanguage": result.targetCode,
            "outcome": outcome,
            "translatedText": translatedText,
            "subtitle": panel.model.subtitle,
            "elapsedMilliseconds": milliseconds(until: finishedAt),
            "engine": progress.engine.rawValue,
            "serverReadyMilliseconds": timing(progress.serverReadyAt),
            "firstTextMilliseconds": timing(progress.firstTextAt),
            "finalTextMilliseconds": timing(progress.finalTextAt),
        ]
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            guard CardRenderAid.render(panel.model, dark: dark, to: url.appendingPathComponent("card.png")) else {
                Self.failVerification("Couldn't render card.png.")
            }
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url.appendingPathComponent("translation.json"), options: .atomic)
        } catch {
            Self.failVerification("Couldn't write the translation report: \(error.localizedDescription)")
        }
    }

    nonisolated private static func failVerification(_ message: String) -> Never {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
        Darwin.exit(EXIT_FAILURE)
    }

    /// Dev aid (--demo-sentence): a populated sentence card (translation + syntax breakdown + notes)
    /// so the analysis-block typography can be verified from a screenshot without driving capture.
    private func presentDemoSentence(cardID: UUID = UUID()) {
        applyResultPayload(Self.prepareDemoSentence(in: panel.model, cardID: cardID))
        panel.present()
        panel.disarmDismissForDemo()
        autoReadSentenceIfEligible()
    }

    static func prepareDemoSentence(in model: PanelModel, cardID: UUID = UUID()) -> PanelResultPayload? {
        let context = PanelRequestContext(
            cardID: cardID,
            source: "The team decided to call it a day after fixing the last bug.",
            kind: .sentence,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans"
        )
        model.beginCard(context: context)
        let analysis = demoSentenceAnalysis()
        model.analysis = analysis
        model.structured = true
        model.finishedTranslation = analysis.refinedTranslation
        return PanelResultActionBuilder.plain(
            context: context,
            text: analysis.refinedTranslation,
            allowsVocabulary: false
        )
    }

    /// Shared fixture for the sentence-card dev aids (--demo-sentence on-screen, --render-card headless).
    static func demoSentenceAnalysis() -> SentenceAnalysis {
        // Source: "The team decided to call it a day after fixing the last bug."
        var a = SentenceAnalysis()
        a.refinedTranslation = "团队修完最后一个 bug 后，决定今天就到此为止。"
        a.syntax.subject = "The team"
        a.syntax.predicate = "decided"
        a.syntax.objects = ["to call it a day"]
        a.syntax.grammarPoints = [
            .init(point: "decided to", explanation: "动词后接不定式 to do，表示做出的决定。"),
            .init(point: "after fixing", explanation: "after 接动名词，说明动作发生的先后顺序。"),
        ]
        a.notes = [
            "“call it a day” 是习语，意为“今天到此为止、收工”，不能按字面理解。",
        ]
        return a
    }

    /// Dev aid (--demo-card): a populated word card without driving input, so chrome/typography
    /// changes can be verified from a window screenshot. Lays a striped backdrop UNDER the card so
    /// the behind-window blur is provable in a screenshot.
    private var demoBackdrop: NSWindow?
    private func presentDemoCard() {
        // The striped backdrop (for proving behind-window blur) startles anyone at the machine —
        // it now needs its OWN flag on top of --demo-card.
        if CommandLine.arguments.contains("--demo-stripes") {
            let mouse = NSEvent.mouseLocation
            let bw = NSWindow(contentRect: NSRect(x: mouse.x - 420, y: mouse.y - 330, width: 900, height: 620),
                              styleMask: [.borderless], backing: .buffered, defer: false)
            bw.contentView = DemoStripesView()
            bw.level = .floating           // same level as the panel, ordered first → sits below it
            bw.orderFrontRegardless()
            demoBackdrop = bw
        }
        let raw = "会议 huìyì noun ① （指集会） meeting▸ 出席会议 attend a meeting ▸ 结束会议 close a meeting ② （指机构） council▸ 部长会议 council of ministers"
        guard let entry = SystemDictionary.parse(raw: raw, term: "会议") else { return }
        let context = PanelRequestContext(
            cardID: UUID(),
            source: "会议",
            kind: .word,
            sourceLanguage: "zh-Hans",
            targetLanguage: "en"
        )
        panel.model.beginCard(context: context)
        panel.model.systemEntry = entry
        if let payload = PanelResultActionBuilder.word(
            context: context,
            systemEntry: entry,
            aiEntry: nil
        ) {
            panel.model.copyText = payload.copyText
            panel.model.vocabularyDraft = payload.vocabularyDraft
            panel.model.isVocabularySaved = false
        }
        panel.model.subtitle = String(localized: "System dictionary · offline · entries follow your Dictionary.app setup")
        panel.model.pronunciationGroups = []
        if CommandLine.arguments.contains("--demo-action-error") {
            panel.model.setResultActionError(
                String(localized: "Couldn't copy the result."),
                kind: .copy
            )
        }
        panel.present()
        if CommandLine.arguments.contains("--demo-expanded") {
            panel.model.compact = false
            panel.refresh()
        }
        panel.disarmDismissForDemo()   // stays up for screenshots despite clicks/scrolls elsewhere
    }

    // MARK: - Capture flow

    private func registerHotKey() {
        // User-configurable chord (default ⌃⌘T). NOTE: ⌃⌘D is macOS "Look Up in Dictionary" — avoided.
        hotKey = HotKey(keyCode: HotKeyConfig.keyCode,
                        modifiers: HotKeyConfig.modifiers) { [weak self] in
            self?.handleHotKey()
        }
        hotKeyOK = (hotKey != nil)
    }

    // While the Settings recorder is open, drop the global hotkey so the bound chord doesn't fire a
    // translation over Settings (and so the recorder actually sees that chord).
    func suspendHotKey() { hotKey = nil }
    func resumeHotKey() { registerHotKey() }

    /// Settings toggled 简洁浮窗 → re-render an already-open panel immediately.
    func applyPanelCompact() {
        panel.model.compact = PanelConfig.compact
        if panel.isVisible { panel.refresh() }
    }

    /// Atomically switch to a new chord. Commits to HotKeyConfig ONLY if registration succeeds; otherwise
    /// restores the previous chord (so a rejected chord can't leave the app with no hotkey).
    func applyHotKey(_ candidate: KeyChord.Candidate) -> Bool {
        hotKey = nil // deinit unregisters the old (Carbon EventHotKeyID id:1 can't be double-registered)
        if let new = HotKey(keyCode: candidate.keyCode, modifiers: candidate.modifiers, onKeyDown: { [weak self] in
            self?.handleHotKey()
        }) {
            hotKey = new
            hotKeyOK = true
            HotKeyConfig.keyCode = candidate.keyCode
            HotKeyConfig.modifiers = candidate.modifiers
            HotKeyConfig.displayKey = candidate.displayKey
            return true
        }
        registerHotKey()                 // re-register the still-saved previous config
        hotKeyOK = (hotKey != nil)
        return false
    }

    private var lastHotKeyFire = Date.distantPast
    private var captureInProgress = false

    /// Created on first use, so a test host that never captures a selection never asks the spelling checkers.
    private lazy var spellingEvidence = SpellingEvidence(service: SystemSpellingService())

    /// Classifies a captured selection with the reader's languages read once, then reviews a word or phrase the
    /// recogniser gave to a third language (`EnglishLoanwordPolicy`).
    private func classifySelection(_ selection: String) -> ClassifiedInput {
        let first = TargetLanguage.firstLanguage
        let second = TargetLanguage.secondLanguage
        let classified = InputClassifier.classify(selection, first: first, second: second)
        return EnglishLoanwordPolicy.review(
            classified, selection: selection, kind: launchMode.selectionKind(classifiedAs: classified.kind),
            first: first, second: second, spelling: spellingEvidence, lookUp: SystemDictionary.lookup
        )
    }

    private func selectionContext(for source: String, classified: ClassifiedInput) -> PanelRequestContext {
        let target = TargetLanguage.displayCode(TargetLanguage.resolve(source: classified.source))
        // Source detection is unreliable for short words, so use "auto" when uncertain.
        return PanelRequestContext(
            cardID: UUID(),
            source: source,
            kind: launchMode.selectionKind(classifiedAs: classified.kind),
            sourceLanguage: classified.confident ? classified.sourceCode : "auto",
            targetLanguage: target,
            likelySourceLanguage: classified.unconfidentGuess
        )
    }

    private func handleHotKey() {
        // Collapse double-fires (Carbon hotkey + the menu's display key-equivalent — the M2-era incident
        // that originally forced the shortcut OUT of the menu; competitors like Easydict/Bob show it).
        let now = Date()
        guard TranslationFlowPolicy.shouldCapture(
            isCaptureInProgress: captureInProgress, timeSinceLastHotKey: now.timeIntervalSince(lastHotKeyFire)
        ) else { return }
        lastHotKeyFire = now
        captureInProgress = true
        // Cancel + invalidate any prior request first (covers Esc / failure / new-request races).
        cancelCurrentTranslation()
        let id = requestSeq
        pendingAutoReadGeneration = nil
        wordLookup?.cancel()
        wordLookup = nil
        pronunciationLookup?.cancel()
        pronunciationLookup = nil
        panel.model.stopCardSpeech()
        let start = ContinuousClock().now
        let capture = TextCapture.capture()
        captureInProgress = false
        guard TranslationFlowPolicy.acceptsCapture(requestID: id, currentRequestID: requestSeq) else { return }
        switch capture {
        case .text(let selection, _):
            let classified = classifySelection(selection)
            let context = selectionContext(for: selection, classified: classified)
            panel.model.beginCard(context: context)

            currentTranslation = Task { [weak self] in
                guard let self else { return }
                guard !Task.isCancelled, id == self.requestSeq else { return }
                if context.kind == .sentence {
                    let plan = self.launchMode.sentenceTranslationPlan(saved: SentenceTranslationConfig.mode)
                    _ = await self.runSentenceRequest(
                        id: id, context: context, recognisedSource: classified.confident ? classified.source : nil,
                        plan: plan, startedAt: start
                    )
                } else {
                    // Word / phrase → mode-driven: system dictionary and/or AI bilingual dictionary.
                    await self.runWordPhrase(
                        id: id, context: context,
                        recognisedSource: classified.confident ? classified.source : nil,
                        startedAt: start
                    )
                }
            }
        case .accessibilityDenied:
            AccessibilityPermission.promptIfNeeded()   // system dialog only ever shows once; card persists
            present(instant: String(localized: "GlossPop needs Accessibility permission to read your selection."),
                    subtitle: String(localized: "System Settings ▸ Privacy & Security ▸ Accessibility"),
                    action: .openAccessibility)
        case .empty:
            present(instant: String(localized: "No text selected."), subtitle: String(localized: "Select some text, then press \(Self.hotKeyDisplay)"))
        case .unreadable:
            // Don't tell the user to enable the copy fallback when it's already on — that's the confusing case.
            present(instant: String(localized: "The selection can't be read here."),
                    subtitle: CaptureConfig.syntheticCopyEnabled
                        ? String(localized: "Select some text, then press \(Self.hotKeyDisplay)")
                        : String(localized: "This app doesn't expose its selection — turn on the copy fallback in Settings"))
        }
    }

    /// Show a single-line card (messages / prompts). `keepsContext` keeps the card's selection, so a
    /// word or phrase lookup that ended in a message still offers what needs only the selection (the
    /// Cambridge Dictionary link, the speaker for the original).
    private func present(
        instant: String, subtitle: String, action: CardAction = .none,
        reusesCard: Bool = false, keepsContext: Bool = false
    ) {
        panel.model.beginCard(context: keepsContext ? panel.model.context : nil)
        panel.model.instant = instant
        panel.model.subtitle = subtitle
        panel.model.action = action
        if reusesCard { panel.refresh() } else { panel.present() }
    }

    // MARK: - Word / phrase dictionary (macOS system + AI bilingual, mode-driven)

    private func presentNeedsModel(reusesCard: Bool = false, keepsContext: Bool = false) {
        let card = TranslationFlowPolicy.missingModelCard(for: BYOKConfig.readiness)
        presentSettingsMessage(card, reusesCard: reusesCard, keepsContext: keepsContext)
    }

    private func presentSettingsMessage(
        _ card: TranslationFlowPolicy.MessageCard,
        destination: SentenceTranslationPolicy.SettingsDestination? = .glossPop,
        reusesCard: Bool,
        keepsContext: Bool = false
    ) {
        if let destination, speechSelfTest == nil {
            panel.onOpenSettings = { [weak self] in self?.openCardSettings(destination) }
        }
        present(instant: card.title, subtitle: card.detail, action: destination == nil ? .none : .openSettings,
                reusesCard: reusesCard, keepsContext: keepsContext)
    }

    private func openCardSettings(_ destination: SentenceTranslationPolicy.SettingsDestination) {
        switch destination {
        case .glossPop:
            settingsController.show()
        case .languageAndRegion:
            let workspace = NSWorkspace.shared
            if let pane = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension"),
               workspace.open(pane) {
                return
            }
            if let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
                _ = workspace.open(settings)
            }
        }
    }

    /// Reset the card to a fresh word/phrase state.
    private func resetWordCard() {
        panel.model.beginCard(context: panel.model.context)
    }

    private func applyResultPayload(
        _ payload: PanelResultPayload?,
        enrichSavedEntry: Bool = false
    ) {
        guard let context = panel.model.context else { return }
        guard let payload, payload.cardID == context.cardID else {
            panel.model.copyText = nil
            panel.model.vocabularyDraft = nil
            panel.model.isVocabularySaved = false
            panel.model.copyConfirmed = false
            return
        }

        panel.model.copyText = payload.copyText
        panel.model.copyConfirmed = false
        panel.model.vocabularyDraft = payload.vocabularyDraft
        guard let draft = payload.vocabularyDraft else {
            panel.model.isVocabularySaved = false
            return
        }

        let existing = vocabularyStore.entry(
            term: draft.term,
            languagePair: draft.languagePair
        )
        if enrichSavedEntry,
           let existing,
           let enrichment = PanelResultActionBuilder.enrichmentDraft(
               existing: existing,
               with: draft
            ) {
            do {
                _ = try vocabularyStore.upsert(enrichment)
                panel.model.clearResultActionError(kind: .enrichment)
            } catch {
                showResultActionError(
                    String(localized: "Couldn't update the saved vocabulary entry."),
                    error: error,
                    kind: .enrichment
                )
            }
        }
        panel.model.isVocabularySaved = vocabularyStore.contains(
            term: draft.term,
            languagePair: draft.languagePair
        )
    }

    private func publishWordResultActions(enrichSavedEntry: Bool = false) {
        guard let context = panel.model.context else { return }
        applyResultPayload(
            PanelResultActionBuilder.word(
                context: context,
                systemEntry: panel.model.systemEntry,
                aiEntry: panel.model.aiEntry
            ),
            enrichSavedEntry: enrichSavedEntry
        )
    }

    private func publishPlainResultActions(_ text: String, allowsVocabulary: Bool) {
        guard let context = panel.model.context else { return }
        applyResultPayload(
            PanelResultActionBuilder.plain(
                context: context,
                text: text,
                allowsVocabulary: allowsVocabulary
            )
        )
    }

    private func publishStreamingCopy(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        panel.model.copyText = text
        panel.model.copyConfirmed = false
    }

    private func handleResultEvent(_ event: ResultCardEvent) {
        if case .toggleSpeech(let request) = event {
            let requestedAt = ContinuousClock().now
            guard CardSpeechGate.allows(request.id, currentCardID: panel.model.context?.cardID) else { return }
            wordLookup?.cancel()
            let generation = panel.model.speechActions.beginManual(on: request.id.cardID)
            guard speech.beginToggle(request.id) else { return }
            guard case .passage = request.id else {
                speakCardRequest(request)
                return
            }
            startPassage(request, generation: generation, requestedAt: requestedAt)
            return
        }
        if case let .tapWord(cardID, side, run) = event {
            tapWord(cardID: cardID, side: side, run: run)
            return
        }
        if case let .toggleSource(cardID) = event {
            guard cardID == panel.model.context?.cardID else { return }
            panel.model.sourceExpanded.toggle()
            panel.refresh()
            return
        }
        guard speechSelfTest == nil else { return }
        if case let .openDictionary(cardID) = event {
            openDictionary(cardID: cardID)
            return
        }
        do {
            let outcome = try PanelResultActionPerformer.perform(
                event,
                currentCardID: panel.model.context?.cardID,
                currentCopyText: panel.model.copyText,
                currentVocabularyDraft: panel.model.vocabularyDraft,
                vocabularyStore: vocabularyStore
            )
            switch outcome {
            case .ignored:
                return
            case .copied:
                let cardID = event.cardID
                let feedbackGeneration = panel.model.applyResultActionOutcome(outcome)
                panel.refresh()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1.2))
                    guard let self,
                          self.panel.model.context?.cardID == cardID,
                          self.panel.model.copyFeedbackGeneration == feedbackGeneration else {
                        return
                    }
                    self.panel.model.copyConfirmed = false
                    self.panel.refresh()
                }
            case let .saved(saved):
                panel.model.applyResultActionOutcome(.saved(saved))
                panel.refresh()
            }
        } catch {
            let message: String
            let kind: ResultActionErrorKind
            switch event {
            case .copy:
                message = String(localized: "Couldn't copy the result.")
                kind = .copy
            case .setSaved:
                message = String(localized: "Couldn't update the vocabulary library.")
                kind = .vocabulary
            case .toggleSpeech, .tapWord, .openDictionary, .toggleSource:
                return
            }
            showResultActionError(message, error: error, kind: kind)
        }
    }

    /// Opens the card's Cambridge Dictionary page in the browser and closes the card, as the card's Open
    /// Settings button does. A failure keeps the card and says so in its footer.
    private func openDictionary(cardID: UUID) {
        let readerLanguage = CambridgeDictionaryLink.readerLanguage(
            first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage
        )
        do {
            guard try PanelResultActionPerformer.openDictionary(
                cardID, currentCardID: panel.model.context?.cardID,
                link: panel.model.dictionaryTerm.flatMap {
                    CambridgeDictionaryLink.url(term: $0, readerLanguage: readerLanguage)
                },
                open: { NSWorkspace.shared.open($0) }
            ) else { return }
            panel.dismiss()
        } catch {
            showResultActionError(
                String(localized: "Couldn't open Cambridge Dictionary."), error: error, kind: .dictionaryLink
            )
        }
    }

    private func showResultActionError(
        _ message: String,
        error: Error,
        kind: ResultActionErrorKind
    ) {
        panel.model.setResultActionError(
            "\(message) · \(error.localizedDescription)",
            kind: kind
        )
        panel.refresh()
    }

    /// A field counts as content only if it isn't an echoed template placeholder ("(in zh-Hans)") and
    /// isn't just the source word echoed back.
    private func meaningful(_ v: String, source: String) -> Bool {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if t.hasPrefix("(in "), t.hasSuffix(")") { return false }
        return t.caseInsensitiveCompare(source.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame
    }

    private func entryHasContent(_ e: DictionaryEntry, source: String) -> Bool {
        e.senses.contains { meaningful($0.translation, source: source) || meaningful($0.definition, source: source) }
            || e.idioms.contains { meaningful($0.meaning, source: source) } // idiom-only entries count
    }

    /// Blank out echoed template placeholders so the card never renders "(in zh-Hans)" in any field —
    /// the content gate alone doesn't stop a mixed entry (valid translation + placeholder definition).
    private func sanitized(_ e: DictionaryEntry) -> DictionaryEntry {
        func strip(_ v: String) -> String {
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return (t.hasPrefix("(in ") && t.hasSuffix(")")) ? "" : v
        }
        var out = e
        out.senses = e.senses.map { s in
            var x = s
            x.definition = strip(s.definition); x.translation = strip(s.translation)
            x.examples = s.examples.map { Example(source: strip($0.source), target: strip($0.target)) }
            x.synonyms = s.synonyms.map(strip)
            return x
        }
        out.idioms = e.idioms.map { Idiom(phrase: strip($0.phrase), meaning: strip($0.meaning)) }
        return out
    }

    /// First meaningful content of an AI entry for a history summary (senses, then idioms).
    private func aiSummary(_ e: DictionaryEntry, source: String) -> String? {
        for s in e.senses { for v in [s.translation, s.definition] where meaningful(v, source: source) { return v } }
        for i in e.idioms { for v in [i.meaning, i.phrase] where meaningful(v, source: source) { return v } }
        return nil
    }

    private enum AIDictionaryOutcome {
        case cancelled
        case succeeded
        case missingModel
        case noResult(any StructuredRefineEngine)
        case failed(any StructuredRefineEngine, any Error)
    }

    /// Word/phrase routing per DictionaryMode: offline-only NEVER auto-sends to the cloud.
    private func runWordPhrase(
        id: Int, context: PanelRequestContext,
        recognisedSource: Locale.Language? = nil,
        startedAt: ContinuousClock.Instant = ContinuousClock().now
    ) async {
        guard !Task.isCancelled, id == requestSeq else { return }
        let source = context.source
        let kind = context.kind
        let src = context.sourceLanguage
        let tgt = context.targetLanguage
        let mode = launchMode.wordDictionaryMode(saved: DictionaryConfig.mode)
        let systemHit = mode.usesSystem ? SystemDictionary.lookup(source) : nil

        if let sys = systemHit {
            resetWordCard()
            panel.model.systemEntry = sys
            let runsAI = mode.runsAIDictionary(
                onSystemHitRedirected: panel.model.systemEntryIsRedirect,
                hasAIDictionaryEngine: BYOKConfig.isReady
            )
            // Restore the v0.1.13 English-only nudge: a pure-English entry usually means no 中文 dictionary
            // is enabled — point at Dictionary.app instead of a generic claim.
            let sysSubtitle = sys.hasCJK ? String(localized: "System dictionary · offline · entries follow your Dictionary.app setup")
                                         : String(localized: "System dictionary · offline · add dictionaries in Dictionary.app for your language")
            // Honest footer: when an AI request is about to go out, don't show a pure-offline label.
            panel.model.subtitle = runsAI ? String(localized: "System dictionary · offline · querying the AI dictionary…") : sysSubtitle
            panel.model.aiState = runsAI ? .loading : .none
            publishWordResultActions(enrichSavedEntry: true)
            panel.present()
            startPronunciationLookup()
            if !launchMode.isDemo {
                HistoryStore.record(source: source, result: sys.body.isEmpty ? sys.headword : sys.body, subtitle: sysSubtitle)
            }
            if runsAI {
                _ = await runAIDictionary(id: id, kind: kind, source: source, src: src, tgt: tgt, hasSystem: true)
            }
            return
        }
        // System miss (or system off).
        if mode.autoAI {
            // The AI dictionary needs a ready model of the user's own (`structuredRefiner`).
            let hasAIDictionaryEngine = BYOKConfig.isReady
            resetWordCard()
            panel.model.aiState = .loading
            panel.model.subtitle = String(localized: "Querying the AI dictionary…")
            panel.present()
            // Without one this card turns into a plain translation or a message at once, so it offers no
            // headword speakers that automatic reading would start and the next card would cut off.
            if hasAIDictionaryEngine { startPronunciationLookup() }

            if TranslationFlowPolicy.offersQuickTranslation(
                dictionaryMode: mode,
                sentenceMode: SentenceTranslationConfig.mode,
                hasAIDictionaryEngine: hasAIDictionaryEngine
            ) {
                let engine = LocalTranslationSettings.engine(
                    defaults: .standard, supportsSystemTranslation: AppleSentenceTranslator.isSupported
                )
                let quickLabel = SentenceTranslationPolicy.instantEngineLabel(for: engine)
                let request = InstantSentenceRequest(
                    text: context.source, sourceLanguage: recognisedSource, targetCode: context.targetLanguage
                )
                let stage = SentenceInstantStage(
                    id: id, context: context, plan: .instantOnly, request: request, engine: engine,
                    translator: instantTranslator(engine: engine, demoLanguages: nil),
                    deadline: startedAt.advanced(by: .seconds(10)),
                    onSnapshot: { [weak self] stage in
                        self?.updateQuickWordTranslationSnapshot(stage, label: quickLabel)
                    }
                )
                if stage.localConfiguration != nil { localInstantStage = stage }
                defer { stage.stop() }

                async let quickOutcome = runQuickWordTranslation(stage, label: quickLabel)
                let aiOutcome = await runAIDictionary(
                    id: id, kind: kind, source: source, src: src, tgt: tgt, hasSystem: false
                )
                guard !Task.isCancelled, id == requestSeq else {
                    // Stop before leaving scope so the stage does not outlive its card.
                    stage.stop()
                    return
                }

                switch aiOutcome {
                case .cancelled:
                    // Stop before leaving scope so the stage does not outlive its card.
                    stage.stop()
                    return
                case .succeeded:
                    // Stop the instant stage if nothing was shown yet so it does not outlive its
                    // card or jump above the completed AI dictionary entry.
                    if panel.model.quickTranslation == nil {
                        stage.stop()
                        _ = await quickOutcome
                        return
                    }
                    let quickText = await quickOutcome
                    guard !Task.isCancelled, id == requestSeq else { return }
                    if quickText == nil, panel.model.quickTranslation == nil {
                        panel.model.subtitle = String(localized: "AI dictionary\(panel.model.aiProvenance)")
                        panel.refresh()
                    }
                case .missingModel, .noResult, .failed:
                    let quickText = await quickOutcome
                    guard !Task.isCancelled, id == requestSeq else { return }
                    if let quickText {
                        if panel.model.aiState == .loading {
                            presentWordCardAIFailure(aiOutcome, prefix: quickLabel, refresh: false)
                        }
                        if panel.model.aiState != .done {
                            publishPlainResultActions(quickText, allowsVocabulary: true)
                            panel.refresh()
                        }
                        if !launchMode.isDemo {
                            HistoryStore.record(source: source, result: quickText, subtitle: panel.model.subtitle)
                        }
                    } else {
                        await settleAIDictionaryWithoutQuick(
                            aiOutcome, id: id, source: source, src: src, tgt: tgt
                        )
                    }
                }
            } else {
                let aiOutcome = await runAIDictionary(
                    id: id, kind: kind, source: source, src: src, tgt: tgt, hasSystem: false
                )
                guard !Task.isCancelled, id == requestSeq else { return }
                await settleAIDictionaryWithoutQuick(
                    aiOutcome, id: id, source: source, src: src, tgt: tgt
                )
            }
        } else {
            let allowsAI = launchMode.allowsAIWordLookup
            if allowsAI { pendingAIWord = (source, kind, src, tgt, context.likelySourceLanguage) }
            present(
                instant: String(localized: "“\(source)” isn't in the system dictionary."),
                subtitle: allowsAI ? String(localized: "Enable more dictionaries in Dictionary.app, or —") : "",
                action: allowsAI ? .aiDictionary : .none,
                keepsContext: true
            )
        }
    }

    private func updateQuickWordTranslationSnapshot(_ stage: SentenceInstantStage, label: String) {
        guard acceptsInstantUpdate(stage) else { return }
        guard case .streaming(let translation, _) = stage.state.presentation else { return }
        guard meaningful(translation.text, source: stage.context.source) else { return }
        if panel.model.aiState == .done, panel.model.quickTranslation == nil { return }
        panel.model.quickTranslation = QuickTranslation(text: translation.text, label: label, isFinished: false)
        if panel.model.aiState != .done {
            publishStreamingCopy(translation.text)
        }
        panel.refreshWhileStreaming()
    }

    private func runQuickWordTranslation(_ stage: SentenceInstantStage, label: String) async -> String? {
        guard let result = await stage.result(), acceptsInstantUpdate(stage) else { return nil }
        switch result {
        case .translated(let translation):
            let text = translation.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard meaningful(text, source: stage.context.source) else {
                clearUnavailableQuickTranslation()
                return nil
            }
            if panel.model.aiState == .done, panel.model.quickTranslation == nil { return nil }
            panel.model.quickTranslation = QuickTranslation(text: text, label: label, isFinished: true)
            if panel.model.aiState != .done {
                // Only allow saving to Vocabulary once the AI section has failed; while AI is still
                // loading, saving would occupy the vocabulary entry's aiEntry slot and block enrichment.
                publishPlainResultActions(text, allowsVocabulary: panel.model.aiState == .failed)
            }
            panel.refresh()
            autoPlayIfEligible()
            return text
        case .unavailable:
            clearUnavailableQuickTranslation()
            return nil
        }
    }

    private func clearUnavailableQuickTranslation() {
        guard panel.model.quickTranslation != nil else { return }
        panel.model.quickTranslation = nil
        if panel.model.aiState != .done {
            applyResultPayload(nil)
        }
        panel.refresh()
    }

    /// Shows the AI-section failure or no-result note and essential footer on a word card that
    /// already displays a system entry or quick translation.
    private func presentWordCardAIFailure(
        _ outcome: AIDictionaryOutcome, prefix: String, refresh: Bool = true
    ) {
        switch outcome {
        case .cancelled, .succeeded:
            return
        case .missingModel:
            let missing = TranslationFlowPolicy.missingModelWordNote(
                for: BYOKConfig.readiness, prefix: prefix
            )
            panel.model.aiState = .failed
            panel.model.aiNote = missing.note
            panel.model.essentialSubtitle = true
            panel.model.subtitle = missing.subtitle
        case .noResult(let engine):
            panel.model.aiState = .failed   // AI miss (empty/echo); system or quick entry stays
            panel.model.aiNote = String(localized: "AI dictionary: no result")
            panel.model.essentialSubtitle = true
            panel.model.subtitle = String(localized: "\(prefix) · AI dictionary: no result\(engine.provenance)")
        case .failed(let engine, let error):
            panel.model.aiState = .failed
            panel.model.aiNote = String(localized: "AI dictionary failed")
            panel.model.essentialSubtitle = true
            panel.model.subtitle = String(
                localized: "\(prefix) · AI dictionary failed\(engine.provenance) · \(TransportErrorDescription.message(for: error))"
            )
        }
        if refresh { panel.refresh() }
    }

    /// AI bilingual dictionary (definition in 第二语言, meaning in 第一语言). `hasSystem`: a system entry is
    /// already shown above (progressive append); otherwise a quick translation may already be on screen.
    /// When neither is shown on failure, leaves the AI section loading and returns the outcome so the
    /// caller can either attach the note once a quick translation lands or call
    /// `settleAIDictionaryWithoutQuick`.
    private func runAIDictionary(
        id: Int, kind: InputKind, source: String, src: String, tgt: String, hasSystem: Bool
    ) async -> AIDictionaryOutcome {
        guard !Task.isCancelled, id == requestSeq else { return .cancelled }
        let sysPrefix = String(localized: "System dictionary · offline")
        func wordCardPrefix() -> String? {
            hasSystem ? sysPrefix : panel.model.quickTranslation?.label
        }
        guard let engine = structuredRefiner() else {
            let outcome = AIDictionaryOutcome.missingModel
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        }
        if panel.model.aiState != .loading { panel.model.aiState = .loading; panel.refresh() }
        let cardID = panel.model.context?.cardID
        let slowHintTask = Task { @MainActor [weak self] in
            do {
                try await ContinuousClock().sleep(for: TranslationFlowPolicy.aiDictionarySlowHintDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let cardID,
                  SentenceTranslationPolicy.acceptsInstantUpdate(
                      requestID: id, currentRequestID: self.requestSeq,
                      cardID: cardID, currentCardID: self.panel.model.context?.cardID,
                      isCancelled: Task.isCancelled
                  ),
                  self.panel.model.aiState == .loading else {
                return
            }
            self.panel.model.aiWaitingLong = true
            self.panel.refresh()
        }
        defer { slowHintTask.cancel() }

        let structuredKind: InputKind = kind == .sentence ? .word : kind
        let firstLanguage = TargetLanguage.firstLanguage
        let secondLanguage = TargetLanguage.secondLanguage
        do {
            let result = try await TranslationFlowPolicy.withTimeLimit(
                TranslationFlowPolicy.aiDictionaryTimeout,
                timeoutError: TranslationFlowPolicy.AIDictionaryTimeoutError(
                    seconds: TranslationFlowPolicy.aiDictionaryTimeoutSeconds
                )
            ) {
                try await engine.structured(
                    kind: structuredKind,
                    source: source,
                    firstLanguage: firstLanguage,
                    secondLanguage: secondLanguage
                )
            }
            guard !Task.isCancelled, id == requestSeq else { return .cancelled }
            panel.model.aiWaitingLong = false
            if case .dictionary(let entry) = result, entryHasContent(entry, source: source) {
                panel.model.aiEntry = sanitized(entry)
                panel.model.aiProvenance = engine.provenance
                panel.model.aiState = .done
                autoPlayIfEligible()
                // Honest provenance in the footer + history (don't label a cloud AI result as offline).
                let prefix = wordCardPrefix()
                panel.model.subtitle = prefix.map { String(localized: "\($0) + AI dictionary\(engine.provenance)") }
                    ?? String(localized: "AI dictionary\(engine.provenance)")
                panel.model.essentialSubtitle = false
                publishWordResultActions(enrichSavedEntry: true)
                panel.refresh()
                if !hasSystem {   // the system hit already recorded this lookup — don't double-record
                    let summary = aiSummary(entry, source: source) ?? source
                    if summary != source { HistoryStore.record(source: source, result: summary, subtitle: panel.model.subtitle) }
                }
                return .succeeded
            }
            let outcome = AIDictionaryOutcome.noResult(engine)
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        } catch {
            guard !Task.isCancelled, id == requestSeq else { return .cancelled }
            panel.model.aiWaitingLong = false
            let outcome = AIDictionaryOutcome.failed(engine, error)
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        }
    }

    /// Settles a non-success AI dictionary lookup when neither a system entry nor a quick translation
    /// is shown: no engine → Apple Foundation Models plain translation or the needs-model card;
    /// no result, content failure, or HTTP 400/408 → plain stream on the same engine; anything else →
    /// the failure card at once.
    private func settleAIDictionaryWithoutQuick(
        _ outcome: AIDictionaryOutcome, id: Int, source: String, src: String, tgt: String
    ) async {
        guard !Task.isCancelled, id == requestSeq else { return }
        switch outcome {
        case .cancelled, .succeeded:
            return
        case .missingModel:
            let refiner = await activeRefiner()   // FM-only machine: plain translation
            guard !Task.isCancelled, id == requestSeq else { return } // re-guard AFTER the await
            if let refiner {
                await runPrimary(id: id, source: source, src: src, tgt: tgt, refiner: refiner, reusesCard: true)
            } else {
                presentNeedsModel(reusesCard: true, keepsContext: true)
            }
        case .noResult(let engine):
            // AI dictionary came back empty or echoed the term → plain translation on the same engine.
            await runPrimary(id: id, source: source, src: src, tgt: tgt, refiner: engine, reusesCard: true)
        case .failed(let engine, let error):
            if TranslationFlowPolicy.shouldFallBackToPlainTranslation(after: error) {
                await runPrimary(id: id, source: source, src: src, tgt: tgt, refiner: engine, reusesCard: true)
            } else {
                resetWordCard()
                let subtitle = String(
                    localized: "AI dictionary failed (\(engine.label)\(engine.provenance)) · \(TransportErrorDescription.message(for: error))"
                )
                showModelTranslationFailure(source: source, subtitle: subtitle)
            }
        }
    }

    /// Triggered by the "Explain with AI" button on an offline-miss card.
    private func runAIDictionaryButton() {
        guard launchMode.allowsAIWordLookup, panel.model.action == .aiDictionary,
              let (source, kind, src, tgt, likely) = pendingAIWord else { return }
        pendingAIWord = nil
        cancelCurrentTranslation()
        let id = requestSeq
        panel.model.beginCard(
            context: PanelRequestContext(
                cardID: UUID(),
                source: source,
                kind: kind,
                sourceLanguage: src,
                targetLanguage: tgt,
                likelySourceLanguage: likely
            )
        )
        panel.model.aiState = .loading
        panel.model.subtitle = String(localized: "Querying the AI dictionary…")
        panel.refresh()
        // As on the automatic path: without a ready model the card is replaced at once.
        if BYOKConfig.isReady { startPronunciationLookup() }
        currentTranslation = Task { [weak self] in
            guard let self else { return }
            let outcome = await self.runAIDictionary(
                id: id, kind: kind, source: source, src: src, tgt: tgt, hasSystem: false
            )
            guard !Task.isCancelled, id == self.requestSeq else { return }
            await self.settleAIDictionaryWithoutQuick(
                outcome, id: id, source: source, src: src, tgt: tgt
            )
        }
    }

    /// Structured engine for the sentence-syntax stage. FM @Generable structured is a stub, so only BYOK
    /// provides structured output; without it the sentence path falls through to plain translation.
    private func structuredRefiner() -> (any StructuredRefineEngine)? {
        BYOKConfig.snapshot().map { BYOKEngineFactory.make(snapshot: $0) }
    }

    @MainActor
    final class SentenceInstantStage {
        let id: Int
        let context: PanelRequestContext
        let plan: SentenceTranslationPolicy.Plan
        let localConfiguration: LocalTranslationSettings.Configuration?
        var state: SentenceTranslationPolicy.State
        private(set) var completedResult: InstantSentenceTranslationResult?
        private(set) var progress: InstantSentenceProgress
        private let sourceCode: String?
        private let modelTarget: String?
        private let now: @MainActor () -> ContinuousClock.Instant
        private let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void
        private let onSnapshot: @MainActor (SentenceInstantStage) -> Void
        private var finished = false
        private var waiters: [CheckedContinuation<InstantSentenceTranslationResult?, Never>] = []
        private var translationTask: Task<Void, Never>?
        private var deadlineTask: Task<Void, Never>?
        private var snapshotPacer = StreamingRefreshPacer()
        private var snapshotDeliveryTask: Task<Void, Never>?
        private var lastSnapshotDeliveryFinishedAt: ContinuousClock.Instant?

        init(
            id: Int, context: PanelRequestContext, plan: SentenceTranslationPolicy.Plan,
            request: InstantSentenceRequest, engine: InstantSentenceEngine, translator: any InstantSentenceTranslating,
            deadline: ContinuousClock.Instant,
            now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock().now },
            sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
                try await ContinuousClock().sleep(until: $0)
            },
            onSnapshot: @escaping @MainActor (SentenceInstantStage) -> Void = { _ in }
        ) {
            self.id = id
            self.context = context
            self.plan = plan
            localConfiguration = (translator as? LocalSentenceTranslator).flatMap { try? $0.configuration.get() }
            self.now = now
            self.sleepUntil = sleepUntil
            self.onSnapshot = onSnapshot
            let expectsModel = plan == .concurrent
            state = SentenceTranslationPolicy.State(expectsModel: expectsModel)
            modelTarget = expectsModel ? context.targetLanguage : nil
            sourceCode = request.sourceLanguage.map(TargetLanguage.displayCode)
            progress = InstantSentenceProgress(engine: engine, deadline: deadline)
            armDeadline()

            // A translator can stay suspended after cancellation. It must own no card or delegate.
            translationTask = Task.detached { [weak self] in
                guard !Task.isCancelled else { return }
                let result = await translator.translate(request, deadline: deadline) { [weak self] event in
                    await self?.receive(event)
                }
                await self?.receiveFinal(result)
            }
        }

        func result() async -> InstantSentenceTranslationResult? {
            let result: InstantSentenceTranslationResult? = await withTaskCancellationHandler {
                guard !Task.isCancelled else { stop(); return nil }
                if finished { return completedResult }
                return await withCheckedContinuation { waiters.append($0) }
            } onCancel: { [weak self] in
                Task { @MainActor [weak self] in self?.stop() }
            }
            return Task.isCancelled ? nil : result
        }

        func stop() {
            finish(nil, cancellingTranslation: true)
        }

        func cancelLocalTranslation() {
            finish(.unavailable(.localRequestFailed, sourceCode: sourceCode, targetCode: context.targetLanguage),
                   cancellingTranslation: true)
        }

        private func receive(_ event: InstantSentenceEvent) {
            guard !finished else { return }
            let receivedAt = now()
            guard receivedAt < progress.deadline else { timeOut(); return }
            switch event {
            case .serverReady:
                guard progress.serverReadyAt == nil else { return }
                progress.serverReady(at: receivedAt)
                armDeadline()
            case .snapshot(let translation):
                guard translation.targetCode == context.targetLanguage,
                      state.receiveInstantSnapshot(translation) else { return }
                progress.receivedText(at: receivedAt)
                armDeadline()
                paceSnapshotDelivery()
            }
        }

        private func paceSnapshotDelivery() {
            switch snapshotPacer.requestUpdate(now: now(), lastUpdateFinishedAt: lastSnapshotDeliveryFinishedAt) {
            case .updateNow:
                cancelSnapshotDelivery()
                deliverSnapshot()
            case .scheduleUpdate(let deadline):
                let sleep = sleepUntil
                snapshotDeliveryTask = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    do { try await sleep(deadline) } catch { return }
                    guard !Task.isCancelled, let self, !self.finished,
                          self.snapshotPacer.consumeScheduledUpdate(at: deadline) else { return }
                    self.snapshotDeliveryTask = nil
                    self.deliverSnapshot()
                }
            case .keepScheduledUpdate:
                break
            }
        }

        private func deliverSnapshot() {
            onSnapshot(self)
            lastSnapshotDeliveryFinishedAt = now()
        }

        private func cancelSnapshotDelivery() {
            snapshotDeliveryTask?.cancel()
            snapshotDeliveryTask = nil
            snapshotPacer.cancelScheduledUpdate()
        }

        private func receiveFinal(_ result: InstantSentenceTranslationResult) {
            guard !finished else { return }
            let receivedAt = now()
            guard receivedAt < progress.deadline else { timeOut(); return }
            let matched = SentenceTranslationPolicy.matchingResult(result, matchingModelTarget: modelTarget)
            if case .translated = matched { progress.finishedText(at: receivedAt) }
            finish(matched, cancellingTranslation: false)
        }

        private func armDeadline() {
            let previous = deadlineTask
            let deadline = progress.deadline
            let sleep = sleepUntil
            deadlineTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                do { try await sleep(deadline) } catch { return }
                guard !Task.isCancelled, let self, self.progress.deadline == deadline else { return }
                self.timeOut()
            }
            previous?.cancel()
        }

        private func timeOut() {
            finish(.unavailable(progress.timeoutReason, sourceCode: sourceCode, targetCode: context.targetLanguage),
                   cancellingTranslation: true)
        }

        private func finish(_ result: InstantSentenceTranslationResult?, cancellingTranslation: Bool) {
            guard !finished else { return }
            finished = true
            completedResult = result
            cancelSnapshotDelivery()
            deadlineTask?.cancel()
            if cancellingTranslation { translationTask?.cancel() }
            deadlineTask = nil
            translationTask = nil
            let pending = waiters
            waiters.removeAll()
            for waiter in pending { waiter.resume(returning: result) }
        }
    }

    private func instantTranslator(
        engine: InstantSentenceEngine, demoLanguages: (first: String, second: String)?
    ) -> any InstantSentenceTranslating {
        switch engine {
        case .macOS:
            return SystemInstantSentenceEngine(
                translator: systemSentenceTranslator,
                firstLanguage: demoLanguages?.first ?? TargetLanguage.firstLanguage,
                secondLanguage: demoLanguages?.second ?? TargetLanguage.secondLanguage,
                targetOverride: launchMode.demoTarget
            )
        case .localModel:
            let configuration: Result<LocalTranslationSettings.Configuration, InstantSentenceTranslationUnavailable>
            if let path = launchMode.demoLocalModelPath {
                let model = URL(fileURLWithPath: path).path
                let executable = launchMode.demoLlamaServerPath.map { URL(fileURLWithPath: $0).path }
                configuration = LocalTranslationSettings(modelPath: model, serverPath: executable).configuration()
            } else {
                configuration = LocalTranslationSettings.load(defaults: .standard).configuration()
            }
            return LocalSentenceTranslator(
                configuration: configuration,
                server: localServer(directory: demoServerDirectory ?? LocalTranslationServer.supportDirectory()),
                http: localTranslationHTTP
            )
        }
    }

    private func runSentenceRequest(
        id: Int, context: PanelRequestContext, recognisedSource: Locale.Language?,
        plan: SentenceTranslationPolicy.Plan, startedAt: ContinuousClock.Instant,
        demoLanguages: (first: String, second: String)? = nil
    ) async -> (result: InstantSentenceTranslationResult, progress: InstantSentenceProgress)? {
        guard !Task.isCancelled, id == requestSeq else { return nil }
        guard plan != .modelOnly else {
            await runSentenceModel(id: id, context: context)
            return nil
        }

        let engine = demoLanguages != nil ? launchMode.demoTranslationEngine : LocalTranslationSettings.engine(
            defaults: .standard, supportsSystemTranslation: AppleSentenceTranslator.isSupported
        )
        let request = InstantSentenceRequest(
            text: context.source, sourceLanguage: recognisedSource, targetCode: context.targetLanguage
        )
        let stage = SentenceInstantStage(
            id: id, context: context, plan: plan, request: request, engine: engine,
            translator: instantTranslator(engine: engine, demoLanguages: demoLanguages),
            deadline: startedAt.advanced(by: .seconds(10)),
            onSnapshot: { [weak self] stage in self?.updateInstantSentenceCard(stage) }
        )
        if stage.localConfiguration != nil { localInstantStage = stage }
        defer { stage.stop() }
        panel.model.refining = true
        panel.model.subtitle = SentenceTranslationPolicy.waitingSubtitle
        panel.present()
        if demoLanguages != nil, engine == .localModel {
            panel.model.compact = false
            panel.refresh()
        }
        autoReadSentenceIfEligible()

        if plan == .instantOnly {
            guard let result = await runInstantSentenceStage(stage) else { return nil }
            return (result, stage.progress)
        }

        async let instant = runInstantSentenceStage(stage)
        await runSentenceModel(id: id, context: context, instantStage: stage)
        guard !Task.isCancelled, id == requestSeq, !stage.state.hasModelText else {
            stage.stop()
            return nil
        }
        guard let result = await instant else { return nil }
        return (result, stage.progress)
    }

    private func runSentenceModel(id: Int, context: PanelRequestContext, instantStage: SentenceInstantStage? = nil) async {
        let source = context.source
        let src = context.sourceLanguage
        let tgt = context.targetLanguage
        if BYOKConfig.sentenceAnalysisEnabled, let engine = structuredRefiner() {
            await runSentence(id: id, source: source, src: src, tgt: tgt, engine: engine, instantStage: instantStage)
            return
        }
        let refiner = await activeRefiner()
        guard !Task.isCancelled, id == requestSeq else { return }
        if let refiner {
            await runPrimary(id: id, source: source, src: src, tgt: tgt, refiner: refiner, instantStage: instantStage)
        } else if let instantStage {
            instantStage.state.modelUnavailable()
            updateInstantSentenceCard(instantStage)
        } else {
            presentNeedsModel()
        }
    }

    private func runInstantSentenceStage(_ stage: SentenceInstantStage) async -> InstantSentenceTranslationResult? {
        guard let result = await stage.result(), acceptsInstantUpdate(stage), !stage.state.hasModelText else {
            return nil
        }
        stage.state.receiveInstantResult(result)
        updateInstantSentenceCard(stage)
        return result
    }

    private func acceptsInstantUpdate(_ stage: SentenceInstantStage) -> Bool {
        SentenceTranslationPolicy.acceptsInstantUpdate(
            requestID: stage.id, currentRequestID: requestSeq, cardID: stage.context.cardID,
            currentCardID: panel.model.context?.cardID, isCancelled: Task.isCancelled
        )
    }

    private func updateInstantSentenceCard(_ stage: SentenceInstantStage) {
        guard acceptsInstantUpdate(stage) else { return }
        let context = stage.context
        let model = panel.model
        switch stage.state.presentation {
        case .unchanged:
            break
        case .waitingForInstant:
            model.subtitle = SentenceTranslationPolicy.waitingSubtitle
            panel.refresh()
        case .waitingForModel:
            model.refined = ""
            model.copyText = nil
            model.copyConfirmed = false
            model.subtitle = SentenceTranslationPolicy.waitingSubtitle
            model.essentialSubtitle = false
            panel.refresh()
        case .streaming(let translation, _), .preview(let translation):
            model.refined = translation.text
            if stage.progress.engine == .localModel { publishStreamingCopy(translation.text) }
            let status: SentenceTranslationPolicy.InstantSubtitleStatus
            if case .streaming(_, let modelPending) = stage.state.presentation {
                status = modelPending ? .modelPending : .streaming
            } else {
                status = .modelPending
            }
            let subtitle = SentenceTranslationPolicy.instantSubtitle(
                for: translation, status: status, engine: stage.progress.engine
            )
            model.subtitle = subtitle.text
            model.essentialSubtitle = subtitle.isEssential
            appendTruncationNote(source: context.source)
            panel.refreshWhileStreaming()
        case .finished(let translation, let modelFailure):
            let status = modelFailure.map(SentenceTranslationPolicy.InstantSubtitleStatus.modelFailed) ?? .finished
            finishInstantSentenceCard(translation, stage: stage, status: status)
        case .interrupted(let translation):
            finishInstantSentenceCard(translation, stage: stage, status: .interrupted)
        case .missingModel:
            presentNeedsModel(reusesCard: true)
        case .instantUnavailable(let reason):
            let card = SentenceTranslationPolicy.unavailableCard(for: reason)
            presentSettingsMessage(
                card, destination: SentenceTranslationPolicy.settingsDestination(for: reason, isDemo: launchMode.isDemo),
                reusesCard: true
            )
        case .modelFailure(let message):
            showModelTranslationFailure(source: context.source, subtitle: message)
        }
    }

    private func finishInstantSentenceCard(
        _ translation: InstantSentenceTranslation, stage: SentenceInstantStage,
        status: SentenceTranslationPolicy.InstantSubtitleStatus
    ) {
        let context = stage.context
        let model = panel.model
        if case .interrupted = status { failSentenceAutoRead(stopsReading: false) }
        model.context = PanelRequestContext(
            cardID: context.cardID, source: context.source, kind: .sentence,
            sourceLanguage: translation.sourceCode, targetLanguage: translation.targetCode,
            likelySourceLanguage: context.likelySourceLanguage
        )
        model.refining = false
        model.refined = translation.text
        model.finishedTranslation = translation.text
        let subtitle = SentenceTranslationPolicy.instantSubtitle(
            for: translation, status: status, engine: stage.progress.engine
        )
        model.subtitle = subtitle.text
        model.essentialSubtitle = subtitle.isEssential
        appendTruncationNote(source: context.source)
        publishPlainResultActions(translation.text, allowsVocabulary: false)
        panel.refresh()
        autoReadSentenceIfEligible()
        if !launchMode.isDemo {
            HistoryStore.record(source: context.source, result: translation.text, subtitle: model.subtitle)
        }
    }

    private func beginModelTranslation(
        subtitle: String, reusesCard: Bool = false, instantStage: SentenceInstantStage?
    ) {
        if let instantStage {
            switch instantStage.state.presentation {
            case .preview, .streaming: return
            default: break
            }
        } else {
            resetWordCard()
        }
        panel.model.refining = true
        panel.model.subtitle = subtitle
        if reusesCard || instantStage != nil { panel.refresh() } else { panel.present() }
        autoReadSentenceIfEligible()
    }

    private func publishModelTranslation(
        _ text: String, translatingSubtitle: String, instantStage: SentenceInstantStage?, isFinal: Bool = false
    ) {
        if let instantStage {
            switch instantStage.state.receiveModelSnapshot(text, isFinal: isFinal) {
            case .ignore, .hold:
                return
            case .firstText:
                if instantStage.progress.engine == .localModel { instantStage.stop() }
                panel.model.subtitle = translatingSubtitle
                panel.model.essentialSubtitle = false
            case .subsequentText:
                break
            }
        }
        panel.model.refined = text
        publishStreamingCopy(text)
        panel.refreshWhileStreaming()
    }

    /// Puts a finished model translation on the card if it was held back behind a longer instant one.
    private func publishHeldModelTranslation(
        _ text: String, translatingSubtitle: String, instantStage: SentenceInstantStage?
    ) {
        guard let instantStage, !instantStage.state.hasModelText else { return }
        publishModelTranslation(text, translatingSubtitle: translatingSubtitle, instantStage: instantStage, isFinal: true)
    }

    private func handleSentenceModelFailure(_ subtitle: String, instantStage: SentenceInstantStage?) -> Bool {
        guard let instantStage, instantStage.state.modelFailed(subtitle) else { return false }
        updateInstantSentenceCard(instantStage)
        return true
    }

    private func showModelTranslationFailure(source: String, subtitle: String) {
        failSentenceAutoRead()
        panel.model.refining = false
        panel.model.refined = source
        applyResultPayload(nil)
        panel.model.subtitle = subtitle
        panel.model.essentialSubtitle = true
        panel.refresh()
    }

    /// Sentence = PROGRESSIVE: stream the translation first (instant feel), THEN append the syntax analysis,
    /// so the user isn't staring at a spinner while one big combined call completes.
    private func runSentence(id: Int, source: String, src: String, tgt: String, engine: StructuredRefineEngine,
                             instantStage: SentenceInstantStage? = nil) async {
        guard !Task.isCancelled, id == requestSeq else { return }
        let translatingSubtitle = String(localized: "\(src) → \(tgt) · \(engine.label) translating…")
        beginModelTranslation(subtitle: translatingSubtitle, instantStage: instantStage)
        // Stage 2 (analysis) runs CONCURRENTLY with stage 1: it analyses the SOURCE, not the translation,
        // so it needn't wait for the stream to finish. The full card lands at max(translation, analysis)
        // instead of their sum. If the translation fails below, the early return cancels this child task.
        async let analysisResult = engine.structured(
            kind: .sentence, source: source, firstLanguage: tgt, secondLanguage: TargetLanguage.firstLanguage)
        // Stage 1 — streamed translation; retry once on an empty 200 (transient, mirrors runPrimary).
        var translation = ""
        for _ in 0..<2 {
            translation = ""
            do {
                for try await text in engine.refine(source: source, draft: "", targetCode: tgt) {
                    guard !Task.isCancelled, id == requestSeq else { return }
                    translation = text
                    publishModelTranslation(text, translatingSubtitle: translatingSubtitle, instantStage: instantStage)
                }
            } catch {
                guard !Task.isCancelled, id == requestSeq else { return }
                let failure = String(localized: "Translation failed (\(engine.label)\(engine.provenance)) · \(TransportErrorDescription.message(for: error))")
                if handleSentenceModelFailure(failure, instantStage: instantStage) { return }
                guard !translation.isEmpty else {
                    showModelTranslationFailure(source: source, subtitle: failure)
                    return
                }
                failSentenceAutoRead(stopsReading: false)
                panel.model.refining = false
                panel.model.refined = translation
                panel.model.finishedTranslation = translation
                publishPlainResultActions(translation, allowsVocabulary: false)
                panel.model.subtitle = failure
                panel.model.essentialSubtitle = true
                appendTruncationNote(source: source)
                panel.refresh()
                HistoryStore.record(source: source, result: translation, subtitle: panel.model.subtitle)
                return
            }
            guard !Task.isCancelled, id == requestSeq else { return }
            if !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { break }   // content → stage 2
            // empty 200 → loop retries once
        }
        guard !Task.isCancelled, id == requestSeq else { return }
        guard !translation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let failure = String(localized: "Translation failed (\(engine.label)\(engine.provenance)) · empty model response")
            if !handleSentenceModelFailure(failure, instantStage: instantStage) {
                showModelTranslationFailure(source: source, subtitle: failure)
            }
            return
        }
        publishHeldModelTranslation(translation, translatingSubtitle: translatingSubtitle, instantStage: instantStage)
        panel.model.finishedTranslation = translation
        // Stage 2 — syntax analysis appended (translation stays on screen).
        panel.model.subtitle = String(localized: "\(src) → \(tgt) · \(engine.label) analysing…")
        panel.refresh()
        autoReadSentenceIfEligible()
        var analysisFailed = false
        do {
            // Await the analysis started concurrently above (firstLanguage = resolved TARGET; secondLanguage
            // = the user's NATIVE language, so grammar points read in the native tongue even when translating
            // out of it). It has been running during the translation stream, so this usually returns at once.
            let result = try await analysisResult
            guard !Task.isCancelled, id == requestSeq else { return }
            if case .sentence(var analysis) = result {
                analysis.refinedTranslation = translation   // keep the stage-1 translation stable (no flicker)
                if InputClassifier.isMultiSentence(source) {
                    // A paragraph has no single S/V/O — drop it, keep the grammar points + notes.
                    analysis.syntax.subject = ""; analysis.syntax.predicate = ""; analysis.syntax.objects = []
                }
                panel.model.analysis = analysis
                panel.model.structured = true
            }
        } catch {
            guard !Task.isCancelled, id == requestSeq else { return } // syntax failed → keep the translation, but say so
            analysisFailed = true
        }
        panel.model.refining = false
        // Translation succeeded either way; be honest when only the syntax analysis failed.
        panel.model.subtitle = "\(src) → \(tgt) · \(engine.label)\(engine.provenance)" + (analysisFailed ? String(localized: " · analysis failed") : "")
        panel.model.essentialSubtitle = analysisFailed   // partial failure stays visible in 简洁浮窗
        publishCompletedTranslation(translation, source: source, allowsVocabulary: false, instantStage: instantStage)
    }

    /// The user's CONFIGURED model wins: if BYOK is ready, use its protocol-native engine so the model and
    /// supported options apply. Apple FM is only the fallback when no BYOK is set up.
    private func activeRefiner() async -> (any RefineEngine)? {
        if let snapshot = BYOKConfig.snapshot() {
            return BYOKEngineFactory.make(snapshot: snapshot)
        }
        if await fmEngine.isAvailable() { return fmEngine }
        return nil
    }

    /// Plain streamed translation. `tgt` is resolved by the caller via TargetLanguage.
    /// `reusesCard`: true when called as a structured-fallback (card already presented → just refresh).
    private func runPrimary(id: Int, source: String, src: String, tgt: String, refiner: RefineEngine,
                            reusesCard: Bool = false, instantStage: SentenceInstantStage? = nil) async {
        guard !Task.isCancelled, id == requestSeq else { return }
        let translatingSubtitle = String(localized: "\(src) → \(tgt) · \(refiner.label) translating…")
        beginModelTranslation(subtitle: translatingSubtitle, reusesCard: reusesCard, instantStage: instantStage)
        // Retry once if NOTHING streams: a transient empty 200 (some models occasionally emit no content
        // delta) or a handshake blip should self-heal rather than fail. A partial stream is kept as-is —
        // re-streaming would flicker the card — so only an empty result triggers the retry, and only
        // when the failure can plausibly clear (TranslationFlowPolicy.shouldRetry).
        var accumulated = ""
        var lastError: Error = RefineError.message(String(localized: "Empty model response"))
        for _ in 0..<2 {
            accumulated = ""
            do {
                for try await text in refiner.refine(source: source, draft: "", targetCode: tgt) {
                    guard !Task.isCancelled, id == requestSeq else { return }
                    accumulated = text
                    publishModelTranslation(text, translatingSubtitle: translatingSubtitle, instantStage: instantStage)
                }
                guard !Task.isCancelled, id == requestSeq else { return }
                if !accumulated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    publishHeldModelTranslation(
                        accumulated, translatingSubtitle: translatingSubtitle, instantStage: instantStage
                    )
                    panel.model.refining = false
                    panel.model.finishedTranslation = accumulated
                    panel.model.subtitle = "\(src) → \(tgt) · \(refiner.label)\(refiner.provenance)"
                    publishCompletedTranslation(accumulated, source: source, allowsVocabulary: true, instantStage: instantStage)
                    return
                }
                lastError = RefineError.message(String(localized: "Empty model response"))   // empty 200 → retry
            } catch {
                guard !Task.isCancelled, id == requestSeq else { return }
                lastError = error
                let partial = accumulated.trimmingCharacters(in: .whitespacesAndNewlines)
                if !partial.isEmpty {
                    let interrupted = String(localized: "Translation interrupted (\(refiner.label)\(refiner.provenance)) · \(TransportErrorDescription.message(for: error))")
                    // A partial model text still held behind the instant translation is dropped; that stays.
                    if handleSentenceModelFailure(interrupted, instantStage: instantStage) { return }
                    // Content streamed then interrupted → keep it; mark interrupted (don't retry/flicker).
                    failSentenceAutoRead(stopsReading: false)
                    panel.model.refining = false
                    panel.model.finishedTranslation = accumulated
                    panel.model.subtitle = interrupted
                    panel.model.essentialSubtitle = true
                    appendTruncationNote(source: source)
                    publishPlainResultActions(accumulated, allowsVocabulary: false)
                    HistoryStore.record(source: source, result: accumulated, subtitle: panel.model.subtitle)
                    panel.refresh()
                    return
                }
                if !TranslationFlowPolicy.shouldRetry(after: error) { break }   // deterministic → fail now
            }
        }
        // No attempt produced anything → show the original + failure.
        guard !Task.isCancelled, id == requestSeq else { return }
        let failure = String(localized: "Translation failed (\(refiner.label)\(refiner.provenance)) · \(TransportErrorDescription.message(for: lastError))")
        if !handleSentenceModelFailure(failure, instantStage: instantStage) {
            showModelTranslationFailure(source: source, subtitle: failure)
        }
    }

    private func publishCompletedTranslation(
        _ text: String, source: String, allowsVocabulary: Bool, instantStage: SentenceInstantStage?
    ) {
        appendTruncationNote(source: source)
        let historySubtitle = panel.model.subtitle
        if let instantStage, acceptsInstantUpdate(instantStage),
           let notice = SentenceTranslationPolicy.downloadNote(
               plan: instantStage.plan, systemResult: instantStage.completedResult, notifiedPairs: notifiedDownloadPairs,
               isDemo: launchMode.isDemo, appendingTo: historySubtitle
           ) {
            notifiedDownloadPairs.insert(notice.pair)
            panel.model.subtitle = notice.subtitle.text
            panel.model.essentialSubtitle = notice.subtitle.isEssential
        }
        publishPlainResultActions(text, allowsVocabulary: allowsVocabulary)
        panel.refresh()
        autoReadSentenceIfEligible()
        HistoryStore.record(source: source, result: text, subtitle: historySubtitle)
    }

    /// Says in the footer when only part of the selection was translated; essential, so it stays
    /// visible in compact mode.
    private func appendTruncationNote(source: String) {
        guard let note = TranslationFlowPolicy.truncationNote(for: source) else { return }
        panel.model.subtitle += " · " + note
        panel.model.essentialSubtitle = true
    }

    // MARK: - Pronunciation

    @discardableResult
    private func speakCardRequest(_ request: CardSpeechRequest) -> Bool {
        speechSelfTest?.prepare(request)
        let accepted = speech.speak(request)
        panel.model.startedPassageText = SentenceSpeech.startedPassageText(
            after: request, isSpeaking: speech.isSpeaking(request.id),
            previous: panel.model.startedPassageText
        )
        return accepted
    }

    /// Waits for heteronym spans until the deadline. The request must still match the card afterwards.
    private func startPassage(
        _ request: CardSpeechRequest, generation: UInt64, requestedAt: ContinuousClock.Instant, automatic: Bool = false
    ) {
        let deadline = requestedAt.advanced(by: PassageSpans.waitDuration(automatic: automatic))
        let cardID = request.id.cardID
        let accent = SpeechConfig.readingAccent
        let model = panel.model
        model.preparePassageSpans(accent: accent)
        let side = model.tokenisedSide
        let store = model.passageSpans
        let key = PassageSpans.key(side: side, accent: accent)
        guard let pending = key, store.isComputing(cardID: cardID, key: pending) else {
            let ready = key.flatMap { store.spans(cardID: cardID, key: $0) }
            submitPassage(PassageSpans.request(request, side: side, key: key, spans: ready), automatic: automatic)
            return
        }
        wordLookup = Task { [weak self] in
            let spans = await store.spans(cardID: cardID, key: pending, waitingUntil: deadline)
            guard !Task.isCancelled, let self,
                  self.panel.model.speechActions.isCurrent(generation) else { return }
            let model = self.panel.model
            let current = PassageSpans.requestAfterWait(
                request, current: model.passageRequest, side: model.tokenisedSide,
                accent: SpeechConfig.readingAccent, key: pending, spans: spans
            )
            self.submitPassage(current, automatic: automatic)
        }
    }

    private func submitPassage(_ request: CardSpeechRequest?, automatic: Bool) {
        if automatic {
            pendingAutoReadGeneration = nil
            // The card's passage can change while spans are pending.
            guard request != nil else {
                autoReadSentenceIfEligible()
                return
            }
            guard sentenceAutoReadRequest() != nil else { return }
        }
        guard let request else { return }
        let accepted = speakCardRequest(request)
        if automatic, accepted {
            lastAutoReadCardID = request.id.cardID
        }
    }

    private func sentenceAutoReadRequest() -> CardSpeechRequest? {
        let model = panel.model
        guard panel.isVisible, let context = model.context, context.kind == .sentence,
              !model.sentenceAutoReadFailed else { return nil }
        let isSelfTestCard = speechSelfTest?.autoReadCardID == context.cardID
        let isAid = !launchMode.allowsSentenceAutoRead && !isSelfTestCard
        let enabled = isSelfTestCard || (!isAid && SpeechConfig.autoReadSentence)
        guard let request = model.passageRequest else { return nil }
        let voicesReady = enabled && speech.canSpeak(language: request.language)
        guard HeadwordReadings.shouldAutoReadSentence(
            enabled: enabled,
            isAid: isAid,
            kind: context.kind,
            isWordCard: model.isWordCard,
            request: request,
            translationUnderWay: model.refining,
            translationFinished: model.finishedTranslation != nil,
            voicesReady: voicesReady,
            manualActionOnCard: model.speechActions.hadManualAction(on: context.cardID),
            tokenisedSide: voicesReady ? model.tokenisedSide : nil,
            lastAutoReadCardID: lastAutoReadCardID
        ) else { return nil }
        return request
    }

    private func autoReadSentenceIfEligible() {
        let model = panel.model
        if let pendingAutoReadGeneration, model.speechActions.isCurrent(pendingAutoReadGeneration) { return }
        guard let request = sentenceAutoReadRequest() else { return }
        wordLookup?.cancel()
        let generation = model.speechActions.begin()
        pendingAutoReadGeneration = generation
        startPassage(request, generation: generation, requestedAt: ContinuousClock().now,
                     automatic: true)
    }

    /// Ends automatic reading on the current sentence card after a failed or interrupted translation: none
    /// starts on it any more. One under way stops only with `stopsReading`, when the tappable source leaves
    /// the card; a kept partial translation leaves the source on screen, so its reading continues.
    private func failSentenceAutoRead(stopsReading: Bool = true) {
        let model = panel.model
        guard let context = model.context, context.kind == .sentence else { return }
        model.sentenceAutoReadFailed = true
        guard stopsReading, lastAutoReadCardID == context.cardID,
              !model.speechActions.hadManualAction(on: context.cardID),
              speech.state.speakingID?.cardID == context.cardID else { return }
        speech.stop()
    }

    /// Keeps passage spans ready as the card or the accent changes.
    private func observePassageSpans() {
        let accent = SpeechConfig.readingAccent
        withObservationTracking {
            panel.model.preparePassageSpans(accent: accent)
        } onChange: { [weak self] in
            // Fires before the new value is stored; act on the next turn of the main actor.
            Task { @MainActor [weak self] in self?.observePassageSpans() }
        }
        guard defaultsObservation == nil else { return }
        lastPassageSettings = PassageSpans.Settings(accent: accent)
        defaultsObservation = NotificationObservation(
            center: .default, name: UserDefaults.didChangeNotification
        ) { [weak self] in
            guard let self else { return }
            let settings = PassageSpans.Settings(accent: SpeechConfig.readingAccent)
            guard settings != self.lastPassageSettings else { return }
            self.lastPassageSettings = settings
            self.panel.model.preparePassageSpans(accent: settings.accent)
        }
    }

    /// Reads a tapped word of the tokenised side. English words get their reading from the sentence
    /// (part of speech plus dictionary groups), looked up off the main actor; the result is dropped
    /// when the card or its text changed meanwhile. Tapping the word that is speaking stops it.
    private func tapWord(cardID: UUID, side: PassageSide, run: Int) {
        let id = CardSpeechID.token(card: cardID, word: run)
        guard CardSpeechGate.allows(id, currentCardID: panel.model.context?.cardID),
              let tokenised = panel.model.tokenisedSide, tokenised.side == side,
              tokenised.runs.indices.contains(run), tokenised.runs[run].kind == .word else { return }
        wordLookup?.cancel()
        let generation = panel.model.speechActions.beginManual(on: cardID)
        guard speech.beginToggle(id) else { return }
        let accent = SpeechConfig.readingAccent
        guard HeadwordReadings.isEnglish(tokenised.language) else {
            panel.model.wordCaption = nil
            if let request = SentenceSpeech.tokenRequest(
                cardID: cardID, side: tokenised, run: run, accent: accent, reading: nil
            ) {
                speechSelfTest?.prepare(request)
                speech.speak(request)
            }
            panel.refresh()
            return
        }
        let target = tokenised.runs[run]
        let text = tokenised.text
        let language = tokenised.language
        wordLookup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let lookup = Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return TokenContext.empty }
                return TokenContext.lookUp(run: target, in: text, language: language)
            }
            let context = await withTaskCancellationHandler {
                await lookup.value
            } onCancel: {
                lookup.cancel()
            }
            guard !Task.isCancelled, let self,
                  self.panel.model.speechActions.isCurrent(generation) else { return }
            guard SentenceSpeech.acceptsTap(
                cardID: cardID, text: text,
                currentCardID: self.panel.model.context?.cardID, current: self.panel.model.tokenisedSide
            ) else { return }
            let reading = SentenceSpeech.reading(word: target.text, context: context, accent: accent)
            self.panel.model.wordCaption = SentenceSpeech.caption(reading)
            if let request = SentenceSpeech.tokenRequest(
                cardID: cardID, side: tokenised, run: run, accent: accent, reading: reading
            ) {
                self.speechSelfTest?.prepare(request)
                self.speech.speak(request)
            }
            self.panel.refresh()
        }
    }

    /// Looks up the headword's pronunciation groups off the main actor; the result is dropped when the
    /// card has changed meanwhile. Redirected system entries and text that cannot be English get no groups at once.
    private func startPronunciationLookup() {
        pronunciationLookup?.cancel()
        guard let context = panel.model.context else { return }
        let cardID = context.cardID
        let term = context.source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !panel.model.systemEntryIsRedirect,
              HeadwordReadings.shouldLookUpGroups(
                  sourceLanguage: context.sourceLanguage, headword: term, likelyLanguage: context.likelySourceLanguage
              ) else {
            applyPronunciationGroups([], cardID: cardID)
            return
        }
        pronunciationLookup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let lookup = Task.detached(priority: .userInitiated) { () -> [PronunciationGroup] in
                guard !Task.isCancelled else { return [] }
                return SystemDictionary.headwordPronunciationGroups(for: term)
            }
            let groups = await withTaskCancellationHandler {
                await lookup.value
            } onCancel: {
                lookup.cancel()
            }
            guard !Task.isCancelled else { return }
            self?.applyPronunciationGroups(groups, cardID: cardID)
        }
    }

    private func applyPronunciationGroups(_ groups: [PronunciationGroup], cardID: UUID) {
        guard HeadwordReadings.acceptsLookup(
            for: cardID, currentCardID: panel.model.context?.cardID, isWordCard: panel.model.isWordCard
        ) else { return }
        panel.model.pronunciationGroups = groups
        panel.refresh()
        autoPlayIfEligible()
    }

    /// Re-checks auto-play whenever the controller publishes a voice list, whichever load produced it.
    private func observeVoicePublications() {
        withObservationTracking {
            _ = speech.voices
        } onChange: { [weak self] in
            // Fires before the new value is stored; act on the next turn of the main actor.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.speechSelfTest == nil { self.autoPlayIfEligible() }
                self.autoReadSentenceIfEligible()
                self.observeVoicePublications()
            }
        }
    }

    /// Reads the headword once per card when the user turned auto-play on. Called when the groups, the
    /// on-device translation, the AI entry or the voice list arrive; it speaks as soon as the card shows the
    /// headword with its buttons, which on a dictionary miss is the selection itself.
    private func autoPlayIfEligible() {
        let model = panel.model
        guard let request = model.autoPlayRequest(
            enabled: SpeechConfig.autoPlayWord,
            isAid: launchMode.isDemo,
            readingAccent: SpeechConfig.readingAccent,
            lastAutoPlayedCardID: lastAutoPlayedCardID
        ) else { return }
        wordLookup?.cancel()
        _ = model.speechActions.begin()
        if speech.speak(request) {
            lastAutoPlayedCardID = request.id.cardID
        }
    }

    private func cancelCurrentTranslation() {
        currentTranslation?.cancel()
        currentTranslation = nil
        pendingAIWord = nil
        requestSeq &+= 1   // invalidate any in-flight result so a late snapshot can't render
        panel.model.invalidateResultActions()
    }

    @objc func openSettings() { settingsController.show() }
    @objc func openVocabulary() { vocabularyController.show() }

    func userWindowDidOpen(_ owner: AnyObject) {
        activeUserWindows.insert(ObjectIdentifier(owner))
        NSApp.setActivationPolicy(.regular)
    }

    func userWindowWillClose(_ owner: AnyObject) {
        activeUserWindows.remove(ObjectIdentifier(owner))
        // Closing the window cannot complete a snapshot before the PNG is written.
        guard launchMode.settingsSnapshotPath == nil else { return }
        if activeUserWindows.isEmpty {
            if launchMode.isDemo {
                NSApp.terminate(nil)
            } else {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    /// Standard main menu so text fields get Cut/Copy/Paste/Select All (an LSUIElement app has none,
    /// so ⌘C/⌘V/⌘X/⌘A wouldn't reach the first responder — that's why Settings fields couldn't paste).
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "About GlossPop"),
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = NSMenuItem(title: String(localized: "Settings…"), action: #selector(AppDelegate.openSettings), keyEquivalent: ",")
        appMenu.addItem(prefs)
        appMenu.addItem(
            withTitle: String(localized: "Vocabulary"),
            action: #selector(AppDelegate.openVocabulary),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Hide GlossPop"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: String(localized: "Quit GlossPop"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: String(localized: "Edit"))
        editMenu.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // Window menu — without it ⌘W can't close the Settings window (whole main menu is custom).
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: String(localized: "Window"))
        windowMenu.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: String(localized: "Minimise"), action: #selector(NSWindow.miniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        return main
    }

    private static func cocoaModifiers(fromCarbon m: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if m & UInt32(cmdKey) != 0 { f.insert(.command) }
        if m & UInt32(optionKey) != 0 { f.insert(.option) }
        if m & UInt32(controlKey) != 0 { f.insert(.control) }
        if m & UInt32(shiftKey) != 0 { f.insert(.shift) }
        return f
    }

    // MARK: - Menu bar

    private func setUpMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusBarIcon.image(badged: updateReminder.reminder.isBadged)
        updateReminder.onChange = { [weak self] in
            guard let self else { return }
            self.statusItem?.button?.image = StatusBarIcon.image(badged: self.updateReminder.reminder.isBadged)
        }
        let menu = NSMenu()
        menu.delegate = self          // repopulated on each open → fresh hotkey title + history
        item.menu = menu
        self.statusItem = item
    }

    // Rebuild the menu each time it opens so the chord title + history stay current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(NSMenuItem.sectionHeader(title: "GlossPop \(state.versionString)"))   // system header style
        if let reminderTitle = updateReminder.reminder.menuTitle {
            // Checking again while an update is pending brings Sparkle's alert to the front.
            let reminder = NSMenuItem(title: reminderTitle,
                                      action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
            reminder.target = updaterController
            menu.addItem(reminder)
        }
        // No keyEquivalent — the chord is the GLOBAL Carbon hotkey; a menu key-equiv would double-fire.
        let chord = Self.hotKeyDisplay
        let captureTitle = hotKeyOK ? String(localized: "Translate Selection") : String(localized: "Translate Selection (\(chord) failed to register · click here)")
        let capture = NSMenuItem(title: captureTitle, action: #selector(captureFromMenu), keyEquivalent: "")
        // Right-aligned shortcut like every system menu (the debounce in handleHotKey guards the
        // historical double-fire). Single printable keys only — special keys keep the title form.
        if hotKeyOK, let keyEquivalent = KeyChord.menuKeyEquivalent(
            keyCode: HotKeyConfig.keyCode, displayKey: HotKeyConfig.displayKey) {
            capture.keyEquivalent = keyEquivalent
            capture.keyEquivalentModifierMask = Self.cocoaModifiers(fromCarbon: HotKeyConfig.modifiers)
        } else if hotKeyOK {
            capture.title = String(localized: "Translate Selection (\(chord))")
        }
        capture.target = self
        menu.addItem(capture)

        let historyItem = NSMenuItem(title: String(localized: "Recent Translations"), action: nil, keyEquivalent: "")
        historyItem.submenu = buildHistoryMenu()
        menu.addItem(historyItem)
        let vocabulary = NSMenuItem(
            title: String(localized: "Vocabulary"),
            action: #selector(openVocabulary),
            keyEquivalent: ""
        )
        vocabulary.target = self
        menu.addItem(vocabulary)

        // A major-OS upgrade can de-approve the login item with no in-app signal; surface the live
        // state as a passive menu action (no popup) that deep-links to System Settings ▸ Login Items.
        // Gated on the launch-time flag so a deliberate mid-run revoke is never nagged about.
        if LoginItem.nudgeForApproval, LoginItem.requiresApproval {
            let approve = NSMenuItem(title: String(localized: "Approve Launch at Login…"),
                                     action: #selector(approveLoginItem), keyEquivalent: "")
            approve.target = self
            menu.addItem(approve)
        }

        let settings = NSMenuItem(title: String(localized: "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let updates = NSMenuItem(title: String(localized: "Check for Updates…"),
                                 action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        updates.target = updaterController
        menu.addItem(updates)
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit GlossPop"),
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    private func buildHistoryMenu() -> NSMenu {
        let sub = NSMenu()
        guard HistoryStore.isEnabled else {   // off → don't decode the store on every menu open
            let off = NSMenuItem(title: String(localized: "History is off (Settings ▸ General)"), action: nil, keyEquivalent: ""); off.isEnabled = false
            sub.addItem(off)
            return sub
        }
        let entries = HistoryStore.all()
        if entries.isEmpty {
            let empty = NSMenuItem(title: String(localized: "(Empty)"), action: nil, keyEquivalent: ""); empty.isEnabled = false
            sub.addItem(empty)
            return sub
        }
        for entry in entries.prefix(15) {
            let title = "\(snippet(entry.source, 24)) → \(snippet(entry.result, 28))"
            let it = NSMenuItem(title: title, action: #selector(openHistory(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = entry
            it.toolTip = "\(entry.source) → \(entry.result)"   // hover reveals the full pair
            sub.addItem(it)
        }
        sub.addItem(.separator())
        let clear = NSMenuItem(title: String(localized: "Clear History"), action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        sub.addItem(clear)
        return sub
    }

    private func snippet(_ s: String, _ n: Int) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ")
        return one.count > n ? String(one.prefix(n)) + "…" : one
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        sourceAppBeforeMenu = app
    }

    @objc private func captureFromMenu() {
        // The status menu took key focus; bring the source app back and let focus settle before reading its
        // selection (otherwise AX sees our app / nothing, and a synthetic ⌘C copies from the wrong place).
        if let src = sourceAppBeforeMenu, !src.isTerminated,
           src.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            src.activate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.handleHotKey() }
        } else {
            handleHotKey()
        }
    }

    @objc private func approveLoginItem() { LoginItem.openSystemSettings() }

    @objc private func openHistory(_ sender: NSMenuItem) {
        guard let entry = sender.representedObject as? HistoryEntry else { return }
        cancelCurrentTranslation()
        let context = PanelRequestContext(
            cardID: UUID(),
            source: entry.source,
            kind: .sentence,
            sourceLanguage: "auto",
            targetLanguage: "auto"
        )
        panel.model.beginCard(context: context)
        panel.model.refined = entry.result
        panel.model.finishedTranslation = entry.result
        panel.model.subtitle = String(localized: "\(entry.subtitle) · history")
        applyResultPayload(
            PanelResultActionBuilder.plain(
                context: context,
                text: entry.result,
                allowsVocabulary: false
            )
        )
        panel.present()
    }

    @objc private func clearHistory() {
        HistoryStore.clear()
        statusItem?.menu?.cancelTracking() // close the menu so stale items aren't left visible/clickable
    }
}
