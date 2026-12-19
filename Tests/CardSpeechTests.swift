import XCTest
@testable import GlossPop

/// A card speech controller that touches nothing on the machine: a fake synthesiser, a fixed voice
/// list, fixed preferences and a calibrator that renders nothing and stores nothing.
@MainActor
enum CardSpeechTestSupport {
    static let britishVoice = SpeechVoice(identifier: "v.en-GB", language: "en-GB", name: "V", quality: .standard,
                                          isSystemDefault: true, isNovelty: false, isPersonal: false)
    static let americanVoice = SpeechVoice(identifier: "v.en-US", language: "en-US", name: "V", quality: .standard,
                                           isSystemDefault: true, isNovelty: false, isPersonal: false)

    /// A panel model with fixed settings instead of this machine's.
    static func model(compact: Bool = false, accentDisplay: AccentDisplay = .both) -> PanelModel {
        PanelModel(compact: compact, accentDisplay: { accentDisplay })
    }

    static func controller(
        synthesiser: FakeSpeechSynthesiser = FakeSpeechSynthesiser(),
        voices: [SpeechVoice] = [britishVoice]
    ) -> SpeechController<CardSpeechID> {
        SpeechController(
            synthesiser: synthesiser,
            voiceLoader: { voices },
            preferences: { SpeechPreferences(accent: .british, rate: .normal) },
            calibrator: SilentSampleRenderer.isolatedCalibrator(),
            notificationCenter: NotificationCenter()
        )
    }
}

final class CardSpeechTests: XCTestCase {
    // MARK: Identity and gate

    func testExpectedBehaviourEveryIDCarriesItsCard() {
        let card = UUID()
        XCTAssertEqual(CardSpeechID.reading(card: card, group: 1, accent: .british).cardID, card)
        XCTAssertEqual(CardSpeechID.passage(card: card, side: .translation).cardID, card)
        XCTAssertEqual(CardSpeechID.token(card: card, word: 3).cardID, card)
        XCTAssertNotEqual(CardSpeechID.reading(card: card, group: 0, accent: .british),
                          CardSpeechID.reading(card: card, group: 0, accent: .american))
    }

    func testEdgeCaseRequestsFromAnOlderCardAreRefused() {
        let old = UUID()
        let current = UUID()
        XCTAssertTrue(CardSpeechGate.allows(.passage(card: current, side: .source), currentCardID: current))
        XCTAssertFalse(CardSpeechGate.allows(.passage(card: old, side: .source), currentCardID: current))
        XCTAssertFalse(CardSpeechGate.allows(.reading(card: old, group: 0, accent: nil), currentCardID: nil))
    }

    func testExpectedBehaviourSpeechEventsReportTheirCard() {
        let card = UUID()
        let request = CardSpeechRequest(id: .passage(card: card, side: .source), text: "Hello.", language: "en")
        XCTAssertEqual(ResultCardEvent.toggleSpeech(request).cardID, card)
    }

    // MARK: Passage side

    func testExpectedBehaviourTheSourceIsReadInItsOwnLanguage() {
        for language in ["en", "ja", "zh", "zh-TW"] {
            XCTAssertEqual(
                PassageSpeechPolicy.choice(sourceLanguage: language, likelyLanguage: nil),
                .init(side: .source, language: language),
                language
            )
        }
        // A detected source language wins over any unconfident guess.
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh-Hant", likelyLanguage: "en"),
            .init(side: .source, language: "zh-Hant")
        )
    }

    func testExpectedBehaviourEachSpeechActionSupersedesPendingOnes() {
        var generations = SpeechActionGeneration()
        let lookup = generations.begin()
        XCTAssertTrue(generations.isCurrent(lookup))
        let passage = generations.begin()   // the footer speaker pressed while the lookup runs
        XCTAssertFalse(generations.isCurrent(lookup))
        XCTAssertTrue(generations.isCurrent(passage))
        generations.invalidate()             // stop, dismiss or a new card
        XCTAssertFalse(generations.isCurrent(passage))
    }

    func testEdgeCaseUndetectedSourceIsReadInTheLikelyLanguage() {
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: "en"),
            .init(side: .source, language: "en")
        )
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: "zh"),
            .init(side: .source, language: "zh")
        )
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "und", likelyLanguage: "fr"),
            .init(side: .source, language: "fr")
        )
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: nil))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: "und"))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: ""))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", likelyLanguage: "auto"))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "", likelyLanguage: nil))
    }

    func testExpectedBehaviourTranslationIsReadOnlyOnceFinished() {
        let card = UUID()
        let translation = PassageSpeechPolicy.Choice(side: .translation, language: "en")
        XCTAssertNil(PassageSpeechPolicy.request(cardID: card, choice: translation, source: "会议", finishedTranslation: nil))
        XCTAssertNil(PassageSpeechPolicy.request(cardID: card, choice: translation, source: "会议", finishedTranslation: "  "))
        XCTAssertEqual(
            PassageSpeechPolicy.request(cardID: card, choice: translation, source: "会议", finishedTranslation: "meeting"),
            CardSpeechRequest(id: .passage(card: card, side: .translation), text: "meeting", language: "en")
        )
        let source = PassageSpeechPolicy.Choice(side: .source, language: "en")
        XCTAssertEqual(
            PassageSpeechPolicy.request(cardID: card, choice: source, source: "Call it a day.", finishedTranslation: nil),
            CardSpeechRequest(id: .passage(card: card, side: .source), text: "Call it a day.", language: "en")
        )
    }

    // MARK: Card model

    @MainActor
    func testExpectedBehaviourPanelModelOffersTheSourcePassageFromTheFirstFrame() {
        let model = CardSpeechTestSupport.model()
        let id = UUID()
        let context = PanelRequestContext(cardID: id, source: "会议很长。", kind: .sentence,
                                          sourceLanguage: "zh", targetLanguage: "en")
        let expected = CardSpeechRequest(id: .passage(card: id, side: .source), text: "会议很长。", language: "zh")
        model.beginCard(context: context)
        XCTAssertEqual(model.passageRequest, expected)
        model.refining = true
        model.refined = "The meeting"
        XCTAssertEqual(model.passageRequest, expected)
        model.finishedTranslation = "The meeting was long."
        XCTAssertEqual(model.passageRequest, expected)

        model.systemEntry = SystemDictionary.Entry(headword: "会议", pronunciation: "huìyì", body: "", hasCJK: true)
        XCTAssertNil(model.passageRequest, "word cards read their headword instead")

        model.beginCard(context: nil)
        XCTAssertNil(model.passageRequest, "message cards have no passage")
        XCTAssertNil(model.finishedTranslation)
        XCTAssertNil(model.pronunciationGroups)
    }

    @MainActor
    func testExpectedBehaviourAPassageOverTheWordLimitIsReadButNotTokenised() async throws {
        let model = CardSpeechTestSupport.model()
        let frenchVoice = SpeechVoice(identifier: "v.fr-FR", language: "fr-FR", name: "V", quality: .standard,
                                     isSystemDefault: true, isNovelty: false, isPersonal: false)
        let speech = CardSpeechTestSupport.controller(voices: [CardSpeechTestSupport.britishVoice, frenchVoice])
        await speech.loadVoices().value
        model.speech = speech
        let longSource = String(repeating: "word ", count: SentenceTokens.maxWords + 1)
        let cardID = UUID()
        model.beginCard(context: PanelRequestContext(
            cardID: cardID, source: longSource, kind: .sentence, sourceLanguage: "en", targetLanguage: "fr"
        ))
        model.finishedTranslation = "La réunion était longue."

        let source = try XCTUnwrap(model.passageRequest)
        XCTAssertEqual(source.id, .passage(card: cardID, side: .source))
        XCTAssertNil(model.tokenisedSide)
    }

    @MainActor
    func testExpectedBehaviourPanelModelUsesOneWordLimitForTokensAndPassageEligibility() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        for calibration in speech.latestCalibrations { _ = await calibration.value }
        let raisedLimit = SentenceTokens.maxWords + 1
        let source = Array(repeating: "word", count: raisedLimit).joined(separator: " ")

        let standard = CardSpeechTestSupport.model()
        let raised = PanelModel(compact: false, maxTokenisedWords: raisedLimit)
        for model in [standard, raised] {
            model.speech = speech
            model.beginCard(context: PanelRequestContext(
                cardID: UUID(), source: source, kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
            ))
            model.finishedTranslation = "词语。"
        }

        XCTAssertNil(standard.tokenisedSide)
        let side = try XCTUnwrap(raised.tokenisedSide)
        XCTAssertEqual(side.runs.filter { $0.kind == .word }.count, raisedLimit)
        XCTAssertEqual(side.text, try XCTUnwrap(raised.passageRequest).text)
    }

    @MainActor
    func testExpectedBehaviourANewCardStopsSpeech() async {
        let fake = FakeSpeechSynthesiser()
        let speech = CardSpeechTestSupport.controller(synthesiser: fake)
        await speech.loadVoices().value
        let model = CardSpeechTestSupport.model()
        model.speech = speech
        let card = UUID()
        model.beginCard(context: PanelRequestContext(
            cardID: card, source: "Hello.", kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        speech.speak(CardSpeechRequest(id: .passage(card: card, side: .source), text: "Hello.", language: "en"))
        XCTAssertTrue(speech.isSpeaking(.passage(card: card, side: .source)))
        model.beginCard(context: nil)
        XCTAssertEqual(speech.state, .idle)
        XCTAssertEqual(fake.stopCount, 1)
    }

    @MainActor
    func testExpectedBehaviourCardSpeechCanStopBeforeTheNextCardBegins() async {
        let fake = FakeSpeechSynthesiser()
        let speech = CardSpeechTestSupport.controller(synthesiser: fake)
        await speech.loadVoices().value
        let spanStore = PassageSpansStore(compute: { _, _ in [] })
        let model = PanelModel(compact: false, passageSpans: spanStore)
        model.speech = speech
        let card = UUID()
        let text = "A short sentence."
        let id = CardSpeechID.passage(card: card, side: .source)
        model.beginCard(context: PanelRequestContext(
            cardID: card, source: text, kind: .sentence, sourceLanguage: "en", targetLanguage: "fr"
        ))
        model.refining = true
        model.preparePassageSpans(accent: .british)
        let key = PassageSpansKey(text: text, accent: .british)
        let pendingSpeech = model.speechActions.begin()
        speech.speak(CardSpeechRequest(id: id, text: text, language: "en"))
        XCTAssertTrue(speech.isSpeaking(id))
        XCTAssertTrue(spanStore.isComputing(cardID: card, key: key))

        model.stopCardSpeech()

        XCTAssertEqual(fake.stopCount, 1)
        XCTAssertEqual(speech.state, .idle)
        XCTAssertFalse(model.speechActions.isCurrent(pendingSpeech))
        XCTAssertTrue(spanStore.latestTask?.isCancelled == true)
        XCTAssertFalse(spanStore.isComputing(cardID: card, key: key))
        XCTAssertEqual(model.context?.cardID, card)
    }

    func testExpectedBehaviourAManualActionMarksItsCardForAutoPlay() {
        var generations = SpeechActionGeneration()
        let card = UUID()
        XCTAssertFalse(generations.hadManualAction(on: card))
        let autoPlay = generations.begin()
        XCTAssertFalse(generations.hadManualAction(on: card), "auto-play itself is not a manual action")
        let pressed = generations.beginManual(on: card)
        XCTAssertTrue(generations.hadManualAction(on: card))
        XCTAssertFalse(generations.hadManualAction(on: UUID()))
        XCTAssertFalse(generations.isCurrent(autoPlay))
        XCTAssertTrue(generations.isCurrent(pressed))
    }

    @MainActor
    func testExpectedBehaviourThePanelModelTakesItsSettingsFromTheCaller() {
        let model = PanelModel(compact: true, accentDisplay: { .american })
        XCTAssertTrue(model.compact)
        XCTAssertEqual(model.accentDisplay(), .american)
        let standard = CardSpeechTestSupport.model()
        XCTAssertFalse(standard.compact)
        XCTAssertEqual(standard.accentDisplay(), .both)
    }

    @MainActor
    func testExpectedBehaviourAnEnglishSourceIsReadAndTappableWhileTheTranslationStreams() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        let model = CardSpeechTestSupport.model()
        model.speech = speech
        let card = UUID()
        let source = "Please record the meeting."
        model.beginCard(context: PanelRequestContext(
            cardID: card, source: source, kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        model.refining = true
        model.refined = ""
        XCTAssertNil(model.finishedTranslation)

        let request = try XCTUnwrap(model.passageRequest)
        XCTAssertEqual(request.id, .passage(card: card, side: .source))
        XCTAssertEqual(request.text, source)
        XCTAssertEqual(request.language, "en")
        XCTAssertEqual(model.tokenisedSide?.side, .source)
        XCTAssertEqual(model.tokenisedSide?.text, source)

        model.refined = "请把会议"
        XCTAssertEqual(model.passageRequest, request)

        XCTAssertTrue(HeadwordReadings.shouldAutoReadSentence(
            enabled: true,
            isAid: false,
            kind: .sentence,
            isWordCard: false,
            request: request,
            translationUnderWay: true,
            translationFinished: false,
            voicesReady: true,
            manualActionOnCard: false,
            tokenisedSide: model.tokenisedSide,
            lastAutoReadCardID: nil
        ))
    }

    @MainActor
    func testEdgeCaseAnUndetectedSourceIsReadInItsLikelyLanguageOrNotAtAll() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        let model = CardSpeechTestSupport.model()
        model.speech = speech
        let source = "Please record the meeting."
        let card = UUID()
        model.beginCard(context: PanelRequestContext(
            cardID: card, source: source, kind: .sentence,
            sourceLanguage: "auto", targetLanguage: "zh-Hans", likelySourceLanguage: "en"
        ))
        model.finishedTranslation = "请把会议录下来。"

        let request = try XCTUnwrap(model.passageRequest)
        XCTAssertEqual(request.id, .passage(card: card, side: .source))
        XCTAssertEqual(request.text, source)
        XCTAssertEqual(request.language, "en")
        XCTAssertEqual(model.tokenisedSide?.side, .source)

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: source, kind: .sentence,
            sourceLanguage: "auto", targetLanguage: "zh-Hans", likelySourceLanguage: nil
        ))
        model.finishedTranslation = "请把会议录下来。"
        XCTAssertNil(model.passageRequest)
        XCTAssertNil(model.tokenisedSide)
    }
}
