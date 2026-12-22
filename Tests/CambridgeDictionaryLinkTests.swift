import XCTest
@testable import GlossPop

@MainActor
final class CambridgeDictionaryLinkTests: XCTestCase {
    func testExpectedBehaviourTheSearchURLOpensTheReadersDictionary() throws {
        XCTAssertEqual(
            CambridgeDictionaryLink.url(term: "serendipity", readerLanguage: "zh-Hans")?.absoluteString,
            "https://dictionary.cambridge.org/search/direct/?datasetsearch=english-chinese-simplified&q=serendipity"
        )
        let english = try XCTUnwrap(CambridgeDictionaryLink.url(term: "serendipity", readerLanguage: "en"))
        XCTAssertTrue(english.absoluteString.contains("datasetsearch=english&"))
    }

    func testExpectedBehaviourTermsArePercentEncodedAsOneQueryValue() throws {
        let cases = [
            ("call it a day", "&q=call%20it%20a%20day"),
            ("rock ’n’ roll", "&q=rock%20%27n%27%20roll"),
            ("R&D", "&q=R%26D"),
            ("C++", "&q=C%2B%2B"),
            ("café", "&q=caf%C3%A9"),
            ("  “serendipity,”  ", "&q=serendipity"),
        ]
        for (input, suffix) in cases {
            let url = try XCTUnwrap(CambridgeDictionaryLink.url(term: input, readerLanguage: "en"), input)
            XCTAssertTrue(url.absoluteString.hasSuffix(suffix), "\(input) → \(url.absoluteString)")
            let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems, input)
            XCTAssertEqual(items.map(\.name), ["datasetsearch", "q"], input)
            XCTAssertEqual(items[1].value, CambridgeDictionaryLink.term(input), input)
        }
    }

    func testEdgeCaseQuotationMarksAroundASelectionAreNotSearchedFor() {
        let cases = [
            ("\u{2018}call it a day\u{2019}", "call it a day"),
            ("'give up'", "give up"),
            ("\u{2018}give up,\u{2019}", "give up"),
            ("\u{2018}give up\u{2019},", "give up"),
            ("\u{2018}serendipity\u{2019}.", "serendipity"),
            ("(\u{2018}call it a day\u{2019})", "call it a day"),
            ("'give up',", "give up"),
            ("''give up''", "give up"),
            ("\u{2018}don\u{2019}t\u{2019}", "don't"),
            ("'give up\u{2019}", "give up"),
            ("\u{2018}'give up'", "give up"),
            ("\u{2019}n\u{2019}", "n"),
            ("'cause", "'cause"),
            ("  \u{201C}serendipity\u{201D}  ", "serendipity"),
            ("students\u{2019}", "students'"),
            ("\u{2019}tis", "'tis"),
            ("rock \u{2019}n\u{2019} roll", "rock 'n' roll"),
            ("well-being", "well-being"),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(CambridgeDictionaryLink.term(input), expected, input)
            // The link is built from the card's term again, so a term must come out unchanged.
            XCTAssertEqual(CambridgeDictionaryLink.term(expected), expected, input)
        }
        for empty in ["\u{2018}\u{2019}", "''", "(\u{2018}\u{2019})", "\u{2019}\u{2019}", "'\u{2019}"] {
            XCTAssertNil(CambridgeDictionaryLink.term(empty), empty)
        }
    }

    func testEdgeCaseEmptyOrOverlongTermsGetNoLink() {
        for raw in ["", "   ", "“”", String(repeating: "a", count: 101)] {
            XCTAssertNil(CambridgeDictionaryLink.term(raw), raw)
            XCTAssertNil(CambridgeDictionaryLink.url(term: raw, readerLanguage: "en"), raw)
        }
        let boundary = String(repeating: "a", count: 100)
        XCTAssertEqual(CambridgeDictionaryLink.term(boundary), boundary)
        XCTAssertNotNil(CambridgeDictionaryLink.url(term: boundary, readerLanguage: "en"))
    }

    func testExpectedBehaviourDatasetFollowsTheReadersLanguage() {
        let cases = [
            ("zh-Hans", "english-chinese-simplified"),
            ("zh", "english-chinese-simplified"),
            ("zh-Hant", "english-chinese-traditional"),
            ("zh-TW", "english-chinese-traditional"),
            ("zh-HK", "english-chinese-traditional"),
            ("ja", "english-japanese"),
            ("ko", "english-korean"),
            ("fr", "english-french"),
            ("de", "english-german"),
            ("es", "english-spanish"),
            ("ru", "english-russian"),
            ("pt", "english-portuguese"),
            ("pt-BR", "english-portuguese"),
            ("it", "english-italian"),
            ("en", "english"),
            ("nl", "english"),
            ("auto", "english"),
        ]
        for (reader, expected) in cases {
            XCTAssertEqual(CambridgeDictionaryLink.dataset(for: reader), expected, reader)
        }
    }

    func testExpectedBehaviourTheReaderLanguageIsWhereEnglishWordsAreTranslated() {
        let cases = [
            ("en", "zh-Hans", "zh-Hans"),
            ("zh-Hans", "en", "zh-Hans"),
            ("zh-Hant", "en", "zh-Hant"),
            ("ja", "en", "ja"),
            ("en", "fr", "fr"),
            ("fr", "en", "fr"),
        ]
        for (first, second, expected) in cases {
            XCTAssertEqual(
                CambridgeDictionaryLink.readerLanguage(first: first, second: second),
                expected,
                "\(first) / \(second)"
            )
        }
    }

    func testExpectedBehaviourEnglishOrPlainLatinSelectionsCanBeLookedUp() {
        let accepted = [
            ("Merriam", "pt"),
            ("serendipity", "en"),
            ("café", "en"),
            ("R&D", "en"),
            ("look up", "auto"),
            ("R&D", "auto"),
            ("AT&T", "auto"),
            ("B&B", "auto"),
        ]
        for (term, language) in accepted {
            XCTAssertTrue(CambridgeDictionaryLink.looksEnglish(term, sourceLanguage: language), "\(term) (\(language))")
        }
        let rejected = [
            ("&", "auto"),
            ("a&1", "auto"),
            ("café", "auto"),
            ("café", "es"),
            ("会议", "zh-Hans"),
            ("会议", "auto"),
        ]
        for (term, language) in rejected {
            XCTAssertFalse(CambridgeDictionaryLink.looksEnglish(term, sourceLanguage: language), "\(term) (\(language))")
        }
    }

    func testExpectedBehaviourShortVerbPhrasesReadLikePhrases() {
        for phrase in ["give up", " call it a day ", "look forward to"] {
            XCTAssertTrue(CambridgeDictionaryLink.isPhraseLike(phrase), phrase)
        }
        for sentence in [
            "Please record the meeting.",
            "Please record the meeting today",
            "Stop. Go",
            "wait; go",
            "",
        ] {
            XCTAssertFalse(CambridgeDictionaryLink.isPhraseLike(sentence), sentence)
        }
    }

    func testExpectedBehaviourWordAndPhraseCardsLinkTheShownHeadword() {
        let model = CardSpeechTestSupport.model()
        let card = UUID()
        let context = PanelRequestContext(
            cardID: card, source: " recorded ", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.beginCard(context: context)
        XCTAssertEqual(model.dictionaryTerm, "recorded")

        model.aiState = .loading
        XCTAssertEqual(model.dictionaryTerm, "recorded")

        model.aiEntry = .init(headword: "record", pronunciation: "/rɪˈkɔːd/")
        model.aiState = .done
        XCTAssertEqual(model.dictionaryTerm, "record")

        model.systemEntry = .init(headword: "recorded", pronunciation: "/rɪˈkɔːdɪd/", body: "verb", hasCJK: false)
        XCTAssertEqual(model.dictionaryTerm, "recorded")

        model.beginCard(context: context)
        model.instant = "“recorded” isn't in the system dictionary."
        XCTAssertEqual(model.dictionaryTerm, "recorded")
        XCTAssertEqual(model.passageRequest?.id, .passage(card: card, side: .source))

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "Merriam", kind: .word, sourceLanguage: "pt", targetLanguage: "en"
        ))
        XCTAssertEqual(model.dictionaryTerm, "Merriam")

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "however,", kind: .word, sourceLanguage: "auto", targetLanguage: "zh-Hans"
        ))
        XCTAssertEqual(model.dictionaryTerm, "however")

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "cafe", kind: .word, sourceLanguage: "auto", targetLanguage: "zh-Hans"
        ))
        model.aiEntry = .init(headword: "café", pronunciation: "/ˈkæfeɪ/")
        model.aiState = .done
        XCTAssertEqual(model.dictionaryTerm, "café")

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "substantial intellectual contribution", kind: .phrase,
            sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        XCTAssertEqual(model.dictionaryTerm, "substantial intellectual contribution")

        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "give up", kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        XCTAssertEqual(model.dictionaryTerm, "give up")
    }

    func testEdgeCaseSentencesOtherScriptsAndMessageCardsHaveNoTerm() {
        let model = CardSpeechTestSupport.model()
        let cases: [(String, InputKind, String, String)] = [
            ("Please record the meeting.", .sentence, "en", "zh-Hans"),
            ("Please record the meeting today", .sentence, "en", "zh-Hans"),
            ("会议", .word, "zh-Hans", "en"),
            ("café", .word, "auto", "zh-Hans"),
        ]
        for (source, kind, src, tgt) in cases {
            model.beginCard(context: PanelRequestContext(
                cardID: UUID(), source: source, kind: kind, sourceLanguage: src, targetLanguage: tgt
            ))
            XCTAssertNil(model.dictionaryTerm, source)
        }
        model.beginCard(context: nil)
        XCTAssertNil(model.dictionaryTerm)
    }

    func testExpectedBehaviourUndetectedAccentedWordWithEnglishReadingsGetsALink() {
        let model = CardSpeechTestSupport.model()
        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "naïve", kind: .word, sourceLanguage: "auto", targetLanguage: "zh-Hans",
            likelySourceLanguage: "en"
        ))
        model.systemEntry = .init(headword: "naive, naïve", pronunciation: "nʌɪˈiːv", body: "adjective", hasCJK: false)
        XCTAssertNil(model.dictionaryTerm)

        model.pronunciationGroups = []
        XCTAssertNil(model.dictionaryTerm)

        model.pronunciationGroups = [
            PronunciationGroup(label: "", variants: [.init(accent: .british, ipa: "nʌɪˈiːv")]),
        ]
        XCTAssertEqual(model.dictionaryTerm, "naive, naïve")
    }
}
