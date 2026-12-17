import XCTest
@testable import GlossPop

@MainActor
final class WordCardHeadwordTests: XCTestCase {
    func testExpectedBehaviourSystemHeadwordAndReadingsStayPinnedWhenAIArrives() async throws {
        let model = CardSpeechTestSupport.model()
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        model.speech = speech
        model.context = PanelRequestContext(
            cardID: UUID(), source: "recorded", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.systemEntry = .init(headword: "recorded", pronunciation: "/rɪˈkɔːdɪd/", body: "verb", hasCJK: false)
        let groups = [PronunciationGroup(label: "verb", variants: [.init(accent: .british, ipa: "rɪˈkɔːdɪd")])]
        model.pronunciationGroups = groups
        let expected = WordCardHeadword(text: "recorded", pronunciation: "/rɪˈkɔːdɪd/")
        XCTAssertEqual(model.pinnedHeadword, expected)
        model.aiState = .loading
        XCTAssertEqual(model.pinnedHeadword, expected)

        model.aiEntry = .init(headword: "record", pronunciation: "/rɪˈkɔːd/")
        model.aiState = .done
        let headword = try XCTUnwrap(model.pinnedHeadword)
        XCTAssertEqual(headword, expected)
        let header = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
        let readings = try XCTUnwrap(header.readings)
        XCTAssertEqual(readings.headword, "recorded")
        XCTAssertEqual(readings.rows.flatMap(\.items), [
            ReadingItem(tag: .british, text: "/rɪˈkɔːdɪd/", button: ReadingButton(accent: .british)),
        ])

        model.aiState = .failed
        XCTAssertEqual(model.pinnedHeadword, expected)
    }

    func testExpectedBehaviourAIOnlyHeadwordAndReadingsAppearWithTheResult() async throws {
        let model = CardSpeechTestSupport.model()
        model.context = PanelRequestContext(
            cardID: UUID(), source: "recorded", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.aiEntry = .init(headword: "record", pronunciation: "/rɪˈkɔːd/")
        model.aiState = .none
        XCTAssertNil(model.pinnedHeadword)
        XCTAssertFalse(model.showsAIHeadword)

        let selectionHeadword = WordCardHeadword(text: "recorded", pronunciation: "")
        for state in [AIDictState.loading, .failed] {
            model.aiState = state
            XCTAssertEqual(model.pinnedHeadword, selectionHeadword)
            XCTAssertFalse(model.showsAIHeadword)
        }

        model.aiState = .done
        let headword = try XCTUnwrap(model.pinnedHeadword)
        XCTAssertEqual(headword, WordCardHeadword(text: "record", pronunciation: "/rɪˈkɔːd/"))
        XCTAssertFalse(model.showsAIHeadword)
        let header = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
        XCTAssertNil(header.readings)

        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        model.speech = speech
        model.pronunciationGroups = []
        let readings = try XCTUnwrap(header.readings)
        XCTAssertEqual(readings.headword, "record")
        XCTAssertEqual(readings.rows.flatMap(\.items), [
            ReadingItem(tag: nil, text: "/rɪˈkɔːd/", button: nil),
            ReadingItem(tag: .british, text: nil, button: ReadingButton(accent: .british)),
        ])
    }

    func testExpectedBehaviourAISectionKeepsItsHeadwordWhenDifferentFromThePinnedWord() {
        let model = CardSpeechTestSupport.model()
        model.systemEntry = .init(headword: "Ice  creams.", pronunciation: "", body: "noun", hasCJK: false)
        model.aiState = .done
        XCTAssertFalse(model.showsAIHeadword)

        model.aiEntry = .init(headword: "ice creams")
        XCTAssertFalse(model.showsAIHeadword)

        model.aiEntry = .init(headword: "ice cream")
        XCTAssertTrue(model.showsAIHeadword)
    }

    func testExpectedBehaviourQuickTranslationAndLoadingAIPinTrimmedSelectionAndYieldToAIEntry() async throws {
        let model = CardSpeechTestSupport.model()
        let context = PanelRequestContext(
            cardID: UUID(),
            source: "  substantial intellectual contribution \n",
            kind: .phrase,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans"
        )
        model.beginCard(context: context)
        model.refined = "plain sentence translation"
        XCTAssertNil(model.pinnedHeadword)

        let expectedSelection = WordCardHeadword(text: "substantial intellectual contribution", pronunciation: "")
        for state in [AIDictState.loading, .failed] {
            model.aiState = state
            XCTAssertEqual(model.pinnedHeadword, expectedSelection)
            XCTAssertFalse(model.showsAIHeadword)
        }

        model.quickTranslation = QuickTranslation(
            text: "实质性的智力贡献",
            label: SentenceTranslationPolicy.instantEngineLabel(for: .macOS),
            isFinished: true
        )
        for state in [AIDictState.none, .loading, .failed] {
            model.aiState = state
            XCTAssertEqual(model.pinnedHeadword, expectedSelection)
            XCTAssertFalse(model.showsAIHeadword)
        }

        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        model.speech = speech
        model.pronunciationGroups = []
        let quickHeadword = try XCTUnwrap(model.pinnedHeadword)
        let header = PinnedWordCardHeadword(model: model, headword: quickHeadword, onResultEvent: { _ in })
        let readings = try XCTUnwrap(header.readings)
        XCTAssertEqual(readings.headword, "substantial intellectual contribution")
        XCTAssertEqual(readings.rows.flatMap(\.items), [
            ReadingItem(tag: .british, text: nil, button: ReadingButton(accent: .british)),
        ])

        model.aiEntry = .init(headword: "substantial intellectual contribution", pronunciation: "/səbˈstænʃəl/")
        model.aiState = .done
        XCTAssertEqual(
            model.pinnedHeadword,
            WordCardHeadword(text: "substantial intellectual contribution", pronunciation: "/səbˈstænʃəl/")
        )
        XCTAssertFalse(model.showsAIHeadword)

        model.aiWaitingLong = true
        model.beginCard(context: context)
        XCTAssertNil(model.quickTranslation)
        XCTAssertFalse(model.aiWaitingLong)
        XCTAssertNil(model.pinnedHeadword)
    }

    func testExpectedBehaviourSystemEntryWinsOverQuickTranslationAndBlankSourceIsNotPinned() {
        let model = CardSpeechTestSupport.model()
        let quick = QuickTranslation(
            text: "实质性的智力贡献",
            label: SentenceTranslationPolicy.instantEngineLabel(for: .macOS),
            isFinished: true
        )

        model.quickTranslation = quick
        model.aiState = .loading
        XCTAssertNil(model.pinnedHeadword)

        model.context = PanelRequestContext(
            cardID: UUID(), source: " \n\t ", kind: .phrase, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        XCTAssertNil(model.pinnedHeadword)
        model.quickTranslation = nil
        XCTAssertNil(model.pinnedHeadword)

        model.context = PanelRequestContext(
            cardID: UUID(), source: "record", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.quickTranslation = quick
        model.systemEntry = .init(headword: "record", pronunciation: "/ˈrɛkɔːd/", body: "noun", hasCJK: false)
        XCTAssertEqual(model.pinnedHeadword, WordCardHeadword(text: "record", pronunciation: "/ˈrɛkɔːd/"))
    }

    func testExpectedBehaviourOneShownAccentFiltersThePinnedReadings() async throws {
        let model = CardSpeechTestSupport.model(accentDisplay: .american)
        let speech = CardSpeechTestSupport.controller(
            voices: [CardSpeechTestSupport.britishVoice, CardSpeechTestSupport.americanVoice]
        )
        await speech.loadVoices().value
        model.speech = speech
        model.context = PanelRequestContext(
            cardID: UUID(), source: "record", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.systemEntry = .init(
            headword: "record", pronunciation: "BrE ˈrɛkɔːd, AmE ˈrɛkərd", body: "noun", hasCJK: false
        )
        model.pronunciationGroups = [
            PronunciationGroup(label: "noun", variants: [
                .init(accent: .british, ipa: "ˈrɛkɔːd"), .init(accent: .american, ipa: "ˈrɛkərd"),
            ]),
            PronunciationGroup(label: "verb", variants: [
                .init(accent: .british, ipa: "rɪˈkɔːd"), .init(accent: .american, ipa: "rəˈkɔrd"),
            ]),
        ]

        let headword = try XCTUnwrap(model.pinnedHeadword)
        let header = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
        let readings = try XCTUnwrap(header.readings)
        let us = ReadingButton(accent: .american)
        XCTAssertEqual(readings.rows.flatMap(\.items), [
            ReadingItem(tag: .american, text: "/ˈrekərd/", button: us),
            ReadingItem(tag: .american, text: "/rəˈkɔːrd/", button: us),
        ])
    }

    func testEdgeCaseAHiddenAccentIsNotPrintedWhenNoReadingIsLeft() async throws {
        // No English voice, and the entry has a transcription only in the accent the card hides.
        let speech = CardSpeechTestSupport.controller(voices: [])
        await speech.loadVoices().value
        func header(_ display: AccentDisplay, groups: [PronunciationGroup]?) throws -> PinnedWordCardHeadword {
            let model = CardSpeechTestSupport.model(accentDisplay: display)
            model.speech = speech
            model.context = PanelRequestContext(
                cardID: UUID(), source: "gotten", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
            )
            model.systemEntry = .init(headword: "gotten", pronunciation: "AmE ˈɡɑːtn", body: "verb", hasCJK: false)
            model.pronunciationGroups = groups
            let headword = try XCTUnwrap(model.pinnedHeadword)
            return PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
        }
        let american = [PronunciationGroup(label: "", variants: [.init(accent: .american, ipa: "ˈɡɑːtn")])]

        let britishOnly = try header(.british, groups: american)
        XCTAssertNil(britishOnly.readings)
        XCTAssertEqual(britishOnly.printedPronunciation, "")

        // Until the readings are known the entry's own text stands in for them.
        XCTAssertEqual(try header(.british, groups: nil).printedPronunciation, "AmE ˈɡɑːtn")
        // With both accents the American transcription is a reading row.
        let both = try header(.both, groups: american)
        XCTAssertEqual(both.readings?.rows.flatMap(\.items), [
            ReadingItem(tag: .american, text: "/ˈɡɑːtn/", button: nil),
        ])
    }

    func testExpectedBehaviourTheSpokenHeadwordFollowsThePinnedHeadword() {
        let model = CardSpeechTestSupport.model()
        let context = PanelRequestContext(
            cardID: UUID(), source: " recorded ", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.beginCard(context: context)
        XCTAssertNil(model.spokenHeadword)

        model.aiState = .loading
        XCTAssertEqual(model.spokenHeadword, "recorded")

        model.quickTranslation = QuickTranslation(
            text: "录制",
            label: SentenceTranslationPolicy.instantEngineLabel(for: .macOS),
            isFinished: false
        )
        XCTAssertEqual(model.spokenHeadword, "recorded")

        model.aiEntry = .init(headword: "record", pronunciation: "/rɪˈkɔːd/")
        model.aiState = .done
        XCTAssertEqual(model.spokenHeadword, "record")

        model.systemEntry = .init(headword: "recorded", pronunciation: "/rɪˈkɔːdɪd/", body: "verb", hasCJK: false)
        XCTAssertEqual(model.spokenHeadword, "recorded")

        model.systemEntry = .init(headword: " ", pronunciation: "", body: "verb", hasCJK: false)
        XCTAssertEqual(model.spokenHeadword, "recorded")

        model.beginCard(context: context)
        XCTAssertNil(model.spokenHeadword)
    }

    func testExpectedBehaviourBiographyHeadwordSpeaksOnlyTheSelectedSurname() {
        func spoken(source: String, headword: String) -> String? {
            let model = CardSpeechTestSupport.model()
            model.beginCard(context: PanelRequestContext(
                cardID: UUID(), source: source, kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
            ))
            model.systemEntry = .init(headword: headword, pronunciation: "", body: "noun", hasCJK: false)
            return model.spokenHeadword
        }

        XCTAssertEqual(spoken(source: "Nehru", headword: "Nehru, Jawaharlal"), "Nehru")
        XCTAssertEqual(spoken(source: "Cervantes", headword: "Cervantes, Miguel de"), "Cervantes")
        XCTAssertEqual(spoken(source: "crêpe", headword: "crêpe, crepe"), "crêpe, crepe")
        XCTAssertEqual(spoken(source: "naïve", headword: "naive, naïve"), "naive, naïve")
        XCTAssertEqual(spoken(source: "Jawaharlal", headword: "Nehru, Jawaharlal"), "Nehru, Jawaharlal")
        XCTAssertEqual(spoken(source: "Gandhi", headword: "Nehru, Jawaharlal"), "Gandhi")
    }

    func testExpectedBehaviourRedirectCardPinsAndSpeaksTheSelection() async throws {
        let model = CardSpeechTestSupport.model()
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        model.speech = speech
        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: " ordering ", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        model.systemEntry = .init(
            headword: "order", pronunciation: "BrE ˈɔːdə, AmE ˈɔrdər", body: "A. noun", hasCJK: false
        )
        model.pronunciationGroups = []

        XCTAssertTrue(model.systemEntryIsRedirect)
        let expected = WordCardHeadword(text: "ordering", pronunciation: "")
        XCTAssertEqual(model.pinnedHeadword, expected)
        XCTAssertEqual(model.spokenHeadword, "ordering")
        XCTAssertEqual(model.dictionaryTerm, "ordering")

        let headword = try XCTUnwrap(model.pinnedHeadword)
        let header = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
        let readings = try XCTUnwrap(header.readings)
        XCTAssertEqual(readings.headword, "ordering")
        XCTAssertEqual(readings.rows.flatMap(\.items), [
            ReadingItem(tag: .british, text: nil, button: ReadingButton(accent: .british)),
        ])

        model.aiState = .loading
        XCTAssertEqual(model.pinnedHeadword, expected)
        XCTAssertFalse(model.showsAIHeadword)

        model.aiEntry = .init(headword: "ordering", pronunciation: "/ˈɔːdərɪŋ/")
        model.aiState = .done
        XCTAssertEqual(model.pinnedHeadword, expected)
        XCTAssertFalse(model.showsAIHeadword)

        model.aiEntry = .init(headword: "order", pronunciation: "/ˈɔːdə/")
        XCTAssertTrue(model.showsAIHeadword)
    }

    func testExpectedBehaviourNonRedirectHeadwordVariantsKeepSystemHeadwordPinned() {
        let cases: [(source: String, headword: String, pronunciation: String)] = [
            ("Nehru", "Nehru, Jawaharlal", "ˈnɛːruː"),
            ("crepe", "crêpe, crepe", "BrE kreɪp, AmE kreɪp"),
            ("Numerical", "numerical", "BrE njuːˈmɛrɪkl"),
        ]
        for (source, headword, pronunciation) in cases {
            let model = CardSpeechTestSupport.model()
            model.beginCard(context: PanelRequestContext(
                cardID: UUID(), source: source, kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
            ))
            model.systemEntry = .init(
                headword: headword, pronunciation: pronunciation, body: "noun", hasCJK: false
            )
            XCTAssertFalse(model.systemEntryIsRedirect, "\(source) → \(headword)")
            XCTAssertEqual(
                model.pinnedHeadword,
                WordCardHeadword(text: headword, pronunciation: pronunciation),
                "\(source) → \(headword)"
            )
        }
    }

    func testExpectedBehaviourADictionaryMissCanBeReadAloudFromTheFirstFrame() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        // The card shows the selection with its speakers while the AI dictionary loads, while the on-device
        // translation streams, and after the AI dictionary failed: each time automatic reading reads it
        // with exactly the speaker the card draws.
        let states: [(String, (PanelModel) -> Void)] = [
            ("AI loading", { $0.aiState = .loading }),
            ("translation streaming", {
                $0.aiState = .loading
                $0.quickTranslation = QuickTranslation(
                    text: "格洛斯", label: SentenceTranslationPolicy.instantEngineLabel(for: .macOS), isFinished: false
                )
            }),
            ("AI failed", { $0.aiState = .failed }),
        ]
        for (name, show) in states {
            let model = CardSpeechTestSupport.model()
            model.speech = speech
            let card = UUID()
            model.beginCard(context: PanelRequestContext(
                cardID: card, source: " glosspop ", kind: .word, sourceLanguage: "auto", targetLanguage: "zh-Hans"
            ))
            model.pronunciationGroups = []
            show(model)

            let headword = try XCTUnwrap(model.pinnedHeadword, name)
            let header = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
            let readings = try XCTUnwrap(header.readings, name)
            XCTAssertEqual(readings.headword, "glosspop", name)
            let first = try XCTUnwrap(readings.rows.first, name)
            let button = try XCTUnwrap(first.items.compactMap(\.button).first, name)
            let drawn = HeadwordReadings.request(
                cardID: card, headword: readings.headword, language: readings.language,
                groups: readings.groups, group: first.group, button: button
            )
            XCTAssertEqual(
                model.autoPlayRequest(enabled: true, isAid: false, readingAccent: .british, lastAutoPlayedCardID: nil),
                drawn,
                name
            )
        }
    }

    func testEdgeCaseAutomaticWordReadingKeepsItsRules() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        func card(_ source: String, kind: InputKind = .word, language: String = "en") -> (PanelModel, UUID) {
            let model = CardSpeechTestSupport.model()
            model.speech = speech
            let card = UUID()
            model.beginCard(context: PanelRequestContext(
                cardID: card, source: source, kind: kind, sourceLanguage: language, targetLanguage: "zh-Hans"
            ))
            model.aiState = .loading
            model.pronunciationGroups = []
            return (model, card)
        }
        func request(_ model: PanelModel, enabled: Bool = true, isAid: Bool = false, last: UUID? = nil)
            -> CardSpeechRequest? {
            model.autoPlayRequest(enabled: enabled, isAid: isAid, readingAccent: .british, lastAutoPlayedCardID: last)
        }

        let (word, wordCard) = card("glosspop")
        XCTAssertNotNil(request(word))
        XCTAssertNil(request(word, enabled: false), "the user did not turn automatic reading on")
        XCTAssertNil(request(word, isAid: true), "demo and rendering aids never read by themselves")
        XCTAssertNil(request(word, last: wordCard), "once per card")
        _ = word.speechActions.beginManual(on: wordCard)
        XCTAssertNil(request(word), "never after the user started or stopped speech on the card")

        XCTAssertNil(request(card("give up", kind: .phrase).0), "phrases are not read by themselves")
        XCTAssertNil(request(card("会议", language: "zh-Hans").0), "only English words")

        let (waiting, _) = card("glosspop")
        waiting.pronunciationGroups = nil
        XCTAssertNil(request(waiting), "the readings are not known yet")

        let (message, _) = card("glosspop")
        message.aiState = .none
        XCTAssertNil(request(message), "a card that pins no headword draws no speaker")

        let silent = CardSpeechTestSupport.model()
        silent.speech = CardSpeechTestSupport.controller()
        silent.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "glosspop", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        silent.aiState = .loading
        silent.pronunciationGroups = []
        XCTAssertNil(request(silent), "the voice list has not arrived")
    }
}
