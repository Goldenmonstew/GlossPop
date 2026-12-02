import XCTest
@testable import GlossPop

final class TargetLanguageTests: XCTestCase {
    private func lang(_ id: String) -> Locale.Language { Locale.Language(identifier: id) }

    func testChineseScriptDifferenceIsAValidConversion() {
        // zh-Hans → zh-Hant must NOT be treated as "same language".
        XCTAssertFalse(TargetLanguage.sameLanguage(lang("zh-Hans"), lang("zh-Hant")))
        XCTAssertFalse(TargetLanguage.sameLanguage(lang("zh-Hant"), lang("zh-Hans")))
    }

    func testSameScriptChineseIsSame() {
        XCTAssertTrue(TargetLanguage.sameLanguage(lang("zh-Hans"), lang("zh-Hans")))
    }

    func testDifferentBaseLanguagesDiffer() {
        XCTAssertFalse(TargetLanguage.sameLanguage(lang("en"), lang("fr")))
        XCTAssertFalse(TargetLanguage.sameLanguage(lang("en"), lang("zh-Hans")))
    }

    func testSameNonChineseLanguageIsSame() {
        XCTAssertTrue(TargetLanguage.sameLanguage(lang("en"), lang("en-US")))
    }

    // MARK: - First/second-language defaults (injected preferred lists — no real Locale dependency)

    func testDefaultFirstPrefersChineseOverEnglishUILanguage() {
        // Chinese native running macOS in English: [en-GB, zh-Hans-GB] must NOT yield first=en
        // (that inverts the AI dictionary's 释义/意思 direction).
        XCTAssertEqual(TargetLanguage.defaultFirst(preferred: ["en-GB", "zh-Hans-GB"]), "zh-Hans")
        XCTAssertEqual(TargetLanguage.defaultFirst(preferred: ["en-US", "zh-Hant-TW"]), "zh-Hant")
    }

    func testDefaultFirstFallsBackToSystemPrimaryWithoutChinese() {
        XCTAssertEqual(TargetLanguage.defaultFirst(preferred: ["fr-FR", "en-US"]), "fr")
        XCTAssertEqual(TargetLanguage.defaultFirst(preferred: []), "en")
    }

    func testDefaultSecondSkipsVariantsOfFirst() {
        XCTAssertEqual(TargetLanguage.defaultSecond(for: "zh-Hans", preferred: ["zh-Hans-CN", "en-CN"]), "en")
        XCTAssertEqual(TargetLanguage.defaultSecond(for: "en", preferred: ["en-GB", "zh-Hans-GB"]), "zh-Hans")
    }

    // MARK: - Chinese routing (detected language injected: independent of the recogniser's script guess)

    private func route(_ text: String, detected: String, first: String, second: String) -> (src: String, tgt: String) {
        let source = TargetLanguage.normalisedSource(
            detected: lang(detected),
            evidence: ChineseScriptEvidence.classify(text),
            first: first,
            second: second
        )
        let target = TargetLanguage.resolve(source: source, first: first, second: second)
        return (source.minimalIdentifier, TargetLanguage.displayCode(target))
    }

    private let allChinese = ChineseScriptEvidenceTests.scriptNeutral
        + ChineseScriptEvidenceTests.simplified + ChineseScriptEvidenceTests.traditional

    func testExpectedBehaviourChineseGoesToANonChineseSecondLanguageWhateverTheScript() {
        for text in allChinese {
            for detected in ["zh-Hans", "zh-Hant"] {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hans", second: "en").tgt, "en", text)
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hant", second: "ja").tgt, "ja", text)
            }
        }
    }

    func testExpectedBehaviourScriptNeutralChineseIsReportedInTheUsersOwnScript() {
        for text in ChineseScriptEvidenceTests.scriptNeutral {
            for detected in ["zh-Hans", "zh-Hant"] {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hans", second: "en").src, "zh", text)
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hant", second: "en").src, "zh-TW", text)
                XCTAssertEqual(route(text, detected: detected, first: "en", second: "zh-Hant").src, "zh-TW", text)
                // No Chinese in the user's pair: the recogniser's answer is all there is.
                XCTAssertEqual(route(text, detected: detected, first: "en", second: "fr").src, lang(detected).minimalIdentifier, text)
                XCTAssertEqual(route(text, detected: detected, first: "en", second: "fr").tgt, "en", text)
            }
        }
    }

    func testExpectedBehaviourDecisiveChineseScriptIsReportedFromTheCharacters() {
        for detected in ["zh-Hans", "zh-Hant"] {
            for text in ChineseScriptEvidenceTests.simplified {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hant", second: "en").src, "zh", text)
            }
            for text in ChineseScriptEvidenceTests.traditional {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hans", second: "en").src, "zh-TW", text)
            }
        }
    }

    func testExpectedBehaviourCrossScriptPairTranslatesOnlyTheOtherScriptIntoTheFirstLanguage() {
        for detected in ["zh-Hans", "zh-Hant"] {
            for text in ChineseScriptEvidenceTests.scriptNeutral + ChineseScriptEvidenceTests.simplified {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hans", second: "zh-Hant").tgt, "zh-Hant", text)
            }
            for text in ChineseScriptEvidenceTests.traditional {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hans", second: "zh-Hant").tgt, "zh-Hans", text)
            }
            for text in ChineseScriptEvidenceTests.scriptNeutral + ChineseScriptEvidenceTests.traditional {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hant", second: "zh-Hans").tgt, "zh-Hans", text)
            }
            for text in ChineseScriptEvidenceTests.simplified {
                XCTAssertEqual(route(text, detected: detected, first: "zh-Hant", second: "zh-Hans").tgt, "zh-Hant", text)
            }
        }
    }

    func testExpectedBehaviourTraditionalTextWithSharedCharactersIsTranslatedForACrossScriptPair() {
        // 舍 is standard in both scripts; it must not cancel 學's traditional evidence.
        for detected in ["zh-Hans", "zh-Hant"] {
            XCTAssertEqual(route("學生宿舍", detected: detected, first: "zh-Hans", second: "zh-Hant").tgt, "zh-Hans")
            XCTAssertEqual(route("学生宿舍", detected: detected, first: "zh-Hans", second: "zh-Hant").tgt, "zh-Hant")
        }
    }

    func testExpectedBehaviourNonChineseRoutingIsUnchanged() {
        XCTAssertEqual(route("Hello there.", detected: "en", first: "zh-Hans", second: "en").tgt, "zh-Hans")
        XCTAssertEqual(route("Hello there.", detected: "en", first: "en", second: "zh-Hans").tgt, "zh-Hans")
        XCTAssertEqual(route("Bonjour.", detected: "fr", first: "en", second: "de").tgt, "en")
        XCTAssertEqual(route("Hello there.", detected: "en", first: "en", second: "fr").src, "en")
        // Chinese text for a non-Chinese native still goes into the first language.
        XCTAssertEqual(route("你好", detected: "zh-Hant", first: "en", second: "zh-Hans").tgt, "en")
    }

    func testDefaultSecondFallbackWhenAllPreferredMatchFirst() {
        XCTAssertEqual(TargetLanguage.defaultSecond(for: "zh-Hans", preferred: ["zh-Hans-CN"]), "en")
        XCTAssertEqual(TargetLanguage.defaultSecond(for: "en", preferred: ["en-US"]), "zh-Hans")
    }
}
