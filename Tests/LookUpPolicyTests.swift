import XCTest
@testable import GlossPop

final class LookUpPolicyTests: XCTestCase {
    private func isOwn(_ source: String, first: String = "zh-Hans", second: String = "en") -> Bool {
        LookUpPolicy.isOwnLanguage(Locale.Language(identifier: source), first: first, second: second)
    }

    func testBlankTextIsNotLookedUp() {
        XCTAssertNil(LookUpPolicy.query(" \n\t "))
        XCTAssertEqual(LookUpPolicy.query("  尴尬 \n"), "尴尬")
    }

    func testOwnLanguageIsTheFirstLanguageInEitherDirection() {
        XCTAssertTrue(isOwn("zh-Hans"))
        XCTAssertTrue(isOwn("zh-Hant"), "Chinese in the other script is still the reader's own language")
        XCTAssertFalse(isOwn("en"))
        XCTAssertFalse(isOwn("fr"), "a third language is translated into the first one")
        XCTAssertTrue(isOwn("en", first: "en", second: "fr"))
        XCTAssertFalse(isOwn("en", first: "en", second: "en"))
        XCTAssertFalse(isOwn("zh-Hant", first: "zh-Hans", second: "zh-Hant"))
    }

    func testOwnLanguageDoesNotDependOnTheOrderInSettings() {
        func pair(_ first: String, _ second: String, _ preferred: [String]) -> [String] {
            let languages = TargetLanguage.ownAndOther(first: first, second: second, preferred: preferred)
            return [languages.own, languages.other]
        }
        let chineseReader = ["en-GB", "zh-Hans-GB"]
        XCTAssertEqual(pair("en", "zh-Hans", chineseReader), ["zh-Hans", "en"])
        XCTAssertEqual(pair("zh-Hans", "en", chineseReader), ["zh-Hans", "en"])
        XCTAssertEqual(pair("en", "fr", ["en-GB"]), ["en", "fr"])
        XCTAssertEqual(pair("fr", "en", ["en-GB"]), ["en", "fr"])
        XCTAssertEqual(pair("ja", "ko", ["en-GB"]), ["ja", "ko"], "neither is the system's: the first one")
    }

    func testWordsAndForeignTextKeepTheirKind() {
        let cases: [(InputKind, Bool)] = [(.word, true), (.word, false), (.phrase, false), (.sentence, false)]
        for (kind, own) in cases {
            XCTAssertEqual(
                LookUpPolicy.route(kind: kind, text: "text", isOwnLanguage: own, isInSystemDictionary: { false }),
                LookUpPolicy.Route(kind: kind, asksForWordings: false)
            )
        }
    }

    func testOwnPhraseGoesToTheDictionaryOnlyWhenItHasAnEntry() {
        XCTAssertEqual(
            LookUpPolicy.route(kind: .phrase, text: "人工智能", isOwnLanguage: true, isInSystemDictionary: { true }),
            LookUpPolicy.Route(kind: .phrase, asksForWordings: false)
        )
        XCTAssertEqual(
            LookUpPolicy.route(kind: .phrase, text: "请勿停车", isOwnLanguage: true, isInSystemDictionary: { false }),
            LookUpPolicy.Route(kind: .sentence, asksForWordings: true)
        )
    }

    func testOnlyASingleSentenceAsksForWordings() {
        func route(_ text: String) -> LookUpPolicy.Route {
            LookUpPolicy.route(kind: .sentence, text: text, isOwnLanguage: true, isInSystemDictionary: { true })
        }
        XCTAssertEqual(route("我想预约明天下午。"), LookUpPolicy.Route(kind: .sentence, asksForWordings: true))
        XCTAssertEqual(route("我想预约明天下午。请问还有空位吗？"), LookUpPolicy.Route(kind: .sentence, asksForWordings: false))
    }

    func testWordingsDropBlanksRepeatsAndTheShownTranslation() {
        let wordings = ["Can I come in tomorrow?", "I'd like to book.", "i'd like to book", " "].map { Wording(text: $0) }
        XCTAssertEqual(
            LookUpPolicy.wordings(wordings, besides: "Can I come in tomorrow").map(\.text), ["I'd like to book."]
        )
    }

    func testExpressionPromptNamesBothLanguages() {
        let prompt = StructuredPrompt.user(
            kind: .expression, source: "我有点累了", firstLanguage: "en", secondLanguage: "zh-Hans"
        )
        XCTAssertTrue(prompt.contains("Write \"text\" in English."))
        XCTAssertTrue(prompt.contains("in Simplified Chinese"))
        XCTAssertTrue(prompt.hasSuffix("Sentence: 我有点累了"))
    }

    func testComparisonPromptAsksForExamplesInTheOtherLanguage() throws {
        let prompt = StructuredPrompt.user(
            kind: .comparison, source: "尴尬", firstLanguage: "en", secondLanguage: "zh-Hans"
        )
        XCTAssertTrue(prompt.contains("\"example\":\"(in English)\""))
        XCTAssertTrue(prompt.contains("\"usage\":\"(in Simplified Chinese)\""))
        XCTAssertTrue(prompt.hasSuffix("Term: 尴尬"))
        let json = try XCTUnwrap(StructuredJSON.object(from: #"{"alternatives":[{"text":"awkward","example":"An awkward silence."}]}"#))
        XCTAssertEqual(StructuredJSON.sentence(from: json).alternatives, [Wording(text: "awkward", example: "An awkward silence.")])
    }

    @MainActor func testANewCardDropsTheComparison() {
        let model = PanelModel()
        model.comparison = SentenceAnalysis(alternatives: [Wording(text: "awkward")])
        model.comparisonState = .done
        model.beginCard(context: nil)
        XCTAssertNil(model.comparison)
        XCTAssertEqual(model.comparisonState, .none)
    }

    func testParsedWordingsMakeAnAnalysisWorthShowing() throws {
        let json = try XCTUnwrap(StructuredJSON.object(from: """
        {"alternatives":[{"text":" I'm beat. ","register":"口语","usage":"朋友之间"},{"text":""},{"register":"正式"}],"notes":[]}
        """))
        let analysis = StructuredJSON.sentence(from: json)
        XCTAssertEqual(analysis.alternatives, [Wording(text: "I'm beat.", register: "口语", usage: "朋友之间")])
        XCTAssertFalse(analysis.isEmpty)
        XCTAssertTrue(StructuredJSON.sentence(from: ["alternatives": [[String: Any]]()]).isEmpty)
    }

    @MainActor func testCardHangsBelowTheLookUpWindow() {
        let origin = TranslatePanelController.origin(
            below: NSRect(x: 100, y: 700, width: 360, height: 48), size: NSSize(width: 360, height: 200)
        )
        XCTAssertEqual(origin, NSPoint(x: 100, y: 492))
    }

    @MainActor func testCopyingAWordingCopiesThatWordingAndConfirmsOnlyIt() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let card = UUID()
        func perform(_ event: ResultCardEvent) throws -> PanelResultActionOutcome {
            try PanelResultActionPerformer.perform(
                event, currentCardID: card, currentCopyText: "main", currentVocabularyDraft: nil,
                vocabularyStore: .transient(), pasteboard: pasteboard
            )
        }
        XCTAssertEqual(try perform(.copyWording(cardID: UUID(), text: "stale")), .ignored)
        XCTAssertEqual(try perform(.copyWording(cardID: card, text: "other")), .copied)
        XCTAssertEqual(pasteboard.string(forType: .string), "other")

        let model = PanelModel()
        model.applyResultActionOutcome(.copied, wording: "other")
        XCTAssertEqual(model.copiedWording, "other")
        model.applyResultActionOutcome(.copied)
        XCTAssertNil(model.copiedWording)
    }
}

final class HotKeyBindingTests: XCTestCase {
    func testEachActionHasItsOwnChordAndTheOldKeysStillCount() throws {
        let name = "HotKeyBindingTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let translate = HotKeyBinding(action: .translateSelection, defaults: defaults)
        let lookUp = HotKeyBinding(action: .lookUp, defaults: defaults)
        XCTAssertEqual(translate.displayString, "⌃⌘T")
        XCTAssertEqual(lookUp.displayString, "⌃⌘L")
        XCTAssertEqual(HotKeyBinding(action: .readScreen, defaults: defaults).displayString, "⌃⌘X")

        // The keys earlier versions wrote.
        defaults.set(7, forKey: "hotkey.keyCode")
        defaults.set(2048, forKey: "hotkey.modifiers")
        defaults.set("X", forKey: "hotkey.displayKey")
        XCTAssertEqual(translate.displayString, "⌥X")
        XCTAssertEqual(lookUp.displayString, "⌃⌘L")

        let chord = KeyChord.Candidate(keyCode: 2, modifiers: 2048, displayKey: "D")
        lookUp.save(chord)
        XCTAssertTrue(lookUp.matches(chord))
        XCTAssertFalse(translate.matches(chord))
        XCTAssertEqual(translate.displayString, "⌥X")
    }
}
