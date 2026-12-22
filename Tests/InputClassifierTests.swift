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

    // MARK: - The user's languages as a prior

    /// English words that are also written in French (and in other languages): on their spelling alone the
    /// recogniser gives them to French with 0.5–0.8, which made the card read them with a French voice.
    func testEnglishWordsSpelledLikeFrenchWordsAreEnglishForAnEnglishReader() {
        for word in ["Fabrication", "fabrication", "Falsification", "contribution", "Communication",
                     "introduction", "publication", "question", "culture"] {
            let classified = InputClassifier.classify(word, first: "en", second: "zh-Hans")
            XCTAssertEqual(classified.sourceCode, "en", word)
            XCTAssertTrue(classified.confident, word)
            XCTAssertEqual(TargetLanguage.resolve(source: classified.source, first: "en", second: "zh-Hans"),
                           Locale.Language(identifier: "zh-Hans"), word)
            // Same for a reader whose first language is Chinese.
            XCTAssertEqual(InputClassifier.classify(word, first: "zh-Hans", second: "en").sourceCode, "en", word)
        }
    }

    /// Words and sentences of other languages keep both their language and the confidence the recogniser
    /// gives them, so the card still reads them with their own voice.
    func testOtherLanguagesKeepTheirLanguageAndConfidenceForAnEnglishAndChineseReader() {
        let samples = [
            "bonjour": "fr", "aujourd'hui": "fr", "Je ne sais pas pourquoi.": "fr", "Ce n'est pas une fabrication.": "fr",
            "Schadenfreude": "de", "Ich weiß nicht, was ich tun soll.": "de",
            "mañana": "es", "No sé qué hacer.": "es", "grazie": "it",
        ]
        for (text, language) in samples {
            let classified = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertEqual(classified.sourceCode, language, text)
            XCTAssertTrue(classified.confident, text)
        }
    }

    func testAReaderOfFrenchKeepsFrenchForASharedSpelling() {
        // Both readings are the user's own, so the prior does not choose between them.
        XCTAssertEqual(InputClassifier.classify("fabrication", first: "fr", second: "en").sourceCode, "fr")
    }

    func testHanTextKeepsTheRecognisersChineseOrJapaneseDecision() {
        for text in ["東京", "株式会社", "図書館"] {
            XCTAssertEqual(InputClassifier.classify(text, first: "zh-Hans", second: "en").sourceCode, "ja", text)
        }
        // Script-neutral, so the script may be either; it must stay Chinese.
        XCTAssertEqual(InputClassifier.classify("人工智能", first: "ja", second: "en").source.languageCode, "zh")
        XCTAssertEqual(InputClassifier.classify("这个方案的可行性还有待进一步研究。", first: "en", second: "zh-Hans").sourceCode, "zh")
        XCTAssertEqual(InputClassifier.classify("今日はいい天気ですね。", first: "en", second: "zh-Hans").sourceCode, "ja")
    }

    /// To the recogniser "'til" is Danish and "'cos" Catalan, and "'til" has no entry that would say otherwise.
    func testAnEnglishWordWithoutItsFirstSyllableIsEnglish() {
        for text in ["'til", "’til", "'cos", "'cause", "'em"] {
            let classified = InputClassifier.classify(text, first: "zh-Hans", second: "en")
            XCTAssertEqual(classified.sourceCode, "en", text)
            XCTAssertTrue(classified.confident, text)
        }
        XCTAssertEqual(InputClassifier.classify("l'eau", first: "zh-Hans", second: "en").sourceCode, "fr")
    }

    // MARK: Decision on given hypotheses

    private let chineseAndEnglish: Set<NLLanguage> = [.simplifiedChinese, .traditionalChinese, .english]

    func testThePriorPromotesTheUsersLanguageAndJudgesItOnTheReweightedHypotheses() {
        let hypotheses: [NLLanguage: Double] = [.french: 0.6, .english: 0.3, .german: 0.1]
        let detection = InputClassifier.favouringUserLanguage(
            hypotheses, recognised: .french, userLanguages: chineseAndEnglish, isLatinScript: true
        )
        XCTAssertEqual(detection.language, .english)
        XCTAssertEqual(detection.hypotheses[.english] ?? 0, 3.0 / 3.7, accuracy: 1e-9)
        XCTAssertEqual(detection.hypotheses[.french] ?? 0, 0.6 / 3.7, accuracy: 1e-9)
    }

    func testAWinnerThePriorDoesNotChangeKeepsTheRecognisersHypotheses() {
        let hypotheses: [NLLanguage: Double] = [.french: 0.632, .english: 0.04, .catalan: 0.328]
        let detection = InputClassifier.favouringUserLanguage(
            hypotheses, recognised: .french, userLanguages: chineseAndEnglish, isLatinScript: true
        )
        XCTAssertEqual(detection, InputClassifier.LanguageDetection(language: .french, hypotheses: hypotheses))
    }

    /// A word already in the user's language keeps its confidence (and with it its vocabulary key) even
    /// when that confidence is below 0.5.
    func testTheUsersLanguageAlreadyLeadingKeepsTheRecognisersHypotheses() {
        let hypotheses: [NLLanguage: Double] = [.english: 0.4, .french: 0.35, .catalan: 0.25]
        let detection = InputClassifier.favouringUserLanguage(
            hypotheses, recognised: .english, userLanguages: chineseAndEnglish, isLatinScript: true
        )
        XCTAssertEqual(detection, InputClassifier.LanguageDetection(language: .english, hypotheses: hypotheses))
        XCTAssertLessThan(InputClassifier.confidence(of: .english, in: detection.hypotheses), 0.5)
    }

    func testThePriorIsNotAppliedOutsideLatinScriptOrWhenBothUserLanguagesCompete() {
        let latin: [NLLanguage: Double] = [.spanish: 0.4, .french: 0.35, .english: 0.25]
        let unchanged = InputClassifier.LanguageDetection(language: .spanish, hypotheses: latin)
        XCTAssertEqual(InputClassifier.favouringUserLanguage(
            latin, recognised: .spanish, userLanguages: [.french, .english], isLatinScript: true
        ), unchanged)
        XCTAssertEqual(InputClassifier.favouringUserLanguage(
            latin, recognised: .spanish, userLanguages: chineseAndEnglish, isLatinScript: false
        ), unchanged)
        let han: [NLLanguage: Double] = [.japanese: 0.907, .traditionalChinese: 0.093]
        XCTAssertEqual(InputClassifier.favouringUserLanguage(
            han, recognised: .japanese, userLanguages: chineseAndEnglish, isLatinScript: false
        ), InputClassifier.LanguageDetection(language: .japanese, hypotheses: han))
        XCTAssertEqual(InputClassifier.favouringUserLanguage(
            [:], recognised: nil, userLanguages: chineseAndEnglish, isLatinScript: true
        ), InputClassifier.LanguageDetection(language: nil, hypotheses: [:]))
    }

    func testFavouringMultipliesTheUsersLanguagesAndNormalises() {
        let hypotheses: [NLLanguage: Double] = [.french: 0.6, .english: 0.3, .german: 0.1]
        let weighted = InputClassifier.favouring([.english], in: hypotheses, by: 10)
        XCTAssertEqual(weighted[.english] ?? 0, 3.0 / 3.7, accuracy: 1e-9)
        XCTAssertEqual(weighted[.french] ?? 0, 0.6 / 3.7, accuracy: 1e-9)
        XCTAssertEqual(weighted[.german] ?? 0, 0.1 / 3.7, accuracy: 1e-9)
        XCTAssertEqual(InputClassifier.dominant(in: weighted), .english)
        // A language the recogniser did not score changes nothing, not even by rounding.
        XCTAssertEqual(InputClassifier.favouring([.japanese], in: hypotheses, by: 10), hypotheses)
    }

    func testDominantBreaksTiesByIdentifier() {
        XCTAssertEqual(InputClassifier.dominant(in: [.french: 0.5, .english: 0.5]), .english)
        XCTAssertNil(InputClassifier.dominant(in: [:]))
    }

    func testRecognizerLanguagesCoverBothChineseScriptsAndTheRecognisersCodes() {
        XCTAssertEqual(InputClassifier.recognizerLanguages(for: ["zh-Hans", "en"]),
                       [.simplifiedChinese, .traditionalChinese, .english])
        XCTAssertEqual(InputClassifier.recognizerLanguages(for: ["zh-Hant", "pt-BR"]),
                       [.simplifiedChinese, .traditionalChinese, .portuguese])
        XCTAssertEqual(InputClassifier.recognizerLanguages(for: ["en", "en"]), [.english])
        XCTAssertEqual(InputClassifier.recognizerLanguages(for: ["no", "iw"]), [.norwegian, .hebrew])
        XCTAssertEqual(InputClassifier.recognizerLanguages(for: ["yue", "und"]), [.simplifiedChinese, .traditionalChinese])
    }

    func testLatinScriptDetection() {
        for text in ["Fabrication", "mañana", "Schmetterling", "e.g.", "COVID-19", "Ƿ ŋ ə", "Falsiﬁcation", "café\u{301}"] {
            XCTAssertTrue(InputClassifier.isLatinScript(text), text)
        }
        for text in ["", "123", "東京", "Привет", "这个 benchmark", "Γεια", "SwiftUIでUIを作る"] {
            XCTAssertFalse(InputClassifier.isLatinScript(text), text)
        }
    }

    func testExpectedBehaviourAnUnconfidentGuessIsKeptOnlyWhenItNamesALanguage() {
        XCTAssertEqual(
            ClassifiedInput(kind: .word, source: Locale.Language(identifier: "en"), sourceCode: "en", confident: false)
                .unconfidentGuess,
            "en"
        )
        XCTAssertNil(
            ClassifiedInput(kind: .word, source: Locale.Language(identifier: "en"), sourceCode: "en", confident: true)
                .unconfidentGuess
        )
        XCTAssertEqual(
            ClassifiedInput(
                kind: .word, source: Locale.Language(identifier: "zh-Hant"), sourceCode: "zh-TW", confident: false
            ).unconfidentGuess,
            "zh-Hant"
        )
        XCTAssertNil(
            ClassifiedInput(kind: .word, source: Locale.Language(identifier: "und"), sourceCode: "en", confident: false)
                .unconfidentGuess
        )

        // "und" has minimalIdentifier "en", so sourceCode cannot be used for speech when unconfident.
        let digits = InputClassifier.classify("12345, 67890.", first: "en", second: "zh-Hans")
        XCTAssertFalse(digits.confident)
        XCTAssertNil(digits.unconfidentGuess)
        XCTAssertEqual(digits.sourceCode, "en")
    }

    func testAShortTextTheDictionaryKnowsAsOneTermIsAPhrase() {
        let terms: Set<String> = ["give up", "check-in", "call it a day", "look forward to"]
        for text in terms {
            let classified = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertEqual(classified.kind, .sentence, text)
            let promoted = InputClassifier.promotingDictionaryTerm(classified, text: text, isTerm: terms.contains)
            XCTAssertEqual(promoted.kind, .phrase, text)
            XCTAssertEqual(promoted.sourceCode, classified.sourceCode, text)
            XCTAssertEqual(promoted.confident, classified.confident, text)
        }
        let unknown = InputClassifier.classify("Come here", first: "en", second: "zh-Hans")
        XCTAssertEqual(InputClassifier.promotingDictionaryTerm(unknown, text: "Come here", isTerm: terms.contains).kind, .sentence)
    }

    /// "睡着" is a sentence to the classifier, for the verb in it.
    func testAShortChineseTextTheDictionaryKnowsAsOneTermIsAPhrase() {
        let classified = InputClassifier.classify("睡着", first: "en", second: "zh-Hans")
        XCTAssertEqual(classified.kind, .sentence)
        let promoted = InputClassifier.promotingDictionaryTerm(classified, text: "睡着", isTerm: { $0 == "睡着" })
        XCTAssertEqual(promoted.kind, .phrase)
        XCTAssertEqual(promoted.sourceCode, classified.sourceCode)
        XCTAssertEqual(promoted.confident, classified.confident)

        for text in ["请勿停车", "我走了"] {
            let unknown = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertEqual(InputClassifier.promotingDictionaryTerm(unknown, text: text, isTerm: { $0 == "睡着" }).kind, unknown.kind, text)
        }
        // Punctuation, length and letters of another script make it a sentence, whatever the dictionary says.
        for text in ["睡着。", "他睡着了吗？", "睡着，醒来", "他每天晚上都睡着了", "睡着 OK 吗"] {
            let sentence = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertEqual(sentence.kind, .sentence, text)
            XCTAssertEqual(InputClassifier.promotingDictionaryTerm(sentence, text: text, isTerm: { _ in true }).kind, .sentence, text)
        }
    }

    func testADottedAbbreviationOnItsOwnIsAWord() {
        let terms: Set<String> = ["e.g.", "i.e.", "a.m.", "p.m.", "E.g.", "P.S.", "9 a.m.", "e.g. this", "Stop."]
        for text in ["e.g.", "i.e.", "a.m.", "p.m.", "E.g.", " e.g. ", "P.S."] {
            XCTAssertEqual(InputClassifier.classify(text, first: "en", second: "zh-Hans", isTerm: terms.contains).kind, .word, text)
        }
        for text in ["9 a.m.", "e.g. this", "U.S.", "d.h.", "He left at 9 a.m.", "x.y"] {
            XCTAssertEqual(InputClassifier.classify(text, first: "en", second: "zh-Hans", isTerm: terms.contains).kind, .sentence, text)
        }
    }

    /// The Mac's own dictionaries.
    func testTheSystemDictionaryKnowsTheseTerms() throws {
        try XCTSkipUnless(SystemDictionary.isTerm("睡着") && SystemDictionary.isTerm("e.g."), "No Chinese and English dictionary on this Mac.")
        func kind(_ text: String) -> InputKind {
            InputClassifier.promotingDictionaryTerm(
                InputClassifier.classify(text, first: "en", second: "zh-Hans"), text: text, isTerm: SystemDictionary.isTerm
            ).kind
        }
        XCTAssertEqual(kind("睡着"), .phrase)
        XCTAssertEqual(kind("请勿停车"), .sentence)
        for text in ["e.g.", "i.e.", "a.m.", "p.m."] { XCTAssertEqual(kind(text), .word, text) }
    }

    func testOnlyAShortTextWithoutSentencePunctuationIsPromoted() {
        for text in ["Give up now.", "请勿停车。", "do not ever give up on the things you love", "Stop!\nGo"] {
            let classified = InputClassifier.classify(text, first: "en", second: "zh-Hans")
            XCTAssertEqual(InputClassifier.promotingDictionaryTerm(classified, text: text, isTerm: { _ in true }).kind,
                           classified.kind, text)
        }
        let word = InputClassifier.classify("hedge", first: "en", second: "zh-Hans")
        XCTAssertEqual(InputClassifier.promotingDictionaryTerm(word, text: "hedge", isTerm: { _ in true }).kind, .word)
    }
}

