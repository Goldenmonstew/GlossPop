import Foundation

// Words and phrases: the macOS system dictionary and the AI bilingual dictionary, mode-driven.
extension TranslationFlow {
    /// A field counts as content only if it isn't an echoed template placeholder ("(in zh-Hans)") and
    /// isn't just the source word echoed back.
    func meaningful(_ v: String, source: String) -> Bool {
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        if t.hasPrefix("(in "), t.hasSuffix(")") { return false }
        return t.caseInsensitiveCompare(source.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame
    }

    func entryHasContent(_ e: DictionaryEntry, source: String) -> Bool {
        e.senses.contains { meaningful($0.translation, source: source) || meaningful($0.definition, source: source) }
            || e.idioms.contains { meaningful($0.meaning, source: source) } // idiom-only entries count
    }

    /// Blank out echoed template placeholders so the card never renders "(in zh-Hans)" in any field —
    /// the content gate alone doesn't stop a mixed entry (valid translation + placeholder definition).
    func sanitized(_ e: DictionaryEntry) -> DictionaryEntry {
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
    func aiSummary(_ e: DictionaryEntry, source: String) -> String? {
        for s in e.senses { for v in [s.translation, s.definition] where meaningful(v, source: source) { return v } }
        for i in e.idioms { for v in [i.meaning, i.phrase] where meaningful(v, source: source) { return v } }
        return nil
    }

    enum AIDictionaryOutcome {
        case cancelled
        case succeeded
        case missingModel
        case noResult(any StructuredRefineEngine)
        case failed(any StructuredRefineEngine, any Error)
    }

    /// Word/phrase routing per DictionaryMode: offline-only NEVER auto-sends to the cloud.
    func runWordPhrase(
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
        let systemHit = mode.usesSystem ? SystemDictionary.fullEntry(for: source, ignoringAccents: src == "en" || src == "auto") : nil

        if let sys = systemHit {
            resetWordCard()
            surface.model.systemEntry = sys
            let runsAI = mode.runsAIDictionary(
                onSystemHitRedirected: surface.model.systemEntryIsRedirect,
                hasAIDictionaryEngine: BYOKConfig.isReady
            )
            // Restore the v0.1.13 English-only nudge: a pure-English entry usually means no 中文 dictionary
            // is enabled — point at Dictionary.app instead of a generic claim.
            let sysSubtitle = sys.hasCJK ? String(localized: "System dictionary · offline · entries follow your Dictionary.app setup")
                                         : String(localized: "System dictionary · offline · add dictionaries in Dictionary.app for your language")
            // Honest footer: when an AI request is about to go out, don't show a pure-offline label.
            surface.model.subtitle = runsAI ? String(localized: "System dictionary · offline · querying the AI dictionary…") : sysSubtitle
            surface.model.aiState = runsAI ? .loading : .none
            publishWordResultActions(enrichSavedEntry: true)
            offerComparison()
            surface.present()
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
        surface.model.spellingSuggestions = spellingSuggestions(for: source, kind: kind, sourceLanguage: src)
        if mode.autoAI {
            // The AI dictionary needs a ready model of the user's own (`structuredRefiner`).
            let hasAIDictionaryEngine = BYOKConfig.isReady
            resetWordCard()
            surface.model.aiState = .loading
            surface.model.subtitle = String(localized: "Querying the AI dictionary…")
            surface.present()
            // Without one this card turns into a plain translation or a message at once, so it offers no
            // headword speakers that automatic reading would start and the next card would cut off.
            if hasAIDictionaryEngine { startPronunciationLookup() }

            if TranslationFlowPolicy.offersQuickTranslation(
                dictionaryMode: mode,
                sentenceMode: SentenceTranslationConfig.mode,
                hasAIDictionaryEngine: hasAIDictionaryEngine,
                isLikelyMisspelling: src == "auto" && !surface.model.spellingSuggestions.isEmpty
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
                    translator: services.instantTranslator(engine: engine, demoLanguages: nil),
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
                    if surface.model.quickTranslation == nil {
                        stage.stop()
                        _ = await quickOutcome
                        return
                    }
                    let quickText = await quickOutcome
                    guard !Task.isCancelled, id == requestSeq else { return }
                    if quickText == nil, surface.model.quickTranslation == nil {
                        surface.model.subtitle = String(localized: "AI dictionary\(surface.model.aiProvenance)")
                        surface.refresh()
                    }
                case .missingModel, .noResult, .failed:
                    let quickText = await quickOutcome
                    guard !Task.isCancelled, id == requestSeq else { return }
                    if let quickText {
                        if surface.model.aiState == .loading {
                            presentWordCardAIFailure(aiOutcome, prefix: quickLabel, refresh: false)
                        }
                        if surface.model.aiState != .done {
                            publishPlainResultActions(quickText, allowsVocabulary: true)
                            surface.refresh()
                        }
                        if !launchMode.isDemo {
                            HistoryStore.record(source: source, result: quickText, subtitle: surface.model.subtitle)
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

    /// Likely spellings of a single word the dictionary does not have, when the spelling checkers of the
    /// reader's languages agree it is misspelt. None for a word that is certainly right in another language
    /// ("danke").
    func spellingSuggestions(for source: String, kind: InputKind, sourceLanguage: String) -> [String] {
        guard kind == .word else { return [] }
        let word = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let languages = services.spellingLanguages()
        let recognised = Locale.Language(identifier: sourceLanguage).languageCode?.identifier
        if sourceLanguage != "auto", let recognised, !languages.contains(recognised),
           LookUpSuggestions.isCertainly(word, in: recognised, source: services.suggestionSource) {
            return []
        }
        return LookUpSuggestions.corrections(of: word, languages: languages, source: services.suggestionSource, limit: 5)
    }

    func updateQuickWordTranslationSnapshot(_ stage: SentenceInstantStage, label: String) {
        guard acceptsInstantUpdate(stage) else { return }
        guard case .streaming(let translation, _) = stage.state.presentation else { return }
        guard isQuickTranslation(translation.text, of: stage.context) else { return }
        if surface.model.aiState == .done, surface.model.quickTranslation == nil { return }
        surface.model.quickTranslation = QuickTranslation(text: translation.text, label: label, isFinished: false)
        if surface.model.aiState != .done {
            publishStreamingCopy(translation.text)
        }
        surface.refreshWhileStreaming()
    }

    func runQuickWordTranslation(_ stage: SentenceInstantStage, label: String) async -> String? {
        guard let result = await stage.result(), acceptsInstantUpdate(stage) else { return nil }
        switch result {
        case .translated(let translation):
            let text = translation.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard isQuickTranslation(text, of: stage.context) else {
                clearUnavailableQuickTranslation()
                return nil
            }
            if surface.model.aiState == .done, surface.model.quickTranslation == nil { return nil }
            surface.model.quickTranslation = QuickTranslation(text: text, label: label, isFinished: true)
            if surface.model.aiState != .done {
                // Only allow saving to Vocabulary once the AI section has failed; while AI is still
                // loading, saving would occupy the vocabulary entry's aiEntry slot and block enrichment.
                publishPlainResultActions(text, allowsVocabulary: surface.model.aiState == .failed)
            }
            surface.refresh()
            autoPlayIfEligible()
            return text
        case .unavailable:
            clearUnavailableQuickTranslation()
            return nil
        }
    }

    /// Something other than the word itself, in the language it was to be translated into.
    func isQuickTranslation(_ text: String, of context: PanelRequestContext) -> Bool {
        meaningful(text, source: context.source) && TranslationFlowPolicy.isWritten(text, in: context.targetLanguage)
    }

    func clearUnavailableQuickTranslation() {
        guard surface.model.quickTranslation != nil else { return }
        surface.model.quickTranslation = nil
        if surface.model.aiState != .done {
            applyResultPayload(nil)
        }
        surface.refresh()
    }

    /// Shows the AI-section failure or no-result note and essential footer on a word card that
    /// already displays a system entry or quick translation.
    func presentWordCardAIFailure(
        _ outcome: AIDictionaryOutcome, prefix: String, refresh: Bool = true
    ) {
        switch outcome {
        case .cancelled, .succeeded:
            return
        case .missingModel:
            let missing = TranslationFlowPolicy.missingModelWordNote(
                for: BYOKConfig.readiness, prefix: prefix
            )
            surface.model.aiState = .failed
            surface.model.aiNote = missing.note
            surface.model.essentialSubtitle = true
            surface.model.subtitle = missing.subtitle
        case .noResult(let engine):
            surface.model.aiState = .failed   // AI miss (empty/echo); system or quick entry stays
            surface.model.aiNote = String(localized: "AI dictionary: no result")
            surface.model.essentialSubtitle = true
            surface.model.subtitle = String(localized: "\(prefix) · AI dictionary: no result\(engine.provenance)")
        case .failed(let engine, let error):
            surface.model.aiState = .failed
            surface.model.aiNote = String(localized: "AI dictionary failed")
            surface.model.essentialSubtitle = true
            surface.model.subtitle = String(
                localized: "\(prefix) · AI dictionary failed\(engine.provenance) · \(TransportErrorDescription.message(for: error))"
            )
        }
        if refresh { surface.refresh() }
    }

    /// AI bilingual dictionary (definition in 第二语言, meaning in 第一语言). `hasSystem`: a system entry is
    /// already shown above (progressive append); otherwise a quick translation may already be on screen.
    /// When neither is shown on failure, leaves the AI section loading and returns the outcome so the
    /// caller can either attach the note once a quick translation lands or call
    /// `settleAIDictionaryWithoutQuick`.
    func runAIDictionary(
        id: Int, kind: InputKind, source: String, src: String, tgt: String, hasSystem: Bool
    ) async -> AIDictionaryOutcome {
        guard !Task.isCancelled, id == requestSeq else { return .cancelled }
        let sysPrefix = String(localized: "System dictionary · offline")
        func wordCardPrefix() -> String? {
            hasSystem ? sysPrefix : surface.model.quickTranslation?.label
        }
        guard let engine = structuredRefiner() else {
            let outcome = AIDictionaryOutcome.missingModel
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        }
        if surface.model.aiState != .loading { surface.model.aiState = .loading; surface.refresh() }
        let cardID = surface.model.context?.cardID
        let slowHintTask = Task { @MainActor [weak self] in
            do {
                try await ContinuousClock().sleep(for: TranslationFlowPolicy.aiDictionarySlowHintDelay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let cardID,
                  SentenceTranslationPolicy.acceptsInstantUpdate(
                      requestID: id, currentRequestID: self.requestSeq,
                      cardID: cardID, currentCardID: self.surface.model.context?.cardID,
                      isCancelled: Task.isCancelled
                  ),
                  self.surface.model.aiState == .loading else {
                return
            }
            self.surface.model.aiWaitingLong = true
            self.surface.refresh()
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
            surface.model.aiWaitingLong = false
            if case .dictionary(let entry) = result, entryHasContent(entry, source: source) {
                surface.model.aiEntry = sanitized(entry)
                surface.model.aiProvenance = engine.provenance
                surface.model.aiState = .done
                autoPlayIfEligible()
                // Honest provenance in the footer + history (don't label a cloud AI result as offline).
                let prefix = wordCardPrefix()
                surface.model.subtitle = prefix.map { String(localized: "\($0) + AI dictionary\(engine.provenance)") }
                    ?? String(localized: "AI dictionary\(engine.provenance)")
                surface.model.essentialSubtitle = false
                publishWordResultActions(enrichSavedEntry: true)
                offerComparison()
                surface.refresh()
                if !hasSystem {   // the system hit already recorded this lookup — don't double-record
                    let summary = aiSummary(entry, source: source) ?? source
                    if summary != source { HistoryStore.record(source: source, result: summary, subtitle: surface.model.subtitle) }
                }
                return .succeeded
            }
            let outcome = AIDictionaryOutcome.noResult(engine)
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        } catch {
            guard !Task.isCancelled, id == requestSeq else { return .cancelled }
            surface.model.aiWaitingLong = false
            let outcome = AIDictionaryOutcome.failed(engine, error)
            if let prefix = wordCardPrefix() { presentWordCardAIFailure(outcome, prefix: prefix) }
            return outcome
        }
    }

    /// Settles a non-success AI dictionary lookup when neither a system entry nor a quick translation
    /// is shown: no engine → Apple Foundation Models plain translation or the needs-model card;
    /// no result, content failure, or HTTP 400/408 → plain stream on the same engine; anything else →
    /// the failure card at once.
    func settleAIDictionaryWithoutQuick(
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
    func runAIDictionaryButton() {
        guard launchMode.allowsAIWordLookup, surface.model.action == .aiDictionary,
              let (source, kind, src, tgt, likely) = pendingAIWord else { return }
        pendingAIWord = nil
        let offersComparison = surface.model.context?.offersComparison ?? false
        cancel()
        let id = requestSeq
        surface.model.beginCard(
            context: PanelRequestContext(
                cardID: UUID(),
                source: source,
                kind: kind,
                sourceLanguage: src,
                targetLanguage: tgt,
                likelySourceLanguage: likely,
                offersComparison: offersComparison
            )
        )
        surface.model.aiState = .loading
        surface.model.subtitle = String(localized: "Querying the AI dictionary…")
        surface.refresh()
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

    /// Puts "Compare Words" on the card of a word in the reader's own language. Only its button sends the
    /// word, whatever the dictionary mode, so it needs a ready model but no change of mode.
    func offerComparison() {
        guard launchMode.allowsAIWordLookup, surface.model.context?.offersComparison == true,
              surface.model.comparisonState == .none, surface.model.action == .none, BYOKConfig.isReady else { return }
        surface.model.action = .compareWords
    }

    static func wordings(
        _ kind: InputKind, of source: String, in target: String, explainedIn reader: String,
        engine: any StructuredRefineEngine
    ) async -> Result<StructuredResult, any Error> {
        do {
            return .success(try await TranslationFlowPolicy.withTimeLimit(
                TranslationFlowPolicy.aiDictionaryTimeout,
                timeoutError: TranslationFlowPolicy.AIDictionaryTimeoutError(
                    seconds: TranslationFlowPolicy.aiDictionaryTimeoutSeconds
                )
            ) {
                try await engine.structured(kind: kind, source: source, firstLanguage: target, secondLanguage: reader)
            })
        } catch {
            return .failure(error)
        }
    }

    /// Adds other wordings below a sentence that was translated on this Mac only.
    func findWordings() {
        let model = surface.model
        guard let context = model.context, let translation = model.finishedTranslation,
              let engine = structuredRefiner() else { return }
        let id = requestSeq
        let subtitle = model.subtitle
        model.action = .none
        model.refining = true
        surface.refresh()
        let own = Self.ownAndOtherLanguage.own
        comparison?.cancel()
        comparison = Task { [weak self] in
            let result = await Self.wordings(
                .expression, of: context.source, in: context.targetLanguage, explainedIn: own, engine: engine
            )
            guard let self, !Task.isCancelled, id == self.requestSeq else { return }
            model.refining = false
            switch result {
            case .success(.sentence(var analysis)):
                analysis.refinedTranslation = translation
                analysis.alternatives = LookUpPolicy.wordings(analysis.alternatives, besides: translation)
                model.analysis = analysis
                model.structured = true
                model.subtitle = "\(subtitle) + \(engine.label)\(engine.provenance)"
            case .success, .failure:
                model.subtitle = subtitle + String(localized: " · other wordings failed")
                if case .failure(let error) = result {
                    model.subtitle += " · " + TransportErrorDescription.message(for: error)
                }
                model.essentialSubtitle = true
                model.action = .findWordings   // offer another try
            }
            self.surface.refresh()
        }
    }

    func compareWords() {
        guard let context = surface.model.context, context.offersComparison,
              let engine = structuredRefiner() else { return }
        let id = requestSeq
        surface.model.action = .none
        surface.model.comparisonState = .loading
        surface.refresh()
        let own = Self.ownAndOtherLanguage.own
        comparison?.cancel()
        comparison = Task { [weak self] in
            let result = await Self.wordings(
                .comparison, of: context.source, in: context.targetLanguage, explainedIn: own, engine: engine
            )
            guard let self, !Task.isCancelled, id == self.requestSeq else { return }
            let model = self.surface.model
            switch result {
            case .success(.sentence(let comparison)) where !comparison.alternatives.isEmpty:
                model.comparison = comparison
                model.comparisonProvenance = engine.provenance
                model.comparisonState = .done
            case .success:
                model.comparisonNote = String(localized: "Comparison: no result")
                model.comparisonState = .failed
                model.action = .compareWords   // offer another try
            case .failure(let error):
                let reason = TransportErrorDescription.message(for: error)
                model.comparisonNote = String(localized: "Comparison failed\(engine.provenance) · \(reason)")
                model.comparisonState = .failed
                model.action = .compareWords
            }
            self.surface.refresh()
        }
    }
}
