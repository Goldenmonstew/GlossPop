import Foundation

// Sentences: an on-device translation first, then the model's translation and analysis.
extension TranslationFlow {
    func runSentenceRequest(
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
            text: NumericDates.spelledOut(in: context.source, language: recognisedSource?.languageCode?.identifier),
            sourceLanguage: recognisedSource, targetCode: context.targetLanguage
        )
        let stage = SentenceInstantStage(
            id: id, context: context, plan: plan, request: request, engine: engine,
            translator: services.instantTranslator(engine: engine, demoLanguages: demoLanguages),
            deadline: startedAt.advanced(by: .seconds(10)),
            onSnapshot: { [weak self] stage in self?.updateInstantSentenceCard(stage) }
        )
        if stage.localConfiguration != nil { localInstantStage = stage }
        defer { stage.stop() }
        surface.model.refining = true
        surface.model.subtitle = SentenceTranslationPolicy.waitingSubtitle
        surface.present()
        if demoLanguages != nil, engine == .localModel {
            surface.model.compact = false
            surface.refresh()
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

    func runSentenceModel(id: Int, context: PanelRequestContext, instantStage: SentenceInstantStage? = nil) async {
        let source = context.source
        let src = context.sourceLanguage
        let tgt = context.targetLanguage
        if context.asksForWordings || BYOKConfig.sentenceAnalysisEnabled, let engine = structuredRefiner() {
            await runSentence(id: id, source: source, src: src, tgt: tgt, engine: engine,
                              asksForWordings: context.asksForWordings, instantStage: instantStage)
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

    func runInstantSentenceStage(_ stage: SentenceInstantStage) async -> InstantSentenceTranslationResult? {
        guard let result = await stage.result(), acceptsInstantUpdate(stage), !stage.state.hasModelText else {
            return nil
        }
        stage.state.receiveInstantResult(result)
        updateInstantSentenceCard(stage)
        return result
    }

    func acceptsInstantUpdate(_ stage: SentenceInstantStage) -> Bool {
        SentenceTranslationPolicy.acceptsInstantUpdate(
            requestID: stage.id, currentRequestID: requestSeq, cardID: stage.context.cardID,
            currentCardID: surface.model.context?.cardID, isCancelled: Task.isCancelled
        )
    }

    func updateInstantSentenceCard(_ stage: SentenceInstantStage) {
        guard acceptsInstantUpdate(stage) else { return }
        let context = stage.context
        let model = surface.model
        switch stage.state.presentation {
        case .unchanged:
            break
        case .waitingForInstant:
            model.subtitle = SentenceTranslationPolicy.waitingSubtitle
            surface.refresh()
        case .waitingForModel:
            model.refined = ""
            model.copyText = nil
            model.copyConfirmed = false
            model.subtitle = SentenceTranslationPolicy.waitingSubtitle
            model.essentialSubtitle = false
            surface.refresh()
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
            surface.refreshWhileStreaming()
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

    func finishInstantSentenceCard(
        _ translation: InstantSentenceTranslation, stage: SentenceInstantStage,
        status: SentenceTranslationPolicy.InstantSubtitleStatus
    ) {
        let context = stage.context
        let model = surface.model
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
        // Offline-only translation never sends the sentence by itself; the button does, when clicked.
        if context.asksForWordings, stage.plan == .instantOnly, !launchMode.isDemo, BYOKConfig.isReady {
            model.action = .findWordings
        }
        surface.refresh()
        autoReadSentenceIfEligible()
        if !launchMode.isDemo {
            HistoryStore.record(source: context.source, result: translation.text, subtitle: model.subtitle)
        }
    }

    func beginModelTranslation(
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
        surface.model.refining = true
        surface.model.subtitle = subtitle
        if reusesCard || instantStage != nil { surface.refresh() } else { surface.present() }
        autoReadSentenceIfEligible()
    }

    func publishModelTranslation(
        _ text: String, translatingSubtitle: String, instantStage: SentenceInstantStage?, isFinal: Bool = false
    ) {
        if let instantStage {
            switch instantStage.state.receiveModelSnapshot(text, isFinal: isFinal) {
            case .ignore, .hold:
                return
            case .firstText:
                if instantStage.progress.engine == .localModel { instantStage.stop() }
                surface.model.subtitle = translatingSubtitle
                surface.model.essentialSubtitle = false
            case .subsequentText:
                break
            }
        }
        surface.model.refined = text
        publishStreamingCopy(text)
        surface.refreshWhileStreaming()
    }

    /// Puts a finished model translation on the card if it was held back behind a longer instant one.
    func publishHeldModelTranslation(
        _ text: String, translatingSubtitle: String, instantStage: SentenceInstantStage?
    ) {
        guard let instantStage, !instantStage.state.hasModelText else { return }
        publishModelTranslation(text, translatingSubtitle: translatingSubtitle, instantStage: instantStage, isFinal: true)
    }

    func handleSentenceModelFailure(_ subtitle: String, instantStage: SentenceInstantStage?) -> Bool {
        guard let instantStage, instantStage.state.modelFailed(subtitle) else { return false }
        updateInstantSentenceCard(instantStage)
        return true
    }

    func showModelTranslationFailure(source: String, subtitle: String) {
        failSentenceAutoRead()
        surface.model.refining = false
        surface.model.refined = source
        applyResultPayload(nil)
        surface.model.subtitle = subtitle
        surface.model.essentialSubtitle = true
        surface.refresh()
    }

    /// Sentence = PROGRESSIVE: stream the translation first (instant feel), THEN append the syntax analysis,
    /// so the user isn't staring at a spinner while one big combined call completes.
    func runSentence(id: Int, source: String, src: String, tgt: String, engine: StructuredRefineEngine,
                             asksForWordings: Bool = false, instantStage: SentenceInstantStage? = nil) async {
        guard !Task.isCancelled, id == requestSeq else { return }
        let translatingSubtitle = String(localized: "\(src) → \(tgt) · \(engine.label) translating…")
        beginModelTranslation(subtitle: translatingSubtitle, instantStage: instantStage)
        // Stage 2 (analysis) runs CONCURRENTLY with stage 1: it analyses the SOURCE, not the translation,
        // so it needn't wait for the stream to finish. The full card lands at max(translation, analysis)
        // instead of their sum. If the translation fails below, the early return cancels this child task.
        async let analysisResult = engine.structured(
            kind: asksForWordings ? .expression : .sentence, source: source,
            firstLanguage: tgt,
            secondLanguage: asksForWordings ? Self.ownAndOtherLanguage.own : TargetLanguage.firstLanguage)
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
                surface.model.refining = false
                surface.model.refined = translation
                surface.model.finishedTranslation = translation
                publishPlainResultActions(translation, allowsVocabulary: false)
                surface.model.subtitle = failure
                surface.model.essentialSubtitle = true
                appendTruncationNote(source: source)
                surface.refresh()
                HistoryStore.record(source: source, result: translation, subtitle: surface.model.subtitle)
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
        surface.model.finishedTranslation = translation
        // Stage 2 — syntax analysis appended (translation stays on screen).
        surface.model.subtitle = asksForWordings
            ? String(localized: "\(src) → \(tgt) · \(engine.label) finding other wordings…")
            : String(localized: "\(src) → \(tgt) · \(engine.label) analysing…")
        surface.refresh()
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
                analysis.alternatives = LookUpPolicy.wordings(analysis.alternatives, besides: translation)
                if InputClassifier.isMultiSentence(source) {
                    // A paragraph has no single S/V/O — drop it, keep the grammar points + notes.
                    analysis.syntax.subject = ""; analysis.syntax.predicate = ""; analysis.syntax.objects = []
                }
                surface.model.analysis = analysis
                surface.model.structured = true
            }
        } catch {
            guard !Task.isCancelled, id == requestSeq else { return } // syntax failed → keep the translation, but say so
            analysisFailed = true
        }
        surface.model.refining = false
        // Translation succeeded either way; be honest when only the syntax analysis failed.
        surface.model.subtitle = "\(src) → \(tgt) · \(engine.label)\(engine.provenance)" + (
            !analysisFailed ? "" : asksForWordings
                ? String(localized: " · other wordings failed") : String(localized: " · analysis failed")
        )
        surface.model.essentialSubtitle = analysisFailed   // partial failure stays visible in 简洁浮窗
        publishCompletedTranslation(translation, source: source, allowsVocabulary: false, instantStage: instantStage)
    }

    /// The user's CONFIGURED model wins: if BYOK is ready, use its protocol-native engine so the model and
    /// supported options apply. Apple FM is only the fallback when no BYOK is set up.
    func activeRefiner() async -> (any RefineEngine)? {
        if let snapshot = BYOKConfig.snapshot() {
            return BYOKEngineFactory.make(snapshot: snapshot)
        }
        if await services.foundationModels.isAvailable() { return services.foundationModels }
        return nil
    }

    /// Plain streamed translation. `tgt` is resolved by the caller via TargetLanguage.
    /// `reusesCard`: true when called as a structured-fallback (card already presented → just refresh).
    func runPrimary(id: Int, source: String, src: String, tgt: String, refiner: RefineEngine,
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
                    surface.model.refining = false
                    surface.model.finishedTranslation = accumulated
                    surface.model.subtitle = "\(src) → \(tgt) · \(refiner.label)\(refiner.provenance)"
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
                    surface.model.refining = false
                    surface.model.finishedTranslation = accumulated
                    surface.model.subtitle = interrupted
                    surface.model.essentialSubtitle = true
                    appendTruncationNote(source: source)
                    publishPlainResultActions(accumulated, allowsVocabulary: false)
                    HistoryStore.record(source: source, result: accumulated, subtitle: surface.model.subtitle)
                    surface.refresh()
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

    func publishCompletedTranslation(
        _ text: String, source: String, allowsVocabulary: Bool, instantStage: SentenceInstantStage?
    ) {
        appendTruncationNote(source: source)
        let historySubtitle = surface.model.subtitle
        if let instantStage, acceptsInstantUpdate(instantStage),
           let notice = SentenceTranslationPolicy.downloadNote(
               plan: instantStage.plan, systemResult: instantStage.completedResult, notifiedPairs: services.notifiedDownloadPairs,
               isDemo: launchMode.isDemo, appendingTo: historySubtitle
           ) {
            services.notifiedDownloadPairs.insert(notice.pair)
            surface.model.subtitle = notice.subtitle.text
            surface.model.essentialSubtitle = notice.subtitle.isEssential
        }
        publishPlainResultActions(text, allowsVocabulary: allowsVocabulary)
        surface.refresh()
        autoReadSentenceIfEligible()
        HistoryStore.record(source: source, result: text, subtitle: historySubtitle)
    }

    /// Says in the footer when only part of the selection was translated; essential, so it stays
    /// visible in compact mode.
    func appendTruncationNote(source: String) {
        guard let note = TranslationFlowPolicy.truncationNote(for: source) else { return }
        surface.model.subtitle += " · " + note
        surface.model.essentialSubtitle = true
    }
}
