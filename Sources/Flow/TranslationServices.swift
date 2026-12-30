import Foundation

/// What the card and the window share: one voice, one vocabulary, one set of spelling checkers and one
/// local translation server.
@MainActor
final class TranslationServices {
    let launchMode: AppLaunchMode
    let speech: SpeechController<CardSpeechID>
    let vocabularyStore: VocabularyStore
    let openSettings: () -> Void
    let foundationModels = FoundationModelsEngine()
    let copiedText = CopiedText()
    /// Language pairs whose missing download a card has already mentioned.
    var notifiedDownloadPairs: Set<SentenceTranslationPolicy.LanguagePair> = []
    /// The demo's own directory for the local server's files, removed when the server stops.
    var demoServerDirectory: URL?
    private let systemSentenceTranslator: any SystemSentenceTranslating = AppleSentenceTranslator()
    private lazy var localTranslationHTTP = LoopbackTranslationHTTP()
    private var localTranslationServer: LocalTranslationServer?

    init(
        launchMode: AppLaunchMode, speech: SpeechController<CardSpeechID>, vocabularyStore: VocabularyStore,
        openSettings: @escaping () -> Void
    ) {
        self.launchMode = launchMode
        self.speech = speech
        self.vocabularyStore = vocabularyStore
        self.openSettings = openSettings
        copiedText.followOwnWindows()
        copiedText.followAppSwitches()
        SyntheticCopyCapture.onLateRestore = { [weak copiedText] in copiedText?.restoredAgain(after: $0) }
    }

    /// Created on first use, so a test host that never captures a selection never asks the spelling checkers.
    private lazy var spellingEvidence = SpellingEvidence(service: SystemSpellingService())
    /// Spellings to offer for a word the dictionary does not have; also created on first use.
    lazy var suggestionSource: any LookUpSuggestionSource = SystemSuggestionSource()
    /// The languages whose spelling checkers judge such a word: the reader's own.
    var spellingLanguages: () -> [String] = {
        LookUpSuggestions.spellingLanguages(first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage)
    }

    /// Whether a phrase the dictionary has no entry for goes on to the AI dictionary by itself.
    var asksAIOnMiss: () -> Bool = { DictionaryConfig.mode.autoAI && BYOKConfig.isReady }

    /// Classifies a selection or typed text with the reader's languages read once, makes a term the dictionary knows
    /// a phrase (`InputClassifier.promotingDictionaryTerm`), then reviews a word or phrase the recogniser gave to a
    /// third language (`EnglishLoanwordPolicy`). A term filed only under another headword ("give up" under "give")
    /// stays a sentence, which is translated, unless the AI dictionary explains it.
    func classify(_ selection: String) -> ClassifiedInput {
        let first = TargetLanguage.firstLanguage
        let second = TargetLanguage.secondLanguage
        let classified = InputClassifier.promotingDictionaryTerm(
            InputClassifier.classify(selection, first: first, second: second), text: selection,
            isTerm: { SystemDictionary.isTerm($0) && (asksAIOnMiss() || SystemDictionary.lookup($0) != nil) }
        )
        return EnglishLoanwordPolicy.review(
            classified, selection: selection, kind: launchMode.selectionKind(classifiedAs: classified.kind),
            first: first, second: second, spelling: spellingEvidence, lookUp: SystemDictionary.lookup
        )
    }

    // MARK: - On-device translation

    func instantTranslator(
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

    /// The configuration the local server runs or starts with; nil while it is stopped.
    var activeServerConfiguration: LocalTranslationSettings.Configuration? { localTranslationServer?.activeConfiguration }

    func localServer(directory: URL) -> LocalTranslationServer {
        if let localTranslationServer { return localTranslationServer }
        let server = LocalTranslationServer(
            processes: DarwinLocalServerProcesses(), files: PrivateLocalServerFiles(directory: directory),
            provisioning: DarwinLocalServerProvisioning(), http: localTranslationHTTP, clock: ContinuousLocalServerClock()
        )
        localTranslationServer = server
        return server
    }

    func stopLocalServer() {
        guard localTranslationServer?.stop() != false else { return }
        if let demoServerDirectory {
            LocalTranslationServer.removeDemoDirectory(demoServerDirectory)
            self.demoServerDirectory = nil
        }
    }
}
