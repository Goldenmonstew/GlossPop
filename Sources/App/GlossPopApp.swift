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
    private static let demoLookUpFlag = "--demo-look-up"
    private static let demoWindowFlag = "--demo-window"
    private static let windowSnapshotFlag = "--window-snapshot"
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
        demoLookUpFlag,
        demoWindowFlag,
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
    let demoLookUp: String?
    /// The text to look up in the demo window; "" shows the window before the first look-up.
    let demoWindow: String?
    let windowSnapshotPath: String?
    let windowSnapshotError: String?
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
        demoLookUp = Self.value(after: Self.demoLookUpFlag, in: arguments)
        let showsDemoWindow = arguments.contains(Self.demoWindowFlag)
        demoWindow = showsDemoWindow ? Self.value(after: Self.demoWindowFlag, in: arguments) ?? "" : nil
        windowSnapshotPath = Self.verificationValue(after: Self.windowSnapshotFlag, in: arguments)
        if windowSnapshotPath == nil, arguments.contains(Self.windowSnapshotFlag) {
            windowSnapshotError = "--window-snapshot requires a PNG path."
        } else if windowSnapshotPath != nil, !showsDemoWindow {
            windowSnapshotError = "--window-snapshot requires --demo-window."
        } else {
            windowSnapshotError = nil
        }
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
        if demoTranslation != nil || demoLookUp != nil || demoWindow != nil { return .instantOnly }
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
        if let error = launchMode.demoTranslationError ?? launchMode.settingsSnapshotError
            ?? launchMode.windowSnapshotError {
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
    static var hotKeyDisplay: String { HotKeyBinding.translateSelection.displayString }

    private var statusItem: NSStatusItem?
    private var sourceAppBeforeMenu: NSRunningApplication?   // last non-self frontmost app, for menu-triggered capture
    private var hotKeys: [HotKeyAction: HotKey] = [:]
    /// What the card and the window share. Created on first use, so an XCTest host never builds a synthesiser.
    private var loadedServices: TranslationServices?
    private var services: TranslationServices {
        if let loadedServices { return loadedServices }
        let created = TranslationServices(
            launchMode: launchMode, speech: makeSpeechController(), vocabularyStore: vocabularyStore,
            openSettings: { [weak self] in self?.settingsController.show() }
        )
        loadedServices = created
        return created
    }
    private var speech: SpeechController<CardSpeechID> { services.speech }

    private func makeSpeechController() -> SpeechController<CardSpeechID> {
        let build = Self.speechUtteranceBuilder(muted: launchMode.mutesSpeech)
        if launchMode.speechSelfTestDirectory != nil {
            return SpeechController(makeUtterance: { [weak self] input in
                let utterance = build(input)
                self?.speechSelfTest?.recordUtterance(input, utterance: utterance)
                return utterance
            })
        }
        if launchMode.demoTranslation != nil {
            return SpeechController(
                synthesiser: SilentSpeechSynthesiser(),
                makeUtterance: build,
                calibrator: SilentSampleRenderer.isolatedCalibrator(),
                notificationCenter: NotificationCenter()
            )
        }
        return SpeechController(makeUtterance: build)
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
    /// Runs what the card shows: selections at the pointer, and the look-up field's queries below it.
    private lazy var cardFlow = TranslationFlow(surface: panel, services: services)
    private lazy var lookUp: LookUpPanelController = {
        let controller = LookUpPanelController()
        controller.input.onSubmit = { [weak self] query in
            guard let self else { return }
            self.remember(query)
            self.panel.anchorWindow = self.lookUp.window
            self.cardFlow.lookUp(query)
        }
        controller.onClose = { [weak self] in self?.panel.dismiss() }
        controller.onMove = { [weak self] in self?.panel.followAnchor() }
        controller.input.onEdit = { [weak self] in
            guard let self, self.panel.anchorWindow != nil else { return }
            self.panel.anchorWindow = nil   // the card goes, the window stays
            self.panel.dismiss()
        }
        controller.input.recents = { [weak self] in
            LookUpSuggestions.recents(typed: self?.typedQueries ?? [], history: HistoryStore.all().map(\.source))
        }
        controller.input.languages = { Self.spellingLanguages }
        return controller
    }()
    private static var spellingLanguages: [String] {
        LookUpSuggestions.spellingLanguages(first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage)
    }
    private var loadedMainWindow: MainWindowController?
    private var mainWindow: MainWindowController {
        if let loadedMainWindow { return loadedMainWindow }
        let controller = MainWindowController(
            services: services, frameAutosaveName: launchMode.isDemo ? nil : "GlossPopMain",
            openVocabulary: { [weak self] in self?.openVocabulary() }
        )
        controller.input.onSubmit = { [weak self, weak controller] query in
            self?.remember(query)
            controller?.flow.lookUp(query)
        }
        controller.input.recents = { [weak self] in
            LookUpSuggestions.sidebarRecents(
                typed: self?.typedQueries ?? [], history: HistoryStore.all().map(\.source)
            )
        }
        controller.input.languages = { Self.spellingLanguages }
        controller.isCardVisible = { [weak self] in self?.panel.isVisible ?? false }
        loadedMainWindow = controller
        return controller
    }
    private var speechSelfTest: SpeechSelfTest?
    private var localServerTerminationSignals: [any DispatchSourceSignal] = []
    private var terminatingFromSignal = false
    private var demoReportDeadline: Task<Void, Never>?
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
    let state = AppState()

    private var hotKeyOK: Bool { hotKeys[.translateSelection] != nil }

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
        let wasLaunchedAtLogin = LoginItem.launchedTheApp   // known only while the launch event is handled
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
            cardFlow.speechSelfTest = test
            configurePanelCallbacks()
            cardFlow.startObserving()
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
        cardFlow.startObserving()
        speech.loadVoices()
        if launchMode.isDemo {
            presentRequestedDemos()
            return
        }
        installLocalServerTerminationHandlers()
        let localDirectory = LocalTranslationServer.supportDirectory()
        LocalTranslationServer.cleanUpOrphanedDemos(in: localDirectory)
        services.localServer(directory: localDirectory).cleanUpPreviousServer()
        LocalModelLibrary.shared.onSettingsChange = { [weak self] in self?.localTranslationSettingsDidChange() }
        BYOKConfig.migrateURLSplitIfNeeded()   // split a legacy full base URL into host + path (one-time)
        BYOKConfig.migrateLegacyAPIKeyIfNeeded()   // legacy single API key → the saved endpoint's key (one-time)
        TargetLanguage.migrate()               // legacy single target.override → first/second language (one-time)
        DictionaryConfig.migrate()             // legacy dictionary on/off → DictionaryMode (one-time)
        LoginItem.reconcileAtLaunch()          // re-register a login item the OS dropped (upgrade reset) + migrate intent
        // No bare TCC dialog at launch — the prompt fires on FIRST USE from handleHotKey,
        // where our card explains WHY alongside the system dialog.
        registerHotKeys()   // before the menu so it can reflect registration failure
        setUpMenuBar()
        // Track the app the user is actually working in, so "Translate Selection" from our menu reads ITS
        // selection — opening the status menu steals focus, which otherwise breaks AX + the copy fallback.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        updaterController.startUpdater()   // Sparkle: begin background update checks (not under XCTest)
        if CommandLine.arguments.contains("--open-settings") {   // dev/verify aid
            settingsController.show()
        } else if !wasLaunchedAtLogin {
            openMainWindow()
        }
    }

    /// GlossPop was opened again from the Dock, Finder, Launchpad or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !launchMode.isDemo else { return true }
        // A window in use comes back by itself, with whatever the user is doing in it. The card does not count.
        guard !sender.windows.contains(where: { $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized }) else { return true }
        openMainWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard let loadedServices else { return }
        cancelTranslations()
        loadedServices.stopLocalServer()
        loadedServices.speech.stop()
    }

    private func cancelTranslations() {
        cardFlow.currentTranslation?.cancel()
        loadedMainWindow?.flow.currentTranslation?.cancel()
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
        cancelTranslations()
        services.stopLocalServer()
        Darwin.signal(number, SIG_DFL)
        Darwin.raise(number)
        Darwin._exit(128 + number)
    }

    func localTranslationSettingsDidChange() {
        guard let loadedServices else { return }
        let running = loadedServices.activeServerConfiguration
        let stages = [cardFlow.localInstantStage, loadedMainWindow?.flow.localInstantStage].compactMap { $0 }
        guard running != nil || stages.contains(where: { $0.localConfiguration != nil }) else { return }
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
        for stage in stages {
            if let inFlight = stage.localConfiguration, shouldStop(inFlight) { stage.cancelLocalTranslation() }
        }
        if let running, shouldStop(running) { loadedServices.stopLocalServer() }
    }

    private func configurePanelCallbacks() {
        panel.onDismiss = { [weak self] in
            guard let self else { return }
            self.cardFlow.cancel()
            // The card and the look-up window it hangs from close together, whichever goes first.
            guard self.panel.anchorWindow != nil else { return }
            self.panel.anchorWindow = nil
            self.lookUp.close()
        }
        panel.onAction = { [weak self] in self?.cardFlow.perform($0) }
        panel.onResultEvent = { [weak self] in self?.cardFlow.handle($0) }
        // Below the look-up field, a chosen spelling goes into the field; at the pointer the card shows it.
        cardFlow.onLookUpSuggestion = { [weak self] text in
            guard let self else { return }
            if self.panel.anchorWindow != nil { self.lookUp.input.lookUp(text) } else { self.cardFlow.lookUp(text) }
        }
    }

    private func presentRequestedDemos() {
        if CommandLine.arguments.contains("--demo-card") { presentDemoCard() }   // dev/verify aid: silent screenshots
        if CommandLine.arguments.contains("--demo-sentence") { presentDemoSentence() } // dev/verify aid: the sentence card
        if let word = launchMode.demoWord { presentDemoWord(word) }
        if let query = launchMode.demoLookUp {   // dev/verify aid: the window and its card, without the keyboard
            lookUp.input.model.text = query
            lookUp.show(takesKeyboard: false)
            lookUp.input.submit()
        }
        if let query = launchMode.demoWindow { presentDemoWindow(query) }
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

    /// Dev aid (--demo-window [text], --window-snapshot <png>): the window without the keyboard, and its picture
    /// once the result is complete.
    private func presentDemoWindow(_ query: String) {
        mainWindow.show(takesKeyboard: false)
        if !query.isEmpty { mainWindow.input.lookUp(query) }
        guard let path = launchMode.windowSnapshotPath else { return }
        let model = mainWindow.model
        Task { @MainActor [weak self] in
            let deadline = ContinuousClock().now.advanced(by: .seconds(15))
            repeat {
                try? await Task.sleep(for: .milliseconds(700))   // also lets the last change reach the screen
            } while (model.refining || model.aiState == .loading || model.hasContent == query.isEmpty)
                && ContinuousClock().now < deadline
            guard let png = self?.mainWindow.snapshotPNG() else { Self.failVerification("Couldn't draw the window.") }
            do {
                try png.write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                Self.failVerification("Couldn't write the window snapshot: \(error.localizedDescription)")
            }
            Darwin.exit(EXIT_SUCCESS)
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
        let classified = services.classify(source)
        cardFlow.translate(
            cardFlow.context(for: source, classified: classified), classified: classified,
            id: cardFlow.requestSeq, startedAt: ContinuousClock().now,
            completion: { [weak self] in self?.panel.disarmDismissForDemo() }
        )
    }

    private func presentDemoTranslation(_ source: String, reportDirectory: String?) {
        let clock = ContinuousClock()
        let start = clock.now
        if reportDirectory != nil {
            let deadline = start.advanced(by: launchMode.demoTranslationReportTimeout)
            demoReportDeadline = Task { [weak self] in
                do { try await clock.sleep(until: deadline) } catch { return }
                self?.services.stopLocalServer()
                Self.failVerification("--demo-translate-report timed out.")
            }
        }
        configurePanelCallbacks()
        let usesLocalEngine = launchMode.demoTranslationEngine == .localModel
        let first = usesLocalEngine ? TargetLanguage.defaultFirst() : TargetLanguage.firstLanguage
        let second = usesLocalEngine ? TargetLanguage.defaultSecond(for: first) : TargetLanguage.secondLanguage
        if !usesLocalEngine {
            cardFlow.observePassageSpans()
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
            services.demoServerDirectory = directory.appendingPathComponent(
                "demo-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)", isDirectory: true
            )
        }
        let id = cardFlow.requestSeq
        panel.model.beginCard(context: context)
        cardFlow.currentTranslation = Task { [weak self] in
            guard let self else { return }
            let run = await self.cardFlow.runSentenceRequest(
                id: id, context: context, recognisedSource: classified.confident ? classified.source : nil,
                plan: plan, startedAt: start, demoLanguages: (first, second)
            )
            guard !Task.isCancelled, id == self.cardFlow.requestSeq, let run else { return }
            self.panel.disarmDismissForDemo()
            if let reportDirectory {
                self.demoReportDeadline?.cancel()
                self.services.stopLocalServer()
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
        cardFlow.applyResultPayload(Self.prepareDemoSentence(in: panel.model, cardID: cardID))
        panel.present()
        panel.disarmDismissForDemo()
        cardFlow.autoReadSentenceIfEligible()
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

    /// User-configurable chords (defaults ⌃⌘T, ⌃⌘L and ⌃⌘X). NOTE: ⌃⌘D is macOS "Look Up in Dictionary" — avoided.
    private func registerHotKeys() {
        for action in HotKeyAction.allCases where hotKeys[action] == nil {
            let binding = HotKeyBinding(action: action)
            hotKeys[action] = makeHotKey(action, keyCode: binding.keyCode, modifiers: binding.modifiers)
        }
    }

    private func makeHotKey(_ action: HotKeyAction, keyCode: UInt32, modifiers: UInt32) -> HotKey? {
        HotKey(action: action, keyCode: keyCode, modifiers: modifiers) { [weak self] in
            switch action {
            case .translateSelection: self?.handleHotKey()
            case .lookUp: self?.toggleLookUp()
            case .readScreen: self?.readScreen()
            }
        }
    }

    // While the Settings recorder is open, drop the global hotkeys so a bound chord doesn't fire over
    // Settings (and so the recorder actually sees that chord).
    func suspendHotKeys() { hotKeys = [:] }
    func resumeHotKeys() { registerHotKeys() }

    /// Settings toggled 简洁浮窗 → re-render an already-open panel immediately.
    func applyPanelCompact() {
        panel.model.compact = PanelConfig.compact
        if panel.isVisible { panel.refresh() }
    }

    /// Atomically switch one action to a new chord. Saves it ONLY if registration succeeds; otherwise
    /// restores the previous chord (so a rejected chord can't leave the action with no hotkey). Called with
    /// the hotkeys suspended, so a chord of another action is refused here rather than by the system.
    func applyHotKey(_ candidate: KeyChord.Candidate, for action: HotKeyAction) -> Bool {
        defer { registerHotKeys() }
        guard !HotKeyAction.allCases.contains(where: { $0 != action && HotKeyBinding(action: $0).matches(candidate) })
        else { return false }
        hotKeys[action] = nil
        guard let new = makeHotKey(action, keyCode: candidate.keyCode, modifiers: candidate.modifiers) else {
            return false
        }
        hotKeys[action] = new
        HotKeyBinding(action: action).save(candidate)
        return true
    }

    private var lastHotKeyFire = Date.distantPast
    private var captureInProgress = false

    private func handleHotKey() {
        // Collapse double-fires (Carbon hotkey + the menu's display key-equivalent — the M2-era incident
        // that originally forced the shortcut OUT of the menu; competitors like Easydict/Bob show it).
        let now = Date()
        guard TranslationFlowPolicy.shouldCapture(
            isCaptureInProgress: captureInProgress, timeSinceLastHotKey: now.timeIntervalSince(lastHotKeyFire)
        ) else { return }
        lastHotKeyFire = now
        captureInProgress = true
        lookUp.close()   // it holds the keyboard, and this card belongs at the pointer
        let id = cardFlow.begin()
        let start = ContinuousClock().now
        let capture = services.copiedText.ignoringChanges { TextCapture.capture() }
        captureInProgress = false
        guard TranslationFlowPolicy.acceptsCapture(requestID: id, currentRequestID: cardFlow.requestSeq) else { return }
        func translate(_ text: String, note: String? = nil) {
            let prepared = SelectionText.prepared(text)
            let selection = prepared.isEmpty ? text : prepared
            let classified = services.classify(selection)
            var context = cardFlow.context(for: selection, classified: classified)
            context.sourceNote = note
            cardFlow.translate(context, classified: classified, id: id, startedAt: start)
        }
        switch capture {
        case .text(let captured, _):
            translate(captured)
        case .accessibilityDenied:
            let front = NSWorkspace.shared.frontmostApplication
            // Text the user has just copied there needs no permission.
            if let copied = services.copiedText.takeCopiedInFrontApp() {
                return translate(copied, note: front?.localizedName.map(CopiedText.note(appName:)))
            }
            AccessibilityPermission.request(for: front)   // the card says why, beside the system's dialog if there is one
            let card = AccessibilityPermission.card(
                appName: front?.localizedName, hasChosenApps: AccessibilityPermission.hasChosenApps,
                hotKey: Self.hotKeyDisplay
            )
            cardFlow.present(instant: card.title, subtitle: card.detail, action: .openAccessibility)
        case .empty:
            cardFlow.present(instant: String(localized: "No text selected."), subtitle: String(localized: "Select some text, then press \(Self.hotKeyDisplay)"))
        case .unreadable:
            // Don't tell the user to enable the copy fallback when it's already on — that's the confusing case.
            cardFlow.present(instant: String(localized: "The selection can't be read here."),
                    subtitle: CaptureConfig.syntheticCopyEnabled
                        ? String(localized: "Select some text, then press \(Self.hotKeyDisplay)")
                        : String(localized: "This app doesn't expose its selection — turn on the copy fallback in Settings"))
        }
    }

    // MARK: - Look-up window

    private var lastLookUpToggle = Date.distantPast
    /// Typed look-ups since launch, newest first. Kept in memory only; the saved history is opt-in.
    private var typedQueries: [String] = []

    private func remember(_ query: String) {
        typedQueries = Array(([query] + typedQueries.filter { $0 != query }).prefix(20))
    }

    private func toggleLookUp() {
        // The status menu shows the chord too, so one press can arrive twice (see handleHotKey).
        let now = Date()
        guard TranslationFlowPolicy.shouldCapture(
            isCaptureInProgress: captureInProgress, timeSinceLastHotKey: now.timeIntervalSince(lastLookUpToggle)
        ) else { return }
        lastLookUpToggle = now
        if !lookUp.isVisible, panel.isVisible { panel.dismiss() }   // a card at the pointer makes way
        lookUp.toggle()
    }

    private var readingScreen = false

    /// Reads the text in an area of the screen and looks it up in the look-up window, where a misread
    /// letter can be corrected.
    private func readScreen() {
        guard !readingScreen else { return }
        readingScreen = true
        lookUp.close()   // neither window should cover what is about to be captured
        panel.dismiss()
        Task { [weak self] in
            defer { self?.readingScreen = false }
            do {
                guard let image = try await ScreenTextCapture.selectArea() else { return }
                let text = try await ScreenTextRecogniser.text(
                    in: image, languages: [TargetLanguage.firstLanguage, TargetLanguage.secondLanguage]
                )
                guard let self else { return }
                guard let query = LookUpPolicy.query(text) else {
                    self.cardFlow.present(instant: String(localized: "No text found in the screenshot."),
                                 subtitle: String(localized: "Try a larger area or zoom in first"))
                    return
                }
                self.lookUp.show()
                self.lookUp.input.lookUp(query)
            } catch ScreenTextCapture.Failure.permissionMissing {
                self?.cardFlow.present(
                    instant: String(localized: "GlossPop needs Screen Recording permission to read text from the screen."),
                    subtitle: String(localized: "Allow GlossPop, then quit and reopen it"), action: .openScreenRecording
                )
            } catch {
                self?.cardFlow.present(instant: String(localized: "The screenshot couldn't be read."), subtitle: error.localizedDescription)
            }
        }
    }

    @objc func openSettings() { settingsController.show() }
    @objc func openVocabulary() { vocabularyController.show() }
    @objc func openMainWindow() { mainWindow.show() }

    func userWindowDidOpen(_ owner: AnyObject) {
        lookUp.close()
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
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "GlossPop", action: #selector(AppDelegate.openMainWindow), keyEquivalent: "0")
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
        let window = NSMenuItem(title: String(localized: "Open GlossPop"), action: #selector(openMainWindow), keyEquivalent: "")
        window.target = self
        menu.addItem(window)
        // No keyEquivalent — the chord is the GLOBAL Carbon hotkey; a menu key-equiv would double-fire.
        let chord = Self.hotKeyDisplay
        let captureTitle = hotKeyOK ? String(localized: "Translate Selection") : String(localized: "Translate Selection (\(chord) failed to register · click here)")
        let capture = NSMenuItem(title: captureTitle, action: #selector(captureFromMenu), keyEquivalent: "")
        // Right-aligned shortcut like every system menu (the debounce in handleHotKey guards the
        // historical double-fire). Single printable keys only — special keys keep the title form.
        if hotKeyOK, let keyEquivalent = KeyChord.menuKeyEquivalent(
            keyCode: HotKeyBinding.translateSelection.keyCode,
            displayKey: HotKeyBinding.translateSelection.displayKey) {
            capture.keyEquivalent = keyEquivalent
            capture.keyEquivalentModifierMask = Self.cocoaModifiers(fromCarbon: HotKeyBinding.translateSelection.modifiers)
        } else if hotKeyOK {
            capture.title = String(localized: "Translate Selection (\(chord))")
        }
        capture.target = self
        menu.addItem(capture)
        menu.addItem(makeMenuItem(String(localized: "Look Up…"), .lookUp, #selector(openLookUpFromMenu)))
        menu.addItem(makeMenuItem(String(localized: "Read Text from Screen…"), .readScreen, #selector(readScreenFromMenu)))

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

    private func makeMenuItem(_ title: String, _ action: HotKeyAction, _ selector: Selector) -> NSMenuItem {
        let binding = HotKeyBinding(action: action)
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        guard hotKeys[action] != nil else { return item }   // refused by the system: no chord to show
        if let key = KeyChord.menuKeyEquivalent(keyCode: binding.keyCode, displayKey: binding.displayKey) {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = Self.cocoaModifiers(fromCarbon: binding.modifiers)
        } else {
            item.title = "\(title) (\(binding.displayString))"
        }
        return item
    }

    /// The menu still holds the keyboard while its action runs, so the window opens once it has closed.
    @objc private func openLookUpFromMenu() {
        DispatchQueue.main.async { [weak self] in self?.toggleLookUp() }
    }

    /// Opening the capture while the menu is fading out would leave the menu in the picture.
    @objc private func readScreenFromMenu() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.readScreen() }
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
        if TextCapture.ownWindow != nil { return handleHotKey() }   // the selection is in GlossPop itself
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
        lookUp.close()
        cardFlow.show(entry)
    }

    @objc private func clearHistory() {
        HistoryStore.clear()
        typedQueries = []
        loadedMainWindow?.input.listRecentsIfKept()
        statusItem?.menu?.cancelTracking() // close the menu so stale items aren't left visible/clickable
    }
}
