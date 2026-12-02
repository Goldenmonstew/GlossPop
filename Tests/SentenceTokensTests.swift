import Foundation
import NaturalLanguage
import XCTest
@testable import GlossPop

final class SentenceTokensTests: XCTestCase {
    func testEnglishRunsKeepQuotesPunctuationEmojiAndLineBreaks() throws {
        let source = "  “Hello,” she said. 👩🏽‍💻\n42!\t"
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "en"))

        XCTAssertEqual(runs.map(\.text), ["  “", "Hello", ",” ", "she", " ", "said", ". 👩🏽‍💻\n", "42", "!\t"])
        XCTAssertEqual(runs.map(\.kind), [.separator, .word, .separator, .word, .separator, .word, .separator, .word, .separator])
        assertReconstruction(of: source, from: runs)
    }

    func testChineseAndJapaneseSegmentWordsWithoutSpaces() throws {
        let examples = [
            ("困死啦睡觉去了。", "zh-Hans"),
            ("我想睡覺。", "zh-Hant"),
            ("我想睡覺。", "zh-TW"),
            ("東京で寿司を食べます。", "ja"),
        ]

        for (source, language) in examples {
            let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: language), language)
            let words = runs.filter { $0.kind == .word }.map(\.text)
            XCTAssertGreaterThan(words.count, 1, language)
            XCTAssertTrue(words.contains { $0.count > 1 }, language)
            XCTAssertEqual(words.joined(), String(source.dropLast()), language)
            XCTAssertEqual(runs.last?.kind, .separator, language)
            XCTAssertEqual(runs.last?.text, "。", language)
            assertReconstruction(of: source, from: runs)
        }
    }

    func testMixedScriptsAndDecomposedLettersKeepTheirOriginalText() throws {
        let source = "Cafe\u{301} 日本語 👋\n한국어"
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "ja"))

        XCTAssertEqual(runs.filter { $0.kind == .word }.map(\.text).joined(), "Cafe\u{301}日本語한국어")
        XCTAssertEqual(runs.filter { $0.kind == .separator }.map(\.text), [" ", " 👋\n"])
        assertReconstruction(of: source, from: runs)
    }

    func testDigitsOutsideASCIICountAsWords() throws {
        let source = "٤٢"
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "ar"))

        XCTAssertEqual(runs, [SentenceRun(kind: .word, text: source, range: source.startIndex..<source.endIndex)])
    }

    func testContractionsAndHyphenatedWordsKeepTokenizerBoundaries() throws {
        let source = "don't well-known"
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = source
        tokenizer.setLanguage(.english)
        let expected = tokenizer.tokens(for: source.startIndex..<source.endIndex).filter { range in
            source[range].contains { $0.isLetter }
        }
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "en"))

        XCTAssertEqual(runs.filter { $0.kind == .word }.map(\.range), expected)
        assertReconstruction(of: source, from: runs)
    }

    func testContentLanguageCodesResolveForNaturalLanguage() {
        XCTAssertEqual(SentenceLanguage.resolve("en"), .english)
        XCTAssertEqual(SentenceLanguage.resolve("fr"), .french)
        XCTAssertEqual(SentenceLanguage.resolve("ko"), .korean)
        XCTAssertEqual(SentenceLanguage.resolve("ja"), .japanese)
        XCTAssertEqual(SentenceLanguage.resolve("zh"), .simplifiedChinese)
        XCTAssertEqual(SentenceLanguage.resolve("zh-Hans"), .simplifiedChinese)
        XCTAssertEqual(SentenceLanguage.resolve("zh-Hant"), .traditionalChinese)
        XCTAssertEqual(SentenceLanguage.resolve("zh-TW"), .traditionalChinese)
        XCTAssertNil(SentenceLanguage.resolve("und"))
    }

    func testEmptyAndSeparatorOnlySourcesHaveNoRuns() {
        XCTAssertNil(SentenceTokens.runs(of: "", language: "en"))
        XCTAssertNil(SentenceTokens.runs(of: " \t\n", language: "en"))
        XCTAssertNil(SentenceTokens.runs(of: "“...!” 🧑‍🚀 +\n", language: "en"))
    }

    func testWordLimitAcceptsTheLimitAndRejectsOneMore() throws {
        let atLimit = "👋 " + String(repeating: "word ", count: 240)
        let overLimit = atLimit + "word"

        XCTAssertEqual(SentenceTokens.maxWords, 240)
        let runs = try XCTUnwrap(SentenceTokens.runs(of: atLimit, language: "en"))
        XCTAssertEqual(runs.filter { $0.kind == .word }.count, 240)
        XCTAssertNil(SentenceTokens.runs(of: overLimit, language: "en"))
        XCTAssertNotNil(SentenceTokens.runs(of: "one, two!", language: "en", maxWords: 2))
        XCTAssertNil(SentenceTokens.runs(of: "one, two!", language: "en", maxWords: 1))
        XCTAssertNil(SentenceTokens.runs(of: "one", language: "en", maxWords: 0))
    }

    func testSpokenRangePicksTheFirstOverlappingWordRun() throws {
        let source = " Alpha, beta! "
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "en"))
        let insideWord = try XCTUnwrap(source.range(of: "eta"))
        let acrossWords = try XCTUnwrap(source.range(of: "ha, be"))
        let separator = try XCTUnwrap(source.range(of: ", "))
        let leadingSpace = source.startIndex..<source.index(after: source.startIndex)
        let trailingSpace = source.index(before: source.endIndex)..<source.endIndex

        XCTAssertEqual(SentenceTokens.wordIndex(spoken: insideWord, in: runs), 3)
        XCTAssertEqual(SentenceTokens.wordIndex(spoken: acrossWords, in: runs), 1)
        XCTAssertNil(SentenceTokens.wordIndex(spoken: separator, in: runs))
        XCTAssertNil(SentenceTokens.wordIndex(spoken: leadingSpace, in: runs))
        XCTAssertNil(SentenceTokens.wordIndex(spoken: trailingSpace, in: runs))
        XCTAssertNil(SentenceTokens.wordIndex(spoken: insideWord.lowerBound..<insideWord.lowerBound, in: runs))
    }

    func testSpokenRangesAtTheEndsFindTheFirstAndLastWords() throws {
        let source = "Alpha beta"
        let runs = try XCTUnwrap(SentenceTokens.runs(of: source, language: "en"))
        let firstCharacter = source.startIndex..<source.index(after: source.startIndex)
        let lastCharacter = source.index(before: source.endIndex)..<source.endIndex

        XCTAssertEqual(SentenceTokens.wordIndex(spoken: firstCharacter, in: runs), 0)
        XCTAssertEqual(SentenceTokens.wordIndex(spoken: lastCharacter, in: runs), 2)
        XCTAssertNil(SentenceTokens.wordIndex(spoken: source.startIndex..<source.startIndex, in: runs))
        XCTAssertNil(SentenceTokens.wordIndex(spoken: source.endIndex..<source.endIndex, in: runs))
    }

    private func assertReconstruction(
        of source: String,
        from runs: [SentenceRun],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(Array(runs.map(\.text).joined().utf8), Array(source.utf8), file: file, line: line)
        var start = source.startIndex
        for run in runs {
            XCTAssertEqual(run.range.lowerBound, start, file: file, line: line)
            XCTAssertFalse(run.range.isEmpty, file: file, line: line)
            XCTAssertEqual(String(source[run.range]), run.text, file: file, line: line)
            start = run.range.upperBound
        }
        XCTAssertEqual(start, source.endIndex, file: file, line: line)
    }
}
