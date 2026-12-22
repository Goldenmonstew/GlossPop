import Foundation

struct InstantSentenceProgress: Sendable {
    private static let responseLimit: Duration = .seconds(10)
    let engine: InstantSentenceEngine
    private(set) var deadline: ContinuousClock.Instant
    private(set) var serverReadyAt: ContinuousClock.Instant?
    private(set) var firstTextAt: ContinuousClock.Instant?
    private(set) var finalTextAt: ContinuousClock.Instant?

    init(engine: InstantSentenceEngine, deadline: ContinuousClock.Instant) {
        self.engine = engine
        self.deadline = deadline
    }

    var timeoutReason: InstantSentenceTranslationUnavailable {
        if engine == .macOS { return .translationFailed }
        return serverReadyAt == nil ? .localServerNotReady : .localRequestFailed
    }

    mutating func serverReady(at now: ContinuousClock.Instant) {
        serverReadyAt = now
        deadline = now.advanced(by: Self.responseLimit)
    }

    mutating func receivedText(at now: ContinuousClock.Instant) {
        if firstTextAt == nil { firstTextAt = now }
        deadline = now.advanced(by: Self.responseLimit)
    }

    mutating func finishedText(at now: ContinuousClock.Instant) {
        if firstTextAt == nil { firstTextAt = now }
        finalTextAt = now
    }
}

/// Decisions of the capture → translate flow, kept free of UI state so they can be tested directly.
enum TranslationFlowPolicy {
    /// Whether `text` is written in the script of `language` (a code such as "zh-Hans" or "en"), as a
    /// translation into it must be. A model asked for Chinese that answers in English ("hel" → "help")
    /// has not translated. Languages without a known script pass.
    static func isWritten(_ text: String, in language: String) -> Bool {
        guard let code = Locale.Language(identifier: language).languageCode?.identifier.lowercased() else { return true }
        let ranges: [ClosedRange<UInt32>]
        switch code {
        case "zh", "yue": ranges = han
        case "ja": ranges = han + [0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F]
        case "ko": ranges = [0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF]
        case "ru", "uk", "be", "bg", "sr", "mk", "kk": ranges = [0x0400...0x052F]
        case "el": ranges = [0x0370...0x03FF, 0x1F00...0x1FFF]
        case "ar", "fa", "ur": ranges = [0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFDFF, 0xFE70...0xFEFF]
        case "he": ranges = [0x0590...0x05FF]
        case "th": ranges = [0x0E00...0x0E7F]
        case "hi", "mr", "ne": ranges = [0x0900...0x097F]
        case "en", "de", "fr", "es", "it", "pt", "nl", "sv", "da", "nb", "no", "fi", "pl", "cs", "sk", "tr", "vi",
             "id", "ms", "ro", "hu", "ca", "hr", "sl", "et", "lv", "lt":
            return text.contains { $0.isLetter && InputClassifier.isLatinScript(String($0)) }
        default: return true
        }
        return text.unicodeScalars.contains { scalar in ranges.contains { $0.contains(scalar.value) } }
    }

    private static let han: [ClosedRange<UInt32>] = [
        0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FFFF,
    ]

    static func shouldCapture(isCaptureInProgress: Bool, timeSinceLastHotKey: TimeInterval) -> Bool {
        !isCaptureInProgress && timeSinceLastHotKey > 0.25
    }

    static func acceptsCapture(requestID: Int, currentRequestID: Int) -> Bool {
        requestID == currentRequestID
    }

    /// A message card shown instead of a result; it also offers "Open Settings".
    struct MessageCard: Equatable {
        let title: String
        let detail: String
    }

    /// The AI-section note and footer of a word card that already shows a system-dictionary entry or
    /// quick translation.
    struct WordCardNote: Equatable {
        let note: String
        let subtitle: String
    }

    /// Message when no model can serve a request, naming the step that is actually missing.
    static func missingModelCard(for readiness: BYOKConfig.Readiness) -> MessageCard {
        switch readiness {
        case .awaitingConfirmation(let host):
            return MessageCard(
                title: String(localized: "The model for \(host) isn't confirmed yet."),
                detail: String(localized: "Open Settings and run “Check compatibility” once")
            )
        case .ready, .notConfigured:
            // A ready configuration only reaches this when it races a settings change; the generic
            // setup guidance is the safe fallback.
            return MessageCard(
                title: String(localized: "No translation model configured."),
                detail: String(localized: "Pick a provider and model in Settings (cloud / relay / local Ollama)")
            )
        }
    }

    /// Overall wall-clock limit for an AI dictionary lookup (covering any internal retry).
    static let aiDictionaryTimeoutSeconds = 90
    static let aiDictionaryTimeout: Duration = .seconds(aiDictionaryTimeoutSeconds)
    /// Delay before a loading AI dictionary card shows the "still waiting" hint.
    static let aiDictionarySlowHintDelay: Duration = .seconds(10)

    struct AIDictionaryTimeoutError: LocalizedError, Equatable, Sendable {
        let seconds: Int

        var errorDescription: String? {
            String(localized: "No answer within \(seconds) seconds")
        }
    }

    /// Whether a word/phrase system-dictionary miss starts the on-device instant engine alongside
    /// the AI dictionary: only for automatic-AI modes when an instant engine is in use and a
    /// structured AI dictionary engine is configured (without one, the lookup goes straight to
    /// Apple Foundation Models or the needs-model card). Never for a word of no clear language that the
    /// spelling checkers call misspelt ("hel"): its translation could only guess at a spelling ("help").
    static func offersQuickTranslation(
        dictionaryMode: DictionaryMode,
        sentenceMode: SentenceTranslationMode,
        hasAIDictionaryEngine: Bool,
        isLikelyMisspelling: Bool = false
    ) -> Bool {
        dictionaryMode.autoAI && sentenceMode != .modelOnly && hasAIDictionaryEngine && !isLikelyMisspelling
    }

    /// Whether a failed structured AI-dictionary call with no system entry or quick translation
    /// should fall back to a plain streamed translation on the same engine. Only content-level
    /// failures, HTTP 400 (request-shape rejection) and HTTP 408 (where the plain stream may succeed
    /// after the structured request timed out at the server) fall back; auth, quota, server,
    /// transport and deadline failures report at once instead of hitting the same failing relay again.
    static func shouldFallBackToPlainTranslation(after error: Error) -> Bool {
        guard let refine = error as? RefineError else { return false }
        switch refine {
        case .malformedStructuredResponse, .emptyStructuredResult:
            return true
        case .http(let statusCode, _, _):
            return statusCode == 400 || statusCode == 408
        case .invalidEndpoint, .redirectRefused, .message:
            return false
        }
    }

    private enum TimedRaceOutcome<T: Sendable>: Sendable {
        case value(T)
        case timedOut
    }

    /// Races `operation` against a wall-clock `limit` on `ContinuousClock`, cancelling whichever
    /// task loses. Throws `timeoutError` if the limit expires first, or `CancellationError` when
    /// the caller is cancelled.
    static func withTimeLimit<T: Sendable>(
        _ limit: Duration,
        timeoutError: any Error,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: TimedRaceOutcome<T>.self) { group in
            group.addTask {
                .value(try await operation())
            }
            group.addTask {
                try await ContinuousClock().sleep(for: limit)
                return .timedOut
            }
            defer { group.cancelAll() }
            guard let outcome = try await group.next() else {
                throw CancellationError()
            }
            switch outcome {
            case .value(let value):
                return value
            case .timedOut:
                throw timeoutError
            }
        }
    }

    /// Whether a streamed translation that failed before producing any text is worth one more attempt.
    /// Only failures that can clear on their own are retried: an empty or broken response, transport
    /// errors, request timeouts (408) and server errors (5xx). Client errors (wrong key, unknown model…)
    /// and an invalid endpoint fail the same way again. 429 is not retried: an immediate second request
    /// lands in the same rate-limit window, and an exhausted quota is also reported as 429.
    /// Cancellation is handled by the caller before this is consulted.
    static func shouldRetry(after error: Error) -> Bool {
        if let refine = error as? RefineError {
            switch refine {
            case .invalidEndpoint, .redirectRefused:
                return false
            case .http(let statusCode, _, _):
                return statusCode == 408 || statusCode >= 500
            case .message, .malformedStructuredResponse, .emptyStructuredResult:
                return true
            }
        }
        if TransportErrorDescription.isAppTransportSecurityRefusal(error) { return false }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .badURL, .unsupportedURL:
                return false
            default:
                return true
            }
        }
        return true
    }

    /// Footer note when the selection exceeds the prompt's input limit. The prompts truncate silently.
    static func truncationNote(for source: String, locale: Locale = .current) -> String? {
        guard RefinePrompt.exceedsSourceLimit(source) else { return nil }
        let limit = RefinePrompt.maxSourceChars.formatted(.number.locale(locale))
        return String(localized: "Input was limited to the first \(limit) characters of the selection")
    }

    /// Word-card note when the AI dictionary has no model, prefixed with the shown system-dictionary
    /// or quick-translation label.
    static func missingModelWordNote(
        for readiness: BYOKConfig.Readiness,
        prefix: String
    ) -> WordCardNote {
        switch readiness {
        case .awaitingConfirmation(let host):
            return WordCardNote(
                note: String(localized: "AI model for \(host) not confirmed — run “Check compatibility” in Settings"),
                subtitle: String(localized: "\(prefix) · AI model for \(host) not confirmed (run “Check compatibility” in Settings)")
            )
        case .ready, .notConfigured:
            return WordCardNote(
                note: String(localized: "AI not configured — pick a model in Settings"),
                subtitle: String(localized: "\(prefix) · AI not configured (pick a model in Settings)")
            )
        }
    }
}

enum SentenceTranslationMode: String, CaseIterable, Sendable {
    case instantFirst
    case modelOnly
    case offlineOnly

    var usesModelTranslation: Bool { self != .offlineOnly }
    var allowsSentenceAnalysis: Bool { usesModelTranslation }
    var showsInstantEngineSettings: Bool { self != .modelOnly }
}

enum TranslationModelUsage: Equatable, Sendable {
    case sentencesAndDictionary
    case sentencesAndExplainButton
    case dictionaryOnly
    case explainButtonOnly

    static func of(
        sentenceMode: SentenceTranslationMode,
        dictionaryMode: DictionaryMode
    ) -> Self {
        switch (sentenceMode.usesModelTranslation, dictionaryMode.autoAI) {
        case (true, true): return .sentencesAndDictionary
        case (true, false): return .sentencesAndExplainButton
        case (false, true): return .dictionaryOnly
        case (false, false): return .explainButtonOnly
        }
    }

    var caption: String {
        switch self {
        case .sentencesAndDictionary:
            return String(localized: "Used to translate sentences and for the AI dictionary.")
        case .sentencesAndExplainButton:
            return String(localized: "Used to translate sentences, and for words when you click “Explain with AI”.")
        case .dictionaryOnly:
            return String(localized: "Sentences are translated offline. This model is used for the AI dictionary.")
        case .explainButtonOnly:
            return String(localized: "Only used when you click “Explain with AI” on a word the system dictionary doesn't have.")
        }
    }
}

enum SentenceTranslationConfig {
    static let modeKey = "translation.sentenceMode"

    static func mode(defaults: UserDefaults) -> SentenceTranslationMode {
        defaults.string(forKey: modeKey).flatMap(SentenceTranslationMode.init(rawValue:)) ?? .instantFirst
    }

    static func setMode(_ mode: SentenceTranslationMode, defaults: UserDefaults) {
        defaults.set(mode.rawValue, forKey: modeKey)
    }

    static var mode: SentenceTranslationMode {
        get { mode(defaults: .standard) }
        set { setMode(newValue, defaults: .standard) }
    }
}

enum SentenceTranslationPolicy {
    enum Plan: Equatable, Sendable {
        case modelOnly
        case concurrent
        case instantOnly
    }

    static func plan(mode: SentenceTranslationMode) -> Plan {
        switch mode {
        case .instantFirst: return .concurrent
        case .modelOnly: return .modelOnly
        case .offlineOnly: return .instantOnly
        }
    }

    static func offlineDictionaryCaption(for mode: SentenceTranslationMode) -> String {
        if mode == .offlineOnly {
            return String(localized: "macOS system dictionary only (offline, instant). A miss shows an “Explain with AI” button — nothing is ever sent automatically.")
        }
        return String(localized: "macOS system dictionary only (offline, instant). A miss shows an “Explain with AI” button — nothing is ever sent automatically. Sentences still use your translation model.")
    }

    static func acceptsInstantUpdate(
        requestID: Int, currentRequestID: Int, cardID: UUID, currentCardID: UUID?, isCancelled: Bool
    ) -> Bool {
        !isCancelled && requestID == currentRequestID && cardID == currentCardID
    }

    static func matchingResult(
        _ result: InstantSentenceTranslationResult, matchingModelTarget modelTarget: String?
    ) -> InstantSentenceTranslationResult {
        guard let modelTarget, case .translated(let translation) = result, translation.targetCode != modelTarget else {
            return result
        }
        return .unavailable(.translationFailed, sourceCode: translation.sourceCode, targetCode: modelTarget)
    }

    enum Presentation: Equatable {
        case unchanged
        case waitingForInstant
        case streaming(InstantSentenceTranslation, modelPending: Bool)
        case waitingForModel
        case preview(InstantSentenceTranslation)
        case finished(InstantSentenceTranslation, modelFailure: String?)
        case interrupted(InstantSentenceTranslation)
        case missingModel
        case instantUnavailable(InstantSentenceTranslationUnavailable)
        case modelFailure(String)
    }

    enum ModelSnapshotDisposition: Equatable {
        case ignore
        /// The model's text is still shorter than the instant translation on the card, which stays.
        case hold
        case firstText
        case subsequentText
    }

    struct State {
        private enum Model {
            case disabled
            case waiting
            case hasText
            case unavailable
            case failed(String)
        }

        private var model: Model
        private var instant: InstantSentenceTranslationResult?
        private var snapshot: InstantSentenceTranslation?

        init(expectsModel: Bool) {
            model = expectsModel ? .waiting : .disabled
        }

        var hasModelText: Bool {
            if case .hasText = model { return true }
            return false
        }

        mutating func receiveInstantResult(_ result: InstantSentenceTranslationResult) {
            instant = result
        }

        @discardableResult
        mutating func receiveInstantSnapshot(_ translation: InstantSentenceTranslation) -> Bool {
            guard !hasModelText, instant == nil, translation != snapshot,
                  !translation.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            snapshot = translation
            return true
        }

        /// The model's cumulative text replaces an instant translation on the card only once it is at
        /// least as long, or once it is final, so the card never drops a finished translation for the
        /// model's first few words.
        mutating func receiveModelSnapshot(_ text: String, isFinal: Bool = false) -> ModelSnapshotDisposition {
            if hasModelText { return .subsequentText }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard case .waiting = model, !trimmed.isEmpty else { return .ignore }
            if !isFinal, trimmed.count < shownInstantText.count { return .hold }
            model = .hasText
            return .firstText
        }

        /// The instant translation the card shows while the model is pending, or "" when it shows none.
        private var shownInstantText: String {
            switch presentation {
            case .streaming(let translation, _), .preview(let translation):
                return translation.text.trimmingCharacters(in: .whitespacesAndNewlines)
            default:
                return ""
            }
        }

        mutating func modelUnavailable() {
            guard case .waiting = model else { return }
            model = .unavailable
        }

        @discardableResult
        mutating func modelFailed(_ message: String) -> Bool {
            guard case .waiting = model else { return false }
            model = .failed(message)
            return true
        }

        var presentation: Presentation {
            switch (model, instant) {
            case (.hasText, _):
                return .unchanged
            case (.waiting, .some(.translated(let translation))):
                return .preview(translation)
            case (.waiting, .some(.unavailable)):
                return snapshot == nil ? .unchanged : .waitingForModel
            case (.waiting, nil):
                return snapshot.map { .streaming($0, modelPending: true) } ?? .unchanged
            case (_, nil):
                return snapshot.map { .streaming($0, modelPending: false) } ?? .waitingForInstant
            case (.failed(let message), .some(.translated(let translation))):
                return .finished(translation, modelFailure: message)
            case (_, .some(.translated(let translation))):
                return .finished(translation, modelFailure: nil)
            case (.disabled, .some(.unavailable(let reason, _, _))),
                 (.unavailable, .some(.unavailable(let reason, _, _))):
                if reason == .localRequestFailed, let snapshot {
                    return .interrupted(InstantSentenceTranslation(
                        text: snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        sourceCode: snapshot.sourceCode, targetCode: snapshot.targetCode
                    ))
                }
                if case .unavailable = model, reason == .systemUnavailable { return .missingModel }
                return .instantUnavailable(reason)
            case (.failed(let message), .some(.unavailable)):
                return .modelFailure(message)
            }
        }
    }

    static var waitingSubtitle: String { String(localized: "Translating…") }

    enum InstantSubtitleStatus {
        case finished
        case streaming
        case interrupted
        case modelPending
        case modelFailed(String)
    }

    struct Subtitle {
        let text: String
        let isEssential: Bool
    }

    struct LanguagePair: Hashable, Sendable {
        let sourceCode: String
        let targetCode: String
    }

    static func downloadNote(
        plan: Plan,
        systemResult: InstantSentenceTranslationResult?,
        notifiedPairs: Set<LanguagePair>,
        isDemo: Bool,
        appendingTo subtitle: String
    ) -> (pair: LanguagePair, subtitle: Subtitle)? {
        guard plan == .concurrent, !isDemo,
              case .some(.unavailable(.languageNotDownloaded, let sourceCode?, let targetCode)) = systemResult else {
            return nil
        }

        let pair = LanguagePair(sourceCode: sourceCode, targetCode: targetCode)
        guard !notifiedPairs.contains(pair) else { return nil }

        let note = String(localized: "Download languages in System Settings for instant translation.")
        return (pair, Subtitle(text: subtitle + " · " + note, isEssential: true))
    }

    enum SettingsDestination: Equatable {
        case glossPop
        case languageAndRegion
    }

    static func settingsDestination(
        for reason: InstantSentenceTranslationUnavailable, isDemo: Bool = false
    ) -> SettingsDestination? {
        if reason == .languageNotDownloaded { return .languageAndRegion }
        return isDemo ? nil : .glossPop
    }

    /// Source label for on-device instant translations, shared by sentence footers and quick word cards.
    static func instantEngineLabel(for engine: InstantSentenceEngine) -> String {
        let label = engine == .macOS ? String(localized: "System translation") : engine.label
        return label + String(localized: " · on-device")
    }

    static func instantSubtitle(
        for translation: InstantSentenceTranslation,
        status: InstantSubtitleStatus = .finished,
        engine: InstantSentenceEngine = .macOS
    ) -> Subtitle {
        var base = "\(translation.sourceCode) → \(translation.targetCode) · \(instantEngineLabel(for: engine))"
        if translation.wasCutShort {
            base += " · " + String(localized: "Translation cut short at the length limit")
        }
        switch status {
        case .finished:
            return Subtitle(text: base, isEssential: translation.wasCutShort)
        case .streaming:
            return Subtitle(text: base + " · " + waitingSubtitle, isEssential: false)
        case .interrupted:
            return Subtitle(text: base + " · " + String(localized: "Translation interrupted"), isEssential: true)
        case .modelPending:
            let pending = String(localized: "Model still translating…")
            return Subtitle(text: base + " · " + pending, isEssential: true)
        case .modelFailed(let failure):
            return Subtitle(text: base + " · " + failure, isEssential: true)
        }
    }

    static func unavailableCard(
        for reason: InstantSentenceTranslationUnavailable
    ) -> TranslationFlowPolicy.MessageCard {
        let title: String
        let detail: String
        switch reason {
        case .languageNotDownloaded:
            title = String(localized: "A translation language isn't downloaded.")
            detail = String(localized: "Download languages in System Settings › General › Language & Region › Translation Languages.")
        case .unsupportedPair:
            title = String(localized: "This language pair isn't supported.")
            detail = ""
        case .sourceLanguageUndetected:
            title = String(localized: "Couldn't detect the source language.")
            detail = ""
        case .systemUnavailable:
            title = String(localized: "System translation requires macOS 26 or later.")
            detail = ""
        case .translationFailed:
            title = String(localized: "System translation failed.")
            detail = ""
        case .localModelNotChosen:
            title = String(localized: "No local model file chosen.")
            detail = ""
        case .localModelMissing:
            title = String(localized: "The local model file is missing or unreadable.")
            detail = ""
        case .localServerNotFound:
            title = String(localized: "llama-server wasn't found.")
            detail = ""
        case .localServerInvalid:
            title = String(localized: "The chosen llama-server is missing or not executable.")
            detail = ""
        case .localServerStartFailed:
            title = String(localized: "llama-server couldn't start.")
            detail = ""
        case .localServerNotReady:
            title = String(localized: "llama-server didn't become ready in time.")
            detail = ""
        case .localRequestFailed:
            title = String(localized: "Local model translation failed.")
            detail = ""
        }
        return TranslationFlowPolicy.MessageCard(title: title, detail: detail)
    }
}
