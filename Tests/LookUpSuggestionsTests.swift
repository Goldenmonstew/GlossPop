import XCTest
@testable import GlossPop

@MainActor
private final class FakeSuggestionSource: LookUpSuggestionSource {
    var completions: [String: [String]] = [:]
    var corrections: [String: [String]] = [:]     // keyed "language:word"
    var correctWords: Set<String> = []            // likewise
    var headwords: [String] = []
    func completions(of prefix: String, language: String) -> [String] { completions["\(language):\(prefix)"] ?? [] }
    func corrections(of word: String, language: String) -> [String]? {
        correctWords.contains("\(language):\(word)") ? nil : corrections["\(language):\(word)"] ?? []
    }
    func headwords(startingWith prefix: String) -> [String] { headwords }
}

@MainActor
final class LookUpSuggestionsTests: XCTestCase {
    private func texts(_ query: String, _ source: FakeSuggestionSource, languages: [String] = ["en"]) -> [String] {
        LookUpSuggestions.suggestions(for: query, languages: languages, source: source).map(\.text)
    }

    func testCommonWordsComeFirstAndLeaveRoomForPhrases() {
        let source = FakeSuggestionSource()
        source.completions = ["en:give": ["given", "gives", "giver", "giveaway", "giveaways", "givers", "giveback", "give's"]]
        source.headwords = ["give", "give up", "Given", "give in", "give way"]
        XCTAssertEqual(texts("give", source), ["given", "gives", "giver", "giveaway", "giveaways", "givers", "give up", "give in"])
    }

    func testChineseCompletesFromTheDictionaryAfterOneCharacter() {
        let source = FakeSuggestionSource()
        source.headwords = ["尴", "尴尬", "尴尬"]
        XCTAssertEqual(texts("尴", source), ["尴尬"])
        source.headwords = ["人工影响天气", "人工引产", "人工湖"]
        XCTAssertEqual(texts("人工", source), ["人工湖", "人工引产", "人工影响天气"])
        source.headwords = ["a", "ab"]
        XCTAssertEqual(texts("a", source), [])
    }

    func testMisspeltWordIsCorrectedOnlyWhenNothingCompletesIt() {
        let source = FakeSuggestionSource()
        source.corrections = ["en:recieve": ["receive", "relieve"]]
        let found = LookUpSuggestions.suggestions(for: "recieve", languages: ["en"], source: source)
        XCTAssertEqual(found, [
            LookUpSuggestion(text: "receive", kind: .correction), LookUpSuggestion(text: "relieve", kind: .correction),
        ])
        source.headwords = ["recieved wisdom"]
        XCTAssertEqual(texts("recieve", source), ["recieved wisdom"])
    }

    func testWordRightInEitherLanguageIsNotCorrected() {
        let source = FakeSuggestionSource()
        source.corrections = ["en:bonjour": ["bonhomie"]]
        source.correctWords = ["fr:bonjour"]
        XCTAssertEqual(texts("bonjour", source, languages: ["en", "fr"]), [])
    }

    func testSentencesGetNoSuggestions() {
        let source = FakeSuggestionSource()
        source.headwords = ["anything"]
        XCTAssertEqual(texts(String(repeating: "any ", count: 10), source), [])
        XCTAssertEqual(texts("any\nthing", source), [])
    }

    func testRecentsPutThisSessionFirstAndSkipPassages() {
        let recents = LookUpSuggestions.recents(
            typed: ["尴尬", "Awkward"], history: ["awkward", "two\nlines", String(repeating: "x", count: 81), "serene"]
        )
        XCTAssertEqual(recents.map(\.text), ["尴尬", "Awkward", "serene"])
        XCTAssertTrue(recents.allSatisfy { $0.kind == .recent })
    }

    func testSpellingLanguagesLeaveOutChineseAndJapanese() {
        XCTAssertEqual(LookUpSuggestions.spellingLanguages(first: "zh-Hans", second: "en"), ["en"])
        XCTAssertEqual(LookUpSuggestions.spellingLanguages(first: "fr", second: "en"), ["en", "fr"])
        XCTAssertEqual(LookUpSuggestions.spellingLanguages(first: "ja", second: "zh-Hans"), [])
    }

    func testArrowSelectionStopsAtBothEnds() {
        let model = LookUpModel()
        model.moveSelection(by: 1)
        XCTAssertNil(model.selection)
        model.show(["a", "b"].map { LookUpSuggestion(text: $0, kind: .completion) })
        model.moveSelection(by: 1)
        XCTAssertEqual(model.selectedText, "a")
        model.moveSelection(by: 1)
        model.moveSelection(by: 1)
        XCTAssertEqual(model.selectedText, "b")
        model.moveSelection(by: -1)
        model.moveSelection(by: -1)
        XCTAssertNil(model.selectedText)
    }

    func testChoosingASuggestionLooksItUpAndClosesTheList() {
        let controller = LookUpPanelController()
        var looked: [String] = []
        controller.input.onSubmit = { looked.append($0) }
        controller.input.model.text = "awk"
        controller.input.model.show([LookUpSuggestion(text: "awkward", kind: .completion)])
        controller.input.submit()
        controller.input.model.show([LookUpSuggestion(text: "awkwardly", kind: .completion)])
        controller.input.model.moveSelection(by: 1)
        controller.input.submit()
        XCTAssertEqual(looked, ["awk", "awkwardly"])
        XCTAssertEqual(controller.input.model.text, "awkwardly")
        XCTAssertTrue(controller.input.model.suggestions.isEmpty)
    }

    func testTheSidebarListsPassagesTooAndMoreOfThem() {
        let history = (1...30).map { "word \($0)" } + ["two\nlines", "WORD 1"]
        let listed = LookUpSuggestions.sidebarRecents(typed: ["word 3", "new"], history: history).map(\.text)
        XCTAssertEqual(listed.prefix(3), ["word 3", "new", "word 1"])
        XCTAssertEqual(listed.last, "two\nlines")
        XCTAssertEqual(listed.count, 32)
    }

    func testPinyinIsDroppedFromHeadwords() {
        XCTAssertEqual(DictionaryRecords.withoutPinyin("尴尬  gāngà"), "尴尬")
        XCTAssertEqual(DictionaryRecords.withoutPinyin("give up"), "give up")
    }

    /// Uses this Mac's checkers, which every macOS installation has for English.
    func testSystemCompletesAndCorrectsEnglish() {
        let source = SystemSuggestionSource()
        XCTAssertTrue(source.completions(of: "embarr", language: "en").contains("embarrassed"))
        XCTAssertEqual(source.corrections(of: "recieve", language: "en")?.first, "receive")
        XCTAssertNil(source.corrections(of: "receive", language: "en"))
    }
}
