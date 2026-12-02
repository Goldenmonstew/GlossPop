import NaturalLanguage
import XCTest
@testable import GlossPop

final class InputClassifierTests: XCTestCase {
    func testSingleWordIsWord() {
        XCTAssertEqual(InputClassifier.classify("serendipity").kind, .word)
    }

    func testShortNounPhraseIsPhrase() {
        XCTAssertEqual(InputClassifier.classify("good morning").kind, .phrase)
    }

    func testSentenceWithPunctuationIsSentence() {
        XCTAssertEqual(InputClassifier.classify("The quick brown fox jumps over the lazy dog.").kind, .sentence)
    }

    func testClauseWithVerbIsSentence() {
        XCTAssertEqual(InputClassifier.classify("Although it was raining she walked").kind, .sentence)
    }

    func testSourceDetected() {
        XCTAssertEqual(InputClassifier.classify("The quick brown fox jumps.").source.languageCode?.identifier, "en")
    }

    func testCJKFullWidthQuestionIsSentence() {
        XCTAssertEqual(InputClassifier.classify("你今天过得怎么样？").kind, .sentence)
    }

    func testExpectedBehaviourScriptNeutralChineseIsNeverReportedAsTheOtherScript() {
        for text in ChineseScriptEvidenceTests.scriptNeutral {
            let simplifiedUser = InputClassifier.classify(text, first: "zh-Hans", second: "en")
            XCTAssertEqual(simplifiedUser.sourceCode, "zh", text)
            XCTAssertEqual(
                TargetLanguage.resolve(source: simplifiedUser.source, first: "zh-Hans", second: "en"),
                Locale.Language(identifier: "en"),
                text
            )
            XCTAssertEqual(InputClassifier.classify(text, first: "zh-Hant", second: "en").sourceCode, "zh-TW", text)
        }
    }

    func testExpectedBehaviourDecisiveChineseScriptOverridesTheUsersScript() {
        XCTAssertEqual(InputClassifier.classify("學習", first: "zh-Hans", second: "en").sourceCode, "zh-TW")
        XCTAssertEqual(
            InputClassifier.classify("这个方案的可行性还有待进一步研究。", first: "zh-Hant", second: "en").sourceCode,
            "zh"
        )
    }

    func testExpectedBehaviourChineseConfidenceCombinesBothScripts() {
        let hypotheses: [NLLanguage: Double] = [.traditionalChinese: 0.49, .simplifiedChinese: 0.45, .japanese: 0.06]
        XCTAssertEqual(InputClassifier.confidence(of: .traditionalChinese, in: hypotheses), 0.94, accuracy: 1e-9)
        XCTAssertEqual(InputClassifier.confidence(of: .japanese, in: hypotheses), 0.06, accuracy: 1e-9)
    }

    // S/V/O is hidden for paragraphs: one sentence is NOT multi, two or more IS.
    func testSingleSentenceIsNotMultiSentence() {
        XCTAssertFalse(InputClassifier.isMultiSentence("The quick brown fox jumps over the lazy dog."))
    }

    func testTwoSentencesAreMultiSentence() {
        XCTAssertTrue(InputClassifier.isMultiSentence("We introduce a benchmark. It evaluates models on hard tasks."))
    }

    func testCJKMultipleSentencesAreMultiSentence() {
        XCTAssertTrue(InputClassifier.isMultiSentence("我们提出了一个基准。它用于评估模型。"))
    }
}
