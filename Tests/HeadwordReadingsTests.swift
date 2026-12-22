import XCTest
@testable import GlossPop

/// Group shapes as the system dictionary returns them (layout and transcriptions only).
private enum Shapes {
    static func v(_ accent: EnglishAccent?, _ ipa: String) -> PronunciationVariant {
        PronunciationVariant(accent: accent, ipa: ipa)
    }

    static let record = [
        PronunciationGroup(label: "noun", variants: [v(.british, "ˈrɛkɔːd"), v(.american, "ˈrɛkərd")]),
        PronunciationGroup(label: "verb", variants: [v(.british, "rɪˈkɔːd"), v(.american, "rəˈkɔrd")]),
    ]
    static let present = [
        PronunciationGroup(label: "adjective, noun", variants: [v(.american, "ˈprɛznt")]),
        PronunciationGroup(label: "verb", variants: [v(.british, "prɪˈzɛnt"), v(.american, "priˈzɛnt")]),
    ]
    static let lead = [
        PronunciationGroup(label: "verb, noun, adjective", variants: [v(.british, "liːd"), v(.american, "lid")]),
        PronunciationGroup(label: "noun", variants: [v(.british, "lɛd"), v(.american, "lɛd")]),
    ]
    static let read = [
        PronunciationGroup(label: "verb, noun", variants: [v(.british, "riːd"), v(.american, "rid")]),
        PronunciationGroup(label: "past tense, past participle read", variants: [v(nil, "red")]),
    ]
    static let schedule = [
        PronunciationGroup(label: "", variants: [
            v(.british, "ˈʃɛdjuːl"), v(.british, "ˈskɛdjuːl"), v(.american, "ˈskɛˌdʒul"), v(.american, "ˈskɛdʒəl"),
        ]),
    ]
    static let tomato = [
        PronunciationGroup(label: "", variants: [v(.british, "təˈmɑːtəʊ"), v(.american, "təˈmeɪˌdoʊ")]),
    ]
    static let monolingual = [PronunciationGroup(label: "", variants: [v(nil, "təˈmɑːtəʊ")])]
    static let monolingualRecord = [
        PronunciationGroup(label: "noun", variants: [v(nil, "ˈrɛkɔːd")]),
        PronunciationGroup(label: "verb", variants: [v(nil, "rɪˈkɔːd")]),
    ]
    static let monolingualLive = [
        PronunciationGroup(label: "verb", variants: [v(nil, "lɪv")]),
        PronunciationGroup(label: "adjective", variants: [v(nil, "lʌɪv")]),
    ]
    static let export = [
        PronunciationGroup(label: "verb", variants: [v(.british, "ˈɛkspɔːt"), v(.british, "ɛkˈspɔːt"), v(.american, "ˈɛkˌspɔrt")]),
        PronunciationGroup(label: "noun", variants: [v(.british, "ˈɛkspɔːt"), v(.american, "ˈɛkˌspɔrt")]),
    ]
    static let americanOnlyLot = [
        PronunciationGroup(label: "noun", variants: [v(.american, "ˈkɑnˌtɛnt")]),
        PronunciationGroup(label: "adjective", variants: [v(.british, "kənˈtɛnt"), v(.american, "kənˈtɛnt")]),
    ]
}

final class HeadwordReadingsTests: XCTestCase {
    private let uk = ReadingButton(accent: .british)
    private let us = ReadingButton(accent: .american)

    // MARK: Rows

    func testExpectedBehaviourSingleReadingPrintsBothAccentsWithButtons() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.tomato, printed: "ignored", hasVoice: true)
        XCTAssertEqual(rows, [
            ReadingRow(group: 0, label: "", items: [
                ReadingItem(tag: .british, text: "/təˈmɑːtəʊ/", button: uk),
                ReadingItem(tag: .american, text: "/təˈmeɪˌtoʊ/", button: us),
            ]),
        ])
    }

    func testExpectedBehaviourSeveralReadingsGetOneLabelledRowEach() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.record, printed: "", hasVoice: true)
        XCTAssertEqual(rows.map(\.label), ["noun", "verb"])
        XCTAssertEqual(rows.map(\.group), [0, 1])
        XCTAssertEqual(rows[1].items, [
            ReadingItem(tag: .british, text: "/rɪˈkɔːd/", button: uk),
            ReadingItem(tag: .american, text: "/rəˈkɔːrd/", button: us),
        ])
        let lead = HeadwordReadings.rows(language: "en", groups: Shapes.lead, printed: "", hasVoice: true)
        XCTAssertEqual(lead[1].items.map(\.text), ["/led/", "/led/"])
    }

    func testExpectedBehaviourSeveralTranscriptionsOfOneAccentArePrintedTogether() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.schedule, printed: "", hasVoice: true)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].items, [
            ReadingItem(tag: .british, text: "/ˈʃedjuːl, ˈskedjuːl/", button: uk),
            ReadingItem(tag: .american, text: "/ˈskeˌdʒuːl, ˈskedʒəl/", button: us),
        ])
    }

    func testExpectedBehaviourAccentlessTranscriptionIsPrintedOnceBeforeBothButtons() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.monolingual, printed: "", hasVoice: true)
        XCTAssertEqual(rows[0].items, [
            ReadingItem(tag: nil, text: "/təˈmɑːtəʊ/", button: nil),
            ReadingItem(tag: .british, text: nil, button: uk),
            ReadingItem(tag: .american, text: nil, button: us),
        ])
        let read = HeadwordReadings.rows(language: "en", groups: Shapes.read, printed: "", hasVoice: true)
        XCTAssertEqual(read[1].label, "past tense, past participle read")
        XCTAssertEqual(read[1].items, [
            ReadingItem(tag: nil, text: "/red/", button: nil),
            ReadingItem(tag: .british, text: nil, button: uk),
            ReadingItem(tag: .american, text: nil, button: us),
        ])
    }

    func testEdgeCaseMissingAccentKeepsItsTagAndButton() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.present, printed: "", hasVoice: true)
        XCTAssertEqual(rows[0].label, "adjective, noun")
        XCTAssertEqual(rows[0].items, [
            ReadingItem(tag: .british, text: nil, button: uk),
            ReadingItem(tag: .american, text: "/ˈpreznt/", button: us),
        ])
    }

    func testEdgeCaseWithoutAVoiceTranscriptionsStayAndButtonsGo() {
        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.present, printed: "", hasVoice: false)
        XCTAssertEqual(rows[0].items, [ReadingItem(tag: .american, text: "/ˈpreznt/", button: nil)])
        XCTAssertEqual(rows[1].items.compactMap(\.button), [])
    }

    func testExpectedBehaviourEnglishWithoutGroupsKeepsThePrintedTextAndOffersBothAccents() {
        let rows = HeadwordReadings.rows(language: "en", groups: [], printed: " /ˈɡlɒspɒp/ ", hasVoice: true)
        XCTAssertEqual(rows, [
            ReadingRow(group: 0, label: "", items: [
                ReadingItem(tag: nil, text: "/ˈɡlɒspɒp/", button: nil),
                ReadingItem(tag: .british, text: nil, button: uk),
                ReadingItem(tag: .american, text: nil, button: us),
            ]),
        ])
        XCTAssertEqual(HeadwordReadings.rows(language: "en", groups: [], printed: "", hasVoice: true)[0].items.count, 2)
        XCTAssertEqual(HeadwordReadings.rows(language: "en", groups: [], printed: "", hasVoice: false), [])
    }

    func testExpectedBehaviourOtherLanguagesGetThePrintedTextAndOneButton() {
        let rows = HeadwordReadings.rows(language: "zh-Hans", groups: [], printed: "huìyì", hasVoice: true)
        XCTAssertEqual(rows, [
            ReadingRow(group: 0, label: "", items: [
                ReadingItem(tag: nil, text: "huìyì", button: ReadingButton(accent: nil)),
            ]),
        ])
        let silent = HeadwordReadings.rows(language: "zh-Hans", groups: [], printed: "huìyì", hasVoice: false)
        XCTAssertEqual(silent[0].items, [ReadingItem(tag: nil, text: "huìyì", button: nil)])
        XCTAssertEqual(HeadwordReadings.rows(language: "ja", groups: [], printed: "", hasVoice: false), [])
    }

    // MARK: Transcription policy

    func testExpectedBehaviourSingleReadingPassesNoTranscription() {
        for accent in [EnglishAccent.british, .american] {
            XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.schedule, group: 0, accent: accent))
            XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.monolingual, group: 0, accent: accent))
        }
        XCTAssertNil(HeadwordReadings.transcription(groups: [], group: 0, accent: .british))
    }

    func testExpectedBehaviourAReadingButtonSpeaksTheDictionaryTranscriptionOfASingleReading() {
        let card = UUID()
        func request(_ groups: [PronunciationGroup], _ button: ReadingButton) -> CardSpeechRequest {
            HeadwordReadings.request(cardID: card, headword: "word", language: "en", groups: groups, group: 0, button: button)
        }
        XCTAssertEqual(request(Shapes.schedule, uk).transcription, "ˈʃɛdjuːl")
        XCTAssertEqual(request(Shapes.schedule, us).transcription, "ˈskɛˌdʒul")
        XCTAssertEqual(request(Shapes.tomato, uk).transcription, "təˈmɑːtəʊ")
        // The unlabelled English button and a card without readings read the spelling.
        XCTAssertNil(request(Shapes.schedule, ReadingButton(accent: nil)).transcription)
        XCTAssertNil(request([], uk).transcription)
        // Inside a sentence a single reading is still read from the spelling.
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.schedule, group: 0, accent: .british))
    }

    func testExpectedBehaviourSeveralReadingsPassTheButtonsAccent() {
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.record, group: 0, accent: .british), "ˈrɛkɔːd")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.record, group: 1, accent: .american), "rəˈkɔrd")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.lead, group: 1, accent: .british), "lɛd")
    }

    func testEdgeCaseFallsBackToAccentlessThenToTheOtherAccentInTheButtonsNotation() {
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.read, group: 1, accent: .british), "red")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.read, group: 1, accent: .american), "rɛd")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.present, group: 0, accent: .british), "ˈprɛznt")
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.present, group: 5, accent: .british))
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.read, group: 0, accent: nil))
    }

    func testExpectedBehaviourGroupsWithTheSameFirstTranscriptionAreSpelled() {
        for group in 0..<2 {
            for accent in [EnglishAccent.british, .american] {
                XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.export, group: group, accent: accent))
            }
        }
    }

    func testExpectedBehaviourMonolingualTranscriptionsServeBothButtonsWhenConvertible() {
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.monolingualRecord, group: 1, accent: .british), "rɪˈkɔːd")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.monolingualLive, group: 1, accent: .american), "laɪv")
        // British ɔː may or may not carry an American r, so the American button spells.
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.monolingualRecord, group: 0, accent: .american))
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.monolingualRecord, group: 1, accent: .american))
    }

    func testEdgeCaseAnUnconvertibleReadingIsSpelledForThatButtonOnly() {
        // American ɑ is LOT or PALM, so the British button cannot borrow it.
        XCTAssertNil(HeadwordReadings.transcription(groups: Shapes.americanOnlyLot, group: 0, accent: .british))
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.americanOnlyLot, group: 1, accent: .british), "kənˈtɛnt")
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.americanOnlyLot, group: 0, accent: .american), "ˈkɑnˌtɛnt")
    }

    func testExpectedBehaviourRequestSpeaksTheHeadwordInTheButtonsAccent() {
        let card = UUID()
        let request = HeadwordReadings.request(
            cardID: card, headword: "record", language: "en", groups: Shapes.record, group: 1, button: us
        )
        XCTAssertEqual(request, SpeechRequest(
            id: .reading(card: card, group: 1, accent: .american),
            text: "record", language: "en", accent: .american, transcription: "rəˈkɔrd"
        ))
        let chinese = HeadwordReadings.request(
            cardID: card, headword: "会议", language: "zh-Hans", groups: [], group: 0, button: ReadingButton(accent: nil)
        )
        XCTAssertEqual(chinese.language, "zh-Hans")
        XCTAssertNil(chinese.accent)
        XCTAssertNil(chinese.transcription)
    }

    // MARK: Language

    func testExpectedBehaviourLanguageFollowsDetectionThenGroupsThenScript() {
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "fr", headword: "chef", groups: Shapes.lead), "fr")
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "auto", headword: "lead", groups: Shapes.lead), "en")
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "auto", headword: "data", groups: []), "en")
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "auto", headword: "会议", groups: []), "zh")
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "auto", headword: "ありがとう", groups: []), "ja")
        XCTAssertNil(HeadwordReadings.language(sourceLanguage: "auto", headword: "café", groups: []))
    }

    func testALoneGreekLetterIsReadInEnglishByItsName() throws {
        // Detected as Greek, "μ" would be read by a Greek voice while its entry prints /mjuː/.
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "el", headword: "μ", groups: []), "en")
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "el", headword: "μα", groups: []), "el")
        let group = try XCTUnwrap(GreekLetterName.reading(of: "μ")).group
        let rows = HeadwordReadings.rows(language: "en", groups: [group], printed: "", hasVoice: true)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.items.first?.text, "/mjuː/")
        XCTAssertEqual(rows.first?.items.compactMap(\.button?.accent), [.british, .american])
        XCTAssertEqual(HeadwordReadings.buttonTranscription(groups: [group], group: 0, accent: .british), "mjuː")
        XCTAssertEqual(HeadwordReadings.buttonTranscription(groups: [group], group: 0, accent: .american), "mju")
    }

    func testExpectedBehaviourGroupsAreLookedUpForEnglishAndUndetectedLatinText() {
        XCTAssertTrue(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "en", headword: "record"))
        XCTAssertTrue(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "look up"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "会议"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "zh-Hans", headword: "会议"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "de", headword: "Haus"))
    }

    func testExpectedBehaviourGroupsAreLookedUpForAnUndetectedWordLikelyEnglish() {
        XCTAssertTrue(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "jalapeño", likelyLanguage: "en"))
        XCTAssertTrue(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "naïve", likelyLanguage: "en"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "jalapeño", likelyLanguage: nil))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "Rodríguez", likelyLanguage: "es"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "auto", headword: "会议", likelyLanguage: "en"))
        XCTAssertFalse(HeadwordReadings.shouldLookUpGroups(sourceLanguage: "de", headword: "Haus", likelyLanguage: "en"))
    }

    // MARK: Stale lookups

    func testEdgeCaseLookupForAnOlderOrConvertedCardIsDropped() {
        let card = UUID()
        XCTAssertTrue(HeadwordReadings.acceptsLookup(for: card, currentCardID: card, isWordCard: true))
        XCTAssertFalse(HeadwordReadings.acceptsLookup(for: card, currentCardID: UUID(), isWordCard: true))
        XCTAssertFalse(HeadwordReadings.acceptsLookup(for: card, currentCardID: nil, isWordCard: true))
        XCTAssertFalse(HeadwordReadings.acceptsLookup(for: card, currentCardID: card, isWordCard: false))
    }

    // MARK: Auto-play

    private func autoPlay(
        enabled: Bool = true, isAid: Bool = false, kind: InputKind = .word, isWordCard: Bool = true,
        headwordVisible: Bool = true, voicesReady: Bool = true, manual: Bool = false,
        language: String? = "en", groupsKnown: Bool = true, card: UUID, last: UUID? = nil
    ) -> Bool {
        HeadwordReadings.shouldAutoPlay(
            enabled: enabled, isAid: isAid, kind: kind, isWordCard: isWordCard,
            headwordVisible: headwordVisible, voicesReady: voicesReady, manualActionOnCard: manual,
            language: language,
            groupsKnown: groupsKnown, cardID: card, lastAutoPlayedCardID: last
        )
    }

    func testExpectedBehaviourAutoPlayOncePerEnglishWordCard() {
        let card = UUID()
        XCTAssertTrue(autoPlay(card: card))
        XCTAssertFalse(autoPlay(card: card, last: card))
        XCTAssertTrue(autoPlay(card: card, last: UUID()))
    }

    func testEdgeCaseAutoPlayNeedsTheSettingAndAnEnglishWordWithKnownGroups() {
        let card = UUID()
        XCTAssertFalse(autoPlay(enabled: false, card: card))
        XCTAssertFalse(autoPlay(isAid: true, card: card))
        XCTAssertFalse(autoPlay(kind: .sentence, card: card))
        XCTAssertFalse(autoPlay(isWordCard: false, card: card))
        XCTAssertFalse(autoPlay(language: "zh-Hans", card: card))
        XCTAssertFalse(autoPlay(language: nil, card: card))
        XCTAssertFalse(autoPlay(groupsKnown: false, card: card))
    }

    func testEdgeCaseAutoPlayWaitsForTheHeadwordAndTheVoices() {
        let card = UUID()
        // A card that pins no headword yet shows no buttons to read.
        XCTAssertFalse(autoPlay(headwordVisible: false, card: card))
        // Cold start: the voice list has not arrived, so nothing could be spoken yet.
        XCTAssertFalse(autoPlay(voicesReady: false, card: card))
        // The user pressed a speaker on the card before the voices arrived: no auto-play over it.
        XCTAssertFalse(autoPlay(manual: true, card: card))
        // The card counts as played only once a request was accepted, so a later call still plays.
        XCTAssertTrue(autoPlay(card: card, last: nil))
    }

    func testExpectedBehaviourAutoPlaySpeaksTheConfiguredAccentsFirstReading() {
        let card = UUID()
        let request = HeadwordReadings.autoPlayRequest(cardID: card, headword: "record", groups: Shapes.record, accent: .american)
        XCTAssertEqual(request.id, .reading(card: card, group: 0, accent: .american))
        XCTAssertEqual(request.transcription, "ˈrɛkərd")
        let none = HeadwordReadings.autoPlayRequest(cardID: card, headword: "glosspop", groups: [], accent: .british)
        XCTAssertEqual(none.accent, .british)
        XCTAssertNil(none.transcription)
    }

    private func autoRead(
        enabled: Bool = true, isAid: Bool = false, kind: InputKind = .sentence, isWordCard: Bool = false,
        foreignSide: PassageSide = .source, underWay: Bool = false, finished: Bool = true,
        voicesReady: Bool = true, manual: Bool = false, text: String = "A short sentence.",
        language: String = "en", showsTokens: Bool = true, shownSide: PassageSide? = nil,
        shownText: String? = nil, card: UUID, last: UUID? = nil
    ) -> Bool {
        let request = CardSpeechRequest(id: .passage(card: card, side: foreignSide), text: text, language: language)
        let tokenisedSide = showsTokens ? TokenisedSide(
            side: shownSide ?? foreignSide, language: language, text: shownText ?? text, runs: []
        ) : nil
        return HeadwordReadings.shouldAutoReadSentence(
            enabled: enabled, isAid: isAid, kind: kind, isWordCard: isWordCard, request: request,
            translationUnderWay: underWay, translationFinished: finished, voicesReady: voicesReady,
            manualActionOnCard: manual, tokenisedSide: tokenisedSide, lastAutoReadCardID: last
        )
    }

    func testExpectedBehaviourAutoReadStartsTheForeignSourceWhileTranslationIsUnderWay() {
        let card = UUID()
        XCTAssertTrue(autoRead(underWay: true, finished: false, card: card))
        XCTAssertTrue(autoRead(card: card))
        XCTAssertFalse(autoRead(finished: false, card: card))
    }

    func testExpectedBehaviourAutoReadIgnoresAPreviewAndWaitsForTheFinalForeignTranslation() {
        let card = UUID()
        XCTAssertFalse(autoRead(foreignSide: .translation, underWay: true, finished: false, card: card))
        XCTAssertFalse(autoRead(foreignSide: .translation, finished: false, card: card))
        XCTAssertTrue(autoRead(foreignSide: .translation, underWay: true, finished: true, card: card))
        XCTAssertTrue(autoRead(foreignSide: .translation, card: card))
    }

    func testExpectedBehaviourAutoReadWaitsForAVoiceAndPlaysOnlyOncePerCard() {
        let card = UUID()
        XCTAssertFalse(autoRead(underWay: true, finished: false, voicesReady: false, card: card))
        XCTAssertTrue(autoRead(underWay: true, finished: false, voicesReady: true, card: card))
        XCTAssertFalse(autoRead(voicesReady: true, card: card, last: card))
        XCTAssertTrue(autoRead(card: UUID(), last: card))
    }

    func testExpectedBehaviourManualSpeechBlocksAutoReadOnEitherSide() {
        let card = UUID()
        XCTAssertFalse(autoRead(underWay: true, finished: false, manual: true, card: card))
        XCTAssertFalse(autoRead(foreignSide: .translation, manual: true, card: card))
    }

    func testExpectedBehaviourAutoReadRequiresAnEnabledSentenceCardInARegularLaunch() {
        let card = UUID()
        XCTAssertFalse(autoRead(enabled: false, card: card))
        XCTAssertFalse(autoRead(isAid: true, card: card))
        XCTAssertFalse(autoRead(kind: .word, card: card))
        XCTAssertFalse(autoRead(kind: .phrase, card: card))
        XCTAssertFalse(autoRead(isWordCard: true, card: card))
        XCTAssertTrue(autoPlay(card: card))
    }

    func testExpectedBehaviourAutoReadAcceptsOnlyTextWithinTheTappableWordLimit() {
        let card = UUID()
        let atLimit = String(repeating: "word ", count: SentenceTokens.maxWords)
        let aboveLimit = atLimit + "word"
        XCTAssertTrue(autoRead(text: atLimit, showsTokens: SentenceTokens.runs(of: atLimit, language: "en") != nil, card: card))
        XCTAssertFalse(autoRead(
            text: aboveLimit, showsTokens: SentenceTokens.runs(of: aboveLimit, language: "en") != nil, card: card
        ))
    }

    func testExpectedBehaviourAutoReadRequiresTheExactVisibleTokenisedSideAndText() {
        let card = UUID()
        let arabic = "هذا نص قصير."
        let picked = SentenceSpeech.tokenisedText(
            kind: .sentence, isWordCard: false, choice: .init(side: .source, language: "ar"), source: arabic,
            translationUnderWay: true, finishedTranslation: nil, hasVoice: true
        )
        XCTAssertNil(picked)
        XCTAssertFalse(autoRead(underWay: true, finished: false, text: arabic, language: "ar", showsTokens: picked != nil, card: card))
        XCTAssertFalse(autoRead(shownSide: .translation, card: card))
        XCTAssertFalse(autoRead(shownText: "A different sentence.", card: card))
        XCTAssertFalse(autoRead(text: "Café.", shownText: "Cafe\u{301}.", card: card))
        XCTAssertTrue(autoRead(text: "Café.", shownText: "Café.", card: card))
    }

    // MARK: Labelled accents

    private func voice(_ language: String, _ name: String) -> SpeechVoice {
        SpeechVoice(identifier: "v.\(language)", language: language, name: name, quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false)
    }

    func testEdgeCaseOnlyAnAmericanVoiceOffersOnlyTheUSButton() {
        let voices = [voice("en-US", "Samantha")]
        // Selection falls back across accents, so the British request would get the American voice.
        XCTAssertEqual(SpeechVoicePolicy.voice(forContent: "en", accent: .british, in: voices)?.name, "Samantha")
        let accents = HeadwordReadings.labelledAccents(in: voices)
        XCTAssertEqual(accents, [.american])

        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.record, printed: "", hasVoice: true, accents: accents)
        XCTAssertEqual(rows[0].items, [
            ReadingItem(tag: .british, text: "/ˈrekɔːd/", button: nil),
            ReadingItem(tag: .american, text: "/ˈrekərd/", button: us),
        ])
        let present = HeadwordReadings.rows(language: "en", groups: Shapes.present, printed: "", hasVoice: true, accents: accents)
        XCTAssertEqual(present[0].items, [ReadingItem(tag: .american, text: "/ˈpreznt/", button: us)])
        let bare = HeadwordReadings.rows(language: "en", groups: [], printed: "", hasVoice: true, accents: accents)
        XCTAssertEqual(bare[0].items, [ReadingItem(tag: .american, text: nil, button: us)])
    }

    func testEdgeCaseOnlyABritishVoiceOffersOnlyTheUKButton() {
        XCTAssertEqual(HeadwordReadings.labelledAccents(in: [voice("en-GB", "Daniel")]), [.british])
        XCTAssertEqual(HeadwordReadings.labelledAccents(in: [voice("en-GB", "Daniel"), voice("en-US", "Samantha")]),
                       [.british, .american])
        // Another English voice still reads an unlabelled speaker but is neither accent.
        XCTAssertEqual(HeadwordReadings.labelledAccents(in: [voice("en-AU", "Karen")]), [])
        XCTAssertEqual(HeadwordReadings.labelledAccents(in: []), [])
    }

    func testEdgeCaseAnotherEnglishVoiceGetsOneUnlabelledButton() {
        let accents = HeadwordReadings.labelledAccents(in: [voice("en-AU", "Karen")])
        XCTAssertTrue(accents.isEmpty)
        let plain = ReadingButton(accent: nil)

        let rows = HeadwordReadings.rows(language: "en", groups: Shapes.record, printed: "", hasVoice: true, accents: accents)
        XCTAssertEqual(rows[0].items, [
            ReadingItem(tag: .british, text: "/ˈrekɔːd/", button: nil),
            ReadingItem(tag: .american, text: "/ˈrekərd/", button: nil),
            ReadingItem(tag: nil, text: nil, button: plain),
        ])
        XCTAssertEqual(rows[1].items.compactMap(\.button), [], "one button for the whole headword")

        let bare = HeadwordReadings.rows(language: "en", groups: [], printed: "/x/", hasVoice: true, accents: accents)
        XCTAssertEqual(bare[0].items, [
            ReadingItem(tag: nil, text: "/x/", button: nil),
            ReadingItem(tag: nil, text: nil, button: plain),
        ])
        // No English voice at all: still no button.
        XCTAssertEqual(HeadwordReadings.rows(language: "en", groups: [], printed: "", hasVoice: false, accents: []), [])
        XCTAssertFalse(HeadwordReadings.offersUnlabelledEnglishButton(hasVoice: true, accents: [.american]))

        let card = UUID()
        let request = HeadwordReadings.request(
            cardID: card, headword: "record", language: "en", groups: Shapes.record, group: 0, button: plain
        )
        XCTAssertEqual(request, SpeechRequest(
            id: .reading(card: card, group: 0, accent: nil), text: "record", language: "en", accent: nil, transcription: nil
        ))
    }

    func testEdgeCaseAutoPlaySendsTheRequestOfAButtonTheCardShows() {
        let card = UUID()
        func autoPlayed(_ accent: EnglishAccent, _ accents: Set<EnglishAccent>) -> CardSpeechRequest {
            HeadwordReadings.autoPlayRequest(cardID: card, headword: "record", groups: Shapes.record,
                                             accent: accent, accents: accents)
        }
        func button(_ button: ReadingButton) -> CardSpeechRequest {
            HeadwordReadings.request(cardID: card, headword: "record", language: "en", groups: Shapes.record,
                                     group: 0, button: button)
        }
        // Only en-AU: the single unlabelled button.
        XCTAssertEqual(autoPlayed(.british, []), button(ReadingButton(accent: nil)))
        // Only an American voice while British is configured: the US button.
        XCTAssertEqual(autoPlayed(.british, [.american]), button(us))
        // Both accents: the configured one.
        XCTAssertEqual(autoPlayed(.american, [.british, .american]), button(us))
        XCTAssertEqual(autoPlayed(.british, [.british, .american]), button(uk))
    }

    // MARK: Accent display

    func testExpectedBehaviourOneShownAccentLeavesOutTheOtherAccent() {
        let record = HeadwordReadings.rows(
            language: "en", groups: Shapes.record, printed: "", hasVoice: true, shown: [.british]
        )
        XCTAssertEqual(record.map(\.label), ["noun", "verb"])
        XCTAssertEqual(record.flatMap(\.items), [
            ReadingItem(tag: .british, text: "/ˈrekɔːd/", button: uk),
            ReadingItem(tag: .british, text: "/rɪˈkɔːd/", button: uk),
        ])

        let tomato = HeadwordReadings.rows(
            language: "en", groups: Shapes.tomato, printed: "", hasVoice: true, shown: [.american]
        )
        XCTAssertEqual(tomato, [
            ReadingRow(group: 0, label: "", items: [
                ReadingItem(tag: .american, text: "/təˈmeɪˌtoʊ/", button: us),
            ]),
        ])
    }

    func testEdgeCaseAShownAccentWithoutATranscriptionKeepsItsTagAndButton() {
        let rows = HeadwordReadings.rows(
            language: "en", groups: Shapes.present, printed: "", hasVoice: true, shown: [.british]
        )
        XCTAssertEqual(rows.map(\.group), [0, 1])
        XCTAssertEqual(rows[0].items, [ReadingItem(tag: .british, text: nil, button: uk)])
        XCTAssertEqual(rows[1].items, [ReadingItem(tag: .british, text: "/prɪˈzent/", button: uk)])
        XCTAssertEqual(HeadwordReadings.transcription(groups: Shapes.present, group: 0, accent: .british), "ˈprɛznt")

        let silent = HeadwordReadings.rows(
            language: "en", groups: Shapes.present, printed: "", hasVoice: false, shown: [.british]
        )
        XCTAssertEqual(silent, [
            ReadingRow(group: 1, label: "verb", items: [
                ReadingItem(tag: .british, text: "/prɪˈzent/", button: nil),
            ]),
        ])
    }

    func testExpectedBehaviourAccentlessTranscriptionsAndPrintedTextStayWithOneAccent() {
        let monolingual = HeadwordReadings.rows(
            language: "en", groups: Shapes.monolingual, printed: "", hasVoice: true, shown: [.american]
        )
        XCTAssertEqual(monolingual[0].items, [
            ReadingItem(tag: nil, text: "/təˈmɑːtəʊ/", button: nil),
            ReadingItem(tag: .american, text: nil, button: us),
        ])

        let printed = HeadwordReadings.rows(
            language: "en", groups: [], printed: "/ˈɡlɒspɒp/", hasVoice: true, shown: [.british]
        )
        XCTAssertEqual(printed[0].items, [
            ReadingItem(tag: nil, text: "/ˈɡlɒspɒp/", button: nil),
            ReadingItem(tag: .british, text: nil, button: uk),
        ])
    }

    func testEdgeCaseNoVoiceForTheShownAccentPutsOneUnlabelledSpeakerOnTheFirstReading() {
        let unlabelled = ReadingButton(accent: nil)

        let record = HeadwordReadings.rows(
            language: "en", groups: Shapes.record, printed: "",
            hasVoice: true, accents: [.american], shown: [.british]
        )
        XCTAssertEqual(record[0].items, [
            ReadingItem(tag: .british, text: "/ˈrekɔːd/", button: nil),
            ReadingItem(tag: nil, text: nil, button: unlabelled),
        ])
        XCTAssertEqual(record[1].items, [
            ReadingItem(tag: .british, text: "/rɪˈkɔːd/", button: nil),
        ])

        let present = HeadwordReadings.rows(
            language: "en", groups: Shapes.present, printed: "",
            hasVoice: true, accents: [.american], shown: [.british]
        )
        XCTAssertEqual(present, [
            ReadingRow(group: 0, label: "adjective, noun", items: [
                ReadingItem(tag: nil, text: nil, button: unlabelled),
            ]),
            ReadingRow(group: 1, label: "verb", items: [
                ReadingItem(tag: .british, text: "/prɪˈzent/", button: nil),
            ]),
        ])

        let card = UUID()
        let autoPlayed = HeadwordReadings.autoPlayRequest(
            cardID: card, headword: "present", groups: Shapes.present, accent: .british,
            accents: [.american], shown: [.british]
        )
        XCTAssertEqual(autoPlayed, HeadwordReadings.request(
            cardID: card, headword: "present", language: "en", groups: Shapes.present,
            group: present[0].group, button: unlabelled
        ))
        XCTAssertEqual(autoPlayed.id, .reading(card: card, group: 0, accent: nil))

        XCTAssertEqual(
            HeadwordReadings.rows(language: "zh-Hans", groups: [], printed: "huìyì", hasVoice: true, shown: [.british]),
            HeadwordReadings.rows(language: "zh-Hans", groups: [], printed: "huìyì", hasVoice: true)
        )
    }
}
