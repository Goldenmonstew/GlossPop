import XCTest
@testable import GlossPop

/// A card speech controller that touches nothing on the machine: a fake synthesiser, a fixed voice
/// list, fixed preferences and a calibrator that renders nothing and stores nothing.
@MainActor
enum CardSpeechTestSupport {
    static let britishVoice = SpeechVoice(identifier: "v.en-GB", language: "en-GB", name: "V", quality: .standard,
                                          isSystemDefault: true, isNovelty: false, isPersonal: false)

    /// A panel model with fixed settings instead of this machine's.
    static func model(compact: Bool = false, firstLanguage: String = "zh-Hans") -> PanelModel {
        PanelModel(compact: compact, firstLanguage: { firstLanguage })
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

    func testExpectedBehaviourForeignSourceIsRead() {
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "en", targetLanguage: "zh-Hans", firstLanguage: "zh-Hans"),
            .init(side: .source, language: "en")
        )
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "ja", targetLanguage: "en", firstLanguage: "en"),
            .init(side: .source, language: "ja")
        )
    }

    func testExpectedBehaviourSourceInTheFirstLanguageReadsTheTranslation() {
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh", targetLanguage: "en", firstLanguage: "zh-Hans"),
            .init(side: .translation, language: "en")
        )
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh-TW", targetLanguage: "en", firstLanguage: "zh-Hant"),
            .init(side: .translation, language: "en")
        )
    }

    func testEdgeCaseCrossScriptChineseKeepsTheScriptsApart() {
        // Simplified reader, Traditional source translated into Simplified: the source is foreign.
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh-TW", targetLanguage: "zh-Hans", firstLanguage: "zh-Hans"),
            .init(side: .source, language: "zh-TW")
        )
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh-Hant", targetLanguage: "zh-Hans", firstLanguage: "zh-Hans"),
            .init(side: .source, language: "zh-Hant")
        )
        // Traditional reader, Simplified source translated into Traditional: the source is foreign.
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh", targetLanguage: "zh-Hant", firstLanguage: "zh-Hant"),
            .init(side: .source, language: "zh")
        )
        // Simplified reader, Simplified source translated into Traditional: the translation is foreign.
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "zh", targetLanguage: "zh-Hant", firstLanguage: "zh-Hans"),
            .init(side: .translation, language: "zh-Hant")
        )
        // Undetected source with a translation in the other script: the translation is foreign.
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "auto", targetLanguage: "zh-Hant", firstLanguage: "zh-Hans"),
            .init(side: .translation, language: "zh-Hant")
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

    func testEdgeCaseUndetectedSourceDecidesByTheTarget() {
        XCTAssertEqual(
            PassageSpeechPolicy.choice(sourceLanguage: "auto", targetLanguage: "en", firstLanguage: "zh-Hans"),
            .init(side: .translation, language: "en")
        )
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", targetLanguage: "zh-Hans", firstLanguage: "zh-Hans"))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "auto", targetLanguage: "auto", firstLanguage: "zh-Hans"))
        XCTAssertNil(PassageSpeechPolicy.choice(sourceLanguage: "zh", targetLanguage: "auto", firstLanguage: "zh-Hans"))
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
    func testExpectedBehaviourPanelModelOffersAPassageOnlyOnTranslationCards() {
        let model = CardSpeechTestSupport.model()
        model.firstLanguage = { "zh-Hans" }
        let context = PanelRequestContext(cardID: UUID(), source: "会议很长。", kind: .sentence,
                                          sourceLanguage: "zh", targetLanguage: "en")
        model.beginCard(context: context)
        model.refined = "The meeting"
        XCTAssertNil(model.passageRequest, "the translation is still streaming")
        model.finishedTranslation = "The meeting was long."
        XCTAssertEqual(model.passageRequest?.text, "The meeting was long.")

        model.systemEntry = SystemDictionary.Entry(headword: "会议", pronunciation: "huìyì", body: "", hasCJK: true)
        XCTAssertNil(model.passageRequest, "word cards read their headword instead")

        model.beginCard(context: nil)
        XCTAssertNil(model.passageRequest, "message cards have no passage")
        XCTAssertNil(model.finishedTranslation)
        XCTAssertNil(model.pronunciationGroups)
    }

    @MainActor
    func testExpectedBehaviourPassageWordLimitUsesOnlyTheSpokenSide() async throws {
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

        model.firstLanguage = { "en" }
        let translation = try XCTUnwrap(model.passageRequest)
        XCTAssertEqual(translation.id, .passage(card: cardID, side: .translation))
        XCTAssertEqual(model.tokenisedSide?.side, .translation)
        XCTAssertEqual(model.tokenisedSide?.text, translation.text)
    }

    @MainActor
    func testExpectedBehaviourPanelModelUsesOneWordLimitForTokensAndPassageEligibility() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        for calibration in speech.latestCalibrations { _ = await calibration.value }
        let raisedLimit = SentenceTokens.maxWords + 1
        let source = Array(repeating: "word", count: raisedLimit).joined(separator: " ")

        let standard = CardSpeechTestSupport.model()
        let raised = PanelModel(compact: false, firstLanguage: { "zh-Hans" }, maxTokenisedWords: raisedLimit)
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
        let model = PanelModel(compact: false, firstLanguage: { "fr" }, passageSpans: spanStore)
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
        let model = PanelModel(compact: true, firstLanguage: { "ja" })
        XCTAssertTrue(model.compact)
        XCTAssertEqual(model.firstLanguage(), "ja")
        XCTAssertFalse(CardSpeechTestSupport.model().compact)
    }
}
