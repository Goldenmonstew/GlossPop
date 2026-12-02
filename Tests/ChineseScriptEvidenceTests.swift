import XCTest
@testable import GlossPop

final class ChineseScriptEvidenceTests: XCTestCase {
    // Strings whose characters are identical in both scripts; the recogniser still calls most of them
    // zh-Hant with 0.5–0.8 confidence.
    static let scriptNeutral = [
        "我今天不想去上班。", "你好", "人工智能", "我想你", "不要在意",
        "他昨天去了北京，明天回上海。", "大家好，我是小王。",
        // Rewritten by ICU, yet standard in both scripts.
        "公里", "皇后", "乾坤", "著名", "宿舍", "里程",
    ]
    static let simplified = ["今天天气很好，我想出去走走。", "这个方案的可行性还有待进一步研究。", "学习"]
    static let traditional = [
        "學習", "雖然雨在中午前停了，健行者們還是決定提早收隊。", "今天天氣很好",
        "學生宿舍", "這個方案的可行性還有待進一步研究。",
    ]

    // The classifier relies on these ICU transforms; pin their behaviour on the running OS.
    func testExpectedBehaviourIcuTransformsConvertSingleCharactersBetweenScripts() {
        XCTAssertEqual("學".applyingTransform(StringTransform("Hant-Hans"), reverse: false), "学")
        XCTAssertEqual("学".applyingTransform(StringTransform("Hans-Hant"), reverse: false), "學")
        XCTAssertEqual("你".applyingTransform(StringTransform("Hans-Hant"), reverse: false), "你")
        XCTAssertEqual("你".applyingTransform(StringTransform("Hant-Hans"), reverse: false), "你")
    }

    func testExpectedBehaviourScriptNeutralChineseHasNoScriptEvidence() {
        for text in Self.scriptNeutral {
            XCTAssertEqual(ChineseScriptEvidence.classify(text), .neutral, text)
        }
    }

    func testExpectedBehaviourSimplifiedAndTraditionalCharactersAreDecisive() {
        for text in Self.simplified {
            XCTAssertEqual(ChineseScriptEvidence.classify(text), .simplified, text)
        }
        for text in Self.traditional {
            XCTAssertEqual(ChineseScriptEvidence.classify(text), .traditional, text)
        }
    }

    func testExpectedBehaviourCharactersStandardInBothScriptsAreNotEvidence() {
        // 后 (queen) and 著 (author) are standard traditional and simplified characters respectively.
        XCTAssertEqual(ChineseScriptEvidence.classify("皇后"), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify("著名"), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify("皇后與國王"), .traditional)
    }

    func testExpectedBehaviourEveryCharacterStandardInBothScriptsCarriesNoEvidence() {
        // Forms that were once excluded by hand, plus characters that are also the simplified or
        // traditional form of a different character.
        let formerlyListed = "后干云于余征范几丑斗仆尸杰筑朴" + "著乾藉"
        let shared = "舍里面只台才松谷咸向采制表板布回伙家借克困了曲系涌游郁御愿岳折症志致朱注准俱"
        for character in formerlyListed + shared {
            XCTAssertEqual(ChineseScriptEvidence.classify(String(character)), .neutral, String(character))
        }
    }

    func testExpectedBehaviourCharactersMissingFromTheOtherScriptsFrequentSetStayDecisive() {
        // 冲 is absent from Big5 (Taiwan's standard forms are 沖 and 衝), so it points to simplified.
        XCTAssertEqual(ChineseScriptEvidence.classify("冲"), .simplified)
        // Level 2 of each set holds the other script's forms; they must remain evidence.
        XCTAssertEqual(ChineseScriptEvidence.classify("气"), .simplified)
        XCTAssertEqual(ChineseScriptEvidence.classify("万体机网"), .simplified)
        XCTAssertEqual(ChineseScriptEvidence.classify("後於"), .traditional)
    }

    func testExpectedBehaviourRestoredMainlandFormIsNotTraditionalEvidence() {
        // 瞭 is absent from GB 2312 but standard in both scripts again; other characters decide.
        XCTAssertEqual(ChineseScriptEvidence.classify("瞭"), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify("瞭望"), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify("瞭解"), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify("瞭望员在瞭望台"), .simplified)
        XCTAssertEqual(ChineseScriptEvidence.classify("我們還不太瞭解這個問題"), .traditional)
    }

    // The rule relies on these character-set facts; pin them on the running OS.
    func testExpectedBehaviourLegacyCharacterSetsSeparateFrequentFromRareForms() {
        XCTAssertTrue(ChineseScriptEvidence.isFrequentTraditional("舍"))
        XCTAssertTrue(ChineseScriptEvidence.isFrequentTraditional("后"))
        XCTAssertTrue(ChineseScriptEvidence.isFrequentTraditional("學"))
        XCTAssertFalse(ChineseScriptEvidence.isFrequentTraditional("学"))
        XCTAssertFalse(ChineseScriptEvidence.isFrequentTraditional("气"))   // Big5 level 2
        XCTAssertTrue(ChineseScriptEvidence.isFrequentSimplified("著"))
        XCTAssertTrue(ChineseScriptEvidence.isFrequentSimplified("学"))
        XCTAssertFalse(ChineseScriptEvidence.isFrequentSimplified("學"))
        XCTAssertFalse(ChineseScriptEvidence.isFrequentSimplified("後"))    // GB 2312 level 2
        XCTAssertFalse(ChineseScriptEvidence.isFrequentSimplified("A"))
    }

    func testExpectedBehaviourLongSelectionIsClassifiedQuickly() {
        let text = String(repeating: "這個方案的可行性還有待進一步研究學生宿舍", count: 201)
        XCTAssertGreaterThan(text.count, 4_000)
        let start = Date()
        XCTAssertEqual(ChineseScriptEvidence.classify(text), .traditional)
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.5)
    }

    func testExpectedBehaviourMixedScriptsFollowTheMajorityAndTiesAreNeutral() {
        XCTAssertEqual(ChineseScriptEvidence.classify("学习學"), .simplified)
        XCTAssertEqual(ChineseScriptEvidence.classify("學習学"), .traditional)
        XCTAssertEqual(ChineseScriptEvidence.classify("学學"), .neutral)
    }

    func testExpectedBehaviourNonChineseTextIsNeutral() {
        XCTAssertEqual(ChineseScriptEvidence.classify("Hello, world."), .neutral)
        XCTAssertEqual(ChineseScriptEvidence.classify(""), .neutral)
    }
}
