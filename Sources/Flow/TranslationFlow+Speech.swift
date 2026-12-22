import Foundation
import Observation

// Reading headwords, passages and tapped words aloud.
extension TranslationFlow {
    @discardableResult
    func speakCardRequest(_ request: CardSpeechRequest) -> Bool {
        speechSelfTest?.prepare(request)
        let accepted = speech.speak(request)
        surface.model.startedPassageText = SentenceSpeech.startedPassageText(
            after: request, isSpeaking: speech.isSpeaking(request.id),
            previous: surface.model.startedPassageText
        )
        return accepted
    }

    /// Waits for heteronym spans until the deadline. The request must still match the card afterwards.
    func startPassage(
        _ request: CardSpeechRequest, generation: UInt64, requestedAt: ContinuousClock.Instant, automatic: Bool = false
    ) {
        let deadline = requestedAt.advanced(by: PassageSpans.waitDuration(automatic: automatic))
        let cardID = request.id.cardID
        let accent = SpeechConfig.readingAccent
        let model = surface.model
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
                  self.surface.model.speechActions.isCurrent(generation) else { return }
            let model = self.surface.model
            let current = PassageSpans.requestAfterWait(
                request, current: model.passageRequest, side: model.tokenisedSide,
                accent: SpeechConfig.readingAccent, key: pending, spans: spans
            )
            self.submitPassage(current, automatic: automatic)
        }
    }

    func submitPassage(_ request: CardSpeechRequest?, automatic: Bool) {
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

    func sentenceAutoReadRequest() -> CardSpeechRequest? {
        let model = surface.model
        guard surface.isVisible, let context = model.context, context.kind == .sentence,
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

    func autoReadSentenceIfEligible() {
        let model = surface.model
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
    func failSentenceAutoRead(stopsReading: Bool = true) {
        let model = surface.model
        guard let context = model.context, context.kind == .sentence else { return }
        model.sentenceAutoReadFailed = true
        guard stopsReading, lastAutoReadCardID == context.cardID,
              !model.speechActions.hadManualAction(on: context.cardID),
              speech.state.speakingID?.cardID == context.cardID else { return }
        speech.stop()
    }

    /// Keeps passage spans ready as the card or the accent changes.
    func observePassageSpans() {
        let accent = SpeechConfig.readingAccent
        withObservationTracking {
            surface.model.preparePassageSpans(accent: accent)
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
            self.surface.model.preparePassageSpans(accent: settings.accent)
        }
    }

    /// Reads a tapped word of the tokenised side. English words get their reading from the sentence
    /// (part of speech plus dictionary groups), looked up off the main actor; the result is dropped
    /// when the card or its text changed meanwhile. Tapping the word that is speaking stops it.
    func tapWord(cardID: UUID, side: PassageSide, run: Int) {
        let id = CardSpeechID.token(card: cardID, word: run)
        guard CardSpeechGate.allows(id, currentCardID: surface.model.context?.cardID),
              let tokenised = surface.model.tokenisedSide, tokenised.side == side,
              tokenised.runs.indices.contains(run), tokenised.runs[run].kind == .word else { return }
        wordLookup?.cancel()
        let generation = surface.model.speechActions.beginManual(on: cardID)
        guard speech.beginToggle(id) else { return }
        let accent = SpeechConfig.readingAccent
        guard HeadwordReadings.isEnglish(tokenised.language) else {
            surface.model.wordCaption = nil
            if let request = SentenceSpeech.tokenRequest(
                cardID: cardID, side: tokenised, run: run, accent: accent, reading: nil
            ) {
                speechSelfTest?.prepare(request)
                speech.speak(request)
            }
            surface.refresh()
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
                  self.surface.model.speechActions.isCurrent(generation) else { return }
            guard SentenceSpeech.acceptsTap(
                cardID: cardID, text: text,
                currentCardID: self.surface.model.context?.cardID, current: self.surface.model.tokenisedSide
            ) else { return }
            let reading = SentenceSpeech.reading(word: target.text, context: context, accent: accent)
            self.surface.model.wordCaption = SentenceSpeech.caption(reading)
            if let request = SentenceSpeech.tokenRequest(
                cardID: cardID, side: tokenised, run: run, accent: accent, reading: reading
            ) {
                self.speechSelfTest?.prepare(request)
                self.speech.speak(request)
            }
            self.surface.refresh()
        }
    }

    /// Looks up the headword's pronunciation groups off the main actor; the result is dropped when the
    /// card has changed meanwhile. A redirected system entry gets no groups, only its
    /// inflection's transcription when known; text that cannot be English gets neither, at once. A lone
    /// Greek letter gets the reading of its English name at once.
    func startPronunciationLookup() {
        pronunciationLookup?.cancel()
        guard let context = surface.model.context else { return }
        let cardID = context.cardID
        let term = context.source.trimmingCharacters(in: .whitespacesAndNewlines)
        if let letter = GreekLetterName.reading(of: term) {
            applyPronunciationGroups([letter.group], cardID: cardID)
            return
        }
        guard HeadwordReadings.shouldLookUpGroups(
                  sourceLanguage: context.sourceLanguage, headword: term, likelyLanguage: context.likelySourceLanguage
              ) else {
            applyPronunciationGroups([], cardID: cardID)
            return
        }
        pronunciationLookup = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let lookup = Task.detached(priority: .userInitiated) { () -> ([PronunciationGroup], [PronunciationVariant]) in
                guard !Task.isCancelled else { return ([], []) }
                let groups = SystemDictionary.headwordPronunciationGroups(for: term)
                return (groups, groups.isEmpty ? SystemDictionary.inflectedPronunciation(of: term) ?? [] : [])
            }
            let (groups, inflection) = await withTaskCancellationHandler {
                await lookup.value
            } onCancel: {
                lookup.cancel()
            }
            guard !Task.isCancelled else { return }
            self?.applyPronunciationGroups(groups, inflection: inflection, cardID: cardID)
        }
    }

    func applyPronunciationGroups(
        _ groups: [PronunciationGroup], inflection: [PronunciationVariant] = [], cardID: UUID
    ) {
        guard HeadwordReadings.acceptsLookup(
            for: cardID, currentCardID: surface.model.context?.cardID, isWordCard: surface.model.isWordCard
        ) else { return }
        surface.model.inflection = inflection
        surface.model.pronunciationGroups = groups
        surface.refresh()
        autoPlayIfEligible()
    }

    /// Re-checks auto-play whenever the controller publishes a voice list, whichever load produced it.
    func observeVoicePublications() {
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
    func autoPlayIfEligible() {
        let model = surface.model
        guard surface.isVisible, let request = model.autoPlayRequest(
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
}
