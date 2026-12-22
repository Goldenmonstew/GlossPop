import AppKit
import Observation

/// Where a flow shows its results: the card at the pointer, or the window.
@MainActor
protocol ResultSurface: AnyObject {
    var model: PanelModel { get }
    var isVisible: Bool { get }
    /// First show of a request, once the model fields are set.
    func present()
    /// The content changed.
    func refresh()
    /// The content grew by streamed text; updates may be spaced out.
    func refreshWhileStreaming()
    /// The user leaves for somewhere else (Settings, the browser). Only the card closes.
    func dismiss()
}

/// Takes one text at a time from classification to a finished result on its surface. The card and the
/// window each have a flow of their own, so a request on one never cancels or overwrites the other's;
/// what they share is in `TranslationServices`.
@MainActor
final class TranslationFlow {
    let surface: any ResultSurface
    let services: TranslationServices
    /// Set while the speech self-test drives the card.
    var speechSelfTest: SpeechSelfTest?

    /// Identifies the current request; results of an older one are dropped.
    private(set) var requestSeq = 0
    var currentTranslation: Task<Void, Never>?
    /// Runs beside `currentTranslation`, which may still be fetching the AI dictionary entry.
    var comparison: Task<Void, Never>?
    /// The lookup behind the offline-miss card's "Explain with AI" button; `likely` is the card's
    /// `likelySourceLanguage`, so the rebuilt card reads an undetected source in the same voice.
    var pendingAIWord: (source: String, kind: InputKind, src: String, tgt: String, likely: String?)?
    /// Looks up a spelling chosen on the card, through the look-up field when the surface has one; without
    /// it the flow looks the spelling up itself.
    var onLookUpSuggestion: ((String) -> Void)?
    /// Where the card's "Open Settings" button leads.
    private var settingsDestination = SentenceTranslationPolicy.SettingsDestination.glossPop
    /// The sentence being translated by the local model, if any.
    weak var localInstantStage: SentenceInstantStage?

    var pronunciationLookup: Task<Void, Never>?
    var wordLookup: Task<Void, Never>?
    var lastAutoPlayedCardID: UUID?
    var lastAutoReadCardID: UUID?
    var pendingAutoReadGeneration: UInt64?
    var defaultsObservation: NotificationObservation?
    var lastPassageSettings: PassageSpans.Settings?

    var launchMode: AppLaunchMode { services.launchMode }
    var speech: SpeechController<CardSpeechID> { services.speech }
    var vocabularyStore: VocabularyStore { services.vocabularyStore }

    init(surface: any ResultSurface, services: TranslationServices) {
        self.surface = surface
        self.services = services
    }

    /// Follows the voice list and the accent, so that a card shown before the voices arrived gains its
    /// speech controls and automatic reading with them, and the vocabulary, for the bookmark.
    func startObserving() {
        observeVoicePublications()
        observePassageSpans()
        observeVocabulary()
    }

    /// The entry on show can be saved or removed on the other surface, or in the Vocabulary window.
    private func observeVocabulary() {
        withObservationTracking {
            _ = vocabularyStore.entries
        } onChange: { [weak self] in
            // Fires before the new value is stored; act on the next turn of the main actor.
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let draft = self.surface.model.vocabularyDraft {
                    self.surface.model.isVocabularySaved = self.vocabularyStore.contains(
                        term: draft.term, languagePair: draft.languagePair
                    )
                }
                self.observeVocabulary()
            }
        }
    }

    // MARK: - Requests

    /// Cancels and invalidates any prior request (covers Esc / failure / new-request races) and returns
    /// the new request's ID.
    func begin() -> Int {
        cancel()
        surface.model.stopCardSpeech()
        return requestSeq
    }

    /// Runs `context` on the card. `completion` is called only if no newer request took over meanwhile.
    func translate(
        _ context: PanelRequestContext, classified: ClassifiedInput, id: Int, startedAt start: ContinuousClock.Instant,
        completion: @escaping @MainActor () -> Void = {}
    ) {
        surface.model.beginCard(context: context)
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
            guard !Task.isCancelled, id == self.requestSeq else { return }
            completion()
        }
    }

    func cancel() {
        currentTranslation?.cancel()
        currentTranslation = nil
        comparison?.cancel()
        comparison = nil
        pendingAIWord = nil
        pendingAutoReadGeneration = nil
        wordLookup?.cancel()
        wordLookup = nil
        pronunciationLookup?.cancel()
        pronunciationLookup = nil
        requestSeq &+= 1   // invalidate any in-flight result so a late snapshot can't render
        surface.model.invalidateResultActions()
    }

    /// Looks up typed or copied text. Unlike a selection, a sentence in the reader's own language asks for
    /// ways to say it (`LookUpPolicy.route`).
    func lookUp(_ query: String) {
        let id = begin()
        let start = ContinuousClock().now
        let classified = services.classify(query)
        let selected = self.context(for: query, classified: classified)
        let route = LookUpPolicy.route(
            kind: selected.kind, text: query, isOwnLanguage: isOwnLanguage(classified.source),
            isInSystemDictionary: { SystemDictionary.lookup(query) != nil }
        )
        let context = PanelRequestContext(
            cardID: selected.cardID, source: query, kind: route.kind,
            sourceLanguage: selected.sourceLanguage, targetLanguage: selected.targetLanguage,
            likelySourceLanguage: selected.likelySourceLanguage, asksForWordings: route.asksForWordings,
            offersComparison: selected.offersComparison && route.kind != .sentence
        )
        translate(context, classified: classified, id: id, startedAt: start)
    }

    func context(for source: String, classified: ClassifiedInput) -> PanelRequestContext {
        let target = TargetLanguage.displayCode(TargetLanguage.resolve(source: classified.source))
        // Source detection is unreliable for short words, so use "auto" when uncertain.
        let kind = launchMode.selectionKind(classifiedAs: classified.kind)
        return PanelRequestContext(
            cardID: UUID(),
            source: source,
            kind: kind,
            sourceLanguage: classified.confident ? classified.sourceCode : "auto",
            targetLanguage: target,
            likelySourceLanguage: classified.unconfidentGuess,
            offersComparison: kind != .sentence && isOwnLanguage(classified.source)
        )
    }

    static var ownAndOtherLanguage: (own: String, other: String) {
        TargetLanguage.ownAndOther(first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage)
    }

    func isOwnLanguage(_ source: Locale.Language) -> Bool {
        let languages = Self.ownAndOtherLanguage
        return LookUpPolicy.isOwnLanguage(source, first: languages.own, second: languages.other)
    }

    /// Shows a saved translation without asking anything again.
    func show(_ entry: HistoryEntry) {
        cancel()
        let context = PanelRequestContext(
            cardID: UUID(),
            source: entry.source,
            kind: .sentence,
            sourceLanguage: "auto",
            targetLanguage: "auto"
        )
        surface.model.beginCard(context: context)
        surface.model.refined = entry.result
        surface.model.finishedTranslation = entry.result
        surface.model.subtitle = String(localized: "\(entry.subtitle) · history")
        applyResultPayload(
            PanelResultActionBuilder.plain(
                context: context,
                text: entry.result,
                allowsVocabulary: false
            )
        )
        surface.present()
    }

    /// Structured engine for the sentence-syntax stage. FM @Generable structured is a stub, so only BYOK
    /// provides structured output; without it the sentence path falls through to plain translation.
    func structuredRefiner() -> (any StructuredRefineEngine)? {
        BYOKConfig.snapshot().map { BYOKEngineFactory.make(snapshot: $0) }
    }

    // MARK: - Message cards

    /// Show a single-line card (messages / prompts). `keepsContext` keeps the card's selection, so a
    /// word or phrase lookup that ended in a message still offers what needs only the selection (the
    /// Cambridge Dictionary link, the speaker for the original).
    func present(
        instant: String, subtitle: String, action: CardAction = .none,
        reusesCard: Bool = false, keepsContext: Bool = false
    ) {
        surface.model.beginCard(context: keepsContext ? surface.model.context : nil)
        surface.model.instant = instant
        surface.model.subtitle = subtitle
        surface.model.action = action
        if reusesCard { surface.refresh() } else { surface.present() }
    }

    func presentNeedsModel(reusesCard: Bool = false, keepsContext: Bool = false) {
        let card = TranslationFlowPolicy.missingModelCard(for: BYOKConfig.readiness)
        presentSettingsMessage(card, reusesCard: reusesCard, keepsContext: keepsContext)
    }

    func presentSettingsMessage(
        _ card: TranslationFlowPolicy.MessageCard,
        destination: SentenceTranslationPolicy.SettingsDestination? = .glossPop,
        reusesCard: Bool,
        keepsContext: Bool = false
    ) {
        if let destination { settingsDestination = destination }
        present(instant: card.title, subtitle: card.detail, action: destination == nil ? .none : .openSettings,
                reusesCard: reusesCard, keepsContext: keepsContext)
    }

    func openCardSettings(_ destination: SentenceTranslationPolicy.SettingsDestination) {
        switch destination {
        case .glossPop:
            services.openSettings()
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

    // MARK: - Results and their buttons

    /// Reset the card to a fresh word/phrase state.
    func resetWordCard() {
        surface.model.beginCard(context: surface.model.context)
    }

    func applyResultPayload(
        _ payload: PanelResultPayload?,
        enrichSavedEntry: Bool = false
    ) {
        guard let context = surface.model.context else { return }
        guard let payload, payload.cardID == context.cardID else {
            surface.model.copyText = nil
            surface.model.vocabularyDraft = nil
            surface.model.isVocabularySaved = false
            surface.model.copyConfirmed = false
            return
        }

        surface.model.copyText = payload.copyText
        surface.model.copyConfirmed = false
        surface.model.vocabularyDraft = payload.vocabularyDraft
        guard let draft = payload.vocabularyDraft else {
            surface.model.isVocabularySaved = false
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
                surface.model.clearResultActionError(kind: .enrichment)
            } catch {
                showResultActionError(
                    String(localized: "Couldn't update the saved vocabulary entry."),
                    error: error,
                    kind: .enrichment
                )
            }
        }
        surface.model.isVocabularySaved = vocabularyStore.contains(
            term: draft.term,
            languagePair: draft.languagePair
        )
    }

    func publishWordResultActions(enrichSavedEntry: Bool = false) {
        guard let context = surface.model.context else { return }
        applyResultPayload(
            PanelResultActionBuilder.word(
                context: context,
                systemEntry: surface.model.systemEntry,
                aiEntry: surface.model.aiEntry
            ),
            enrichSavedEntry: enrichSavedEntry
        )
    }

    func publishPlainResultActions(_ text: String, allowsVocabulary: Bool) {
        guard let context = surface.model.context else { return }
        applyResultPayload(
            PanelResultActionBuilder.plain(
                context: context,
                text: text,
                allowsVocabulary: allowsVocabulary
            )
        )
    }

    func publishStreamingCopy(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        surface.model.copyText = text
        surface.model.copyConfirmed = false
    }

    /// Runs the card's button. The speech self-test leaves everything but the speakers inert.
    func perform(_ action: CardAction) {
        guard action != .none, action == surface.model.action, speechSelfTest == nil else { return }
        switch action {
        case .openAccessibility: AccessibilityPermission.openSettings()
        case .openSettings: surface.dismiss(); openCardSettings(settingsDestination)
        case .openScreenRecording: surface.dismiss(); ScreenTextCapture.openSettings()
        case .aiDictionary: runAIDictionaryButton()
        case .compareWords: compareWords()
        case .findWordings: findWordings()
        case .none: break
        }
    }

    func handle(_ event: ResultCardEvent) {
        if case .toggleSpeech(let request) = event {
            let requestedAt = ContinuousClock().now
            guard CardSpeechGate.allows(request.id, currentCardID: surface.model.context?.cardID) else { return }
            wordLookup?.cancel()
            let generation = surface.model.speechActions.beginManual(on: request.id.cardID)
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
        if case let .lookUp(cardID, text) = event {
            guard cardID == surface.model.context?.cardID else { return }
            if let onLookUpSuggestion { onLookUpSuggestion(text) } else { lookUp(text) }
            return
        }
        if case let .toggleSource(cardID) = event {
            guard cardID == surface.model.context?.cardID else { return }
            surface.model.sourceExpanded.toggle()
            surface.refresh()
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
                currentCardID: surface.model.context?.cardID,
                currentCopyText: surface.model.copyText,
                currentVocabularyDraft: surface.model.vocabularyDraft,
                vocabularyStore: vocabularyStore
            )
            switch outcome {
            case .ignored:
                return
            case .copied:
                services.copiedText.markSeen()
                let cardID = event.cardID
                var wording: String?
                if case let .copyWording(_, text) = event { wording = text }
                let feedbackGeneration = surface.model.applyResultActionOutcome(outcome, wording: wording)
                surface.refresh()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(1.2))
                    guard let self,
                          self.surface.model.context?.cardID == cardID,
                          self.surface.model.copyFeedbackGeneration == feedbackGeneration else {
                        return
                    }
                    self.surface.model.copyConfirmed = false
                    self.surface.refresh()
                }
            case let .saved(saved):
                surface.model.applyResultActionOutcome(.saved(saved))
                surface.refresh()
            }
        } catch {
            let message: String
            let kind: ResultActionErrorKind
            switch event {
            case .copy, .copyWording:
                message = String(localized: "Couldn't copy the result.")
                kind = .copy
            case .setSaved:
                message = String(localized: "Couldn't update the vocabulary library.")
                kind = .vocabulary
            case .toggleSpeech, .tapWord, .openDictionary, .toggleSource, .lookUp:
                return
            }
            showResultActionError(message, error: error, kind: kind)
        }
    }

    /// Opens the card's Cambridge Dictionary page in the browser and closes the card, as the card's Open
    /// Settings button does. A failure keeps the card and says so in its footer.
    func openDictionary(cardID: UUID) {
        let readerLanguage = CambridgeDictionaryLink.readerLanguage(
            first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage
        )
        do {
            guard try PanelResultActionPerformer.openDictionary(
                cardID, currentCardID: surface.model.context?.cardID,
                link: surface.model.dictionaryTerm.flatMap {
                    CambridgeDictionaryLink.url(term: $0, readerLanguage: readerLanguage)
                },
                open: { NSWorkspace.shared.open($0) }
            ) else { return }
            surface.dismiss()
        } catch {
            showResultActionError(
                String(localized: "Couldn't open Cambridge Dictionary."), error: error, kind: .dictionaryLink
            )
        }
    }

    func showResultActionError(
        _ message: String,
        error: Error,
        kind: ResultActionErrorKind
    ) {
        surface.model.setResultActionError(
            "\(message) · \(error.localizedDescription)",
            kind: kind
        )
        surface.refresh()
    }
}
