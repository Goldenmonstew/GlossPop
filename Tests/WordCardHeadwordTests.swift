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
        for state in [AIDictState.none, .loading, .failed] {
            model.aiState = state
            XCTAssertNil(model.pinnedHeadword)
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
}
