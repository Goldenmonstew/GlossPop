import Foundation
import NaturalLanguage
import XCTest
@testable import GlossPop

final class ReadingInContextTests: XCTestCase {
    private let recordReadings = [
        PronunciationGroup(label: "noun", variants: [
            PronunciationVariant(accent: .british, ipa: "ˈrɛkɔːd"),
            PronunciationVariant(accent: .american, ipa: "ˈrɛkərd"),
        ]),
        PronunciationGroup(label: "verb", variants: [
            PronunciationVariant(accent: .british, ipa: "rɪˈkɔːd"),
            PronunciationVariant(accent: .american, ipa: "rəˈkɔrd"),
        ]),
    ]

    func testLexicalTagsMapToDictionaryPartsOfSpeech() {
        let expected: [(NLTag, String)] = [
            (.noun, "noun"), (.verb, "verb"), (.adjective, "adjective"), (.adverb, "adverb"),
            (.pronoun, "pronoun"), (.preposition, "preposition"), (.conjunction, "conjunction"),
            (.determiner, "determiner"), (.interjection, "exclamation"),
        ]

        for (tag, core) in expected {
            XCTAssertEqual(ReadingInContext.corePartOfSpeech(for: tag), core)
        }
    }

    func testAbsentAndUnsupportedLexicalTagsHaveNoCorePartOfSpeech() {
        let unsupported: [NLTag] = [.particle, .number, .classifier, .idiom, .otherWord, .punctuation, .whitespace, .other]

        XCTAssertNil(ReadingInContext.corePartOfSpeech(for: nil))
        for tag in unsupported {
            XCTAssertNil(ReadingInContext.corePartOfSpeech(for: tag), tag.rawValue)
        }
    }

    func testEmptyRangeHasNoPartOfSpeech() {
        let sentence = "They record every call."
        let range = sentence.endIndex..<sentence.endIndex

        XCTAssertNil(ReadingInContext.partOfSpeech(of: range, in: sentence, language: "en"))
    }

    func testRecordSelectsTheReadingForItsPartOfSpeech() {
        XCTAssertEqual(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "noun", in: recordReadings), recordReadings[0])
        XCTAssertEqual(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "verb", in: recordReadings), recordReadings[1])
    }

    func testHeadwordComparisonIgnoresCaseAndDiacritics() {
        for word in ["Record", "RÉCORD"] {
            XCTAssertEqual(ReadingInContext.group(for: word, headword: "record", partOfSpeech: "noun", in: recordReadings), recordReadings[0])
        }
    }

    func testInflectedWordsCannotUseTheHeadwordReading() {
        for word in ["records", "recorded"] {
            XCTAssertNil(ReadingInContext.group(for: word, headword: "record", partOfSpeech: "verb", in: recordReadings), word)
        }
    }

    func testMissingOrUnlistedPartOfSpeechLeavesTheReadingUnspecified() {
        let partsOfSpeech: [String?] = [nil, "determiner", "nou"]
        for partOfSpeech in partsOfSpeech {
            XCTAssertNil(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: partOfSpeech, in: recordReadings))
        }
    }

    func testFewerThanTwoReadingsLeaveTheReadingUnspecified() {
        let tomato = PronunciationGroup(label: "", variants: [
            PronunciationVariant(accent: .british, ipa: "təˈmɑːtəʊ"),
            PronunciationVariant(accent: .american, ipa: "təˈmeɪdoʊ"),
        ])
        let meeting = PronunciationGroup(label: "", variants: [PronunciationVariant(accent: nil, ipa: "ˈmiːtɪŋ")])

        XCTAssertNil(ReadingInContext.group(for: "tomato", headword: "tomato", partOfSpeech: "noun", in: [tomato]))
        XCTAssertNil(ReadingInContext.group(for: "meeting", headword: "meeting", partOfSpeech: "noun", in: [meeting]))
        XCTAssertNil(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "noun", in: [recordReadings[0]]))
        XCTAssertNil(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "noun", in: []))
    }

    func testLeadHasAUniqueVerbReadingAndAnAmbiguousNounReading() {
        let readings = [
            accentedReading("verb, noun, adjective", british: "liːd", american: "lid"),
            accentedReading("noun", british: "lɛd", american: "lɛd"),
        ]

        XCTAssertEqual(ReadingInContext.group(for: "lead", headword: "lead", partOfSpeech: "verb", in: readings), readings[0])
        XCTAssertNil(ReadingInContext.group(for: "lead", headword: "lead", partOfSpeech: "noun", in: readings))
    }

    func testCloseMatchesIndividualCoresInCommaSeparatedLabels() {
        let readings = [
            accentedReading("adjective, adverb, noun", british: "kləʊs", american: "kloʊs"),
            accentedReading("verb, noun", british: "kləʊz", american: "kloʊz"),
        ]

        XCTAssertEqual(ReadingInContext.group(for: "close", headword: "close", partOfSpeech: "adverb", in: readings), readings[0])
        XCTAssertEqual(ReadingInContext.group(for: "close", headword: "close", partOfSpeech: "verb", in: readings), readings[1])
        XCTAssertNil(ReadingInContext.group(for: "close", headword: "close", partOfSpeech: "noun", in: readings))
    }

    func testReadLeavesTheVerbReadingUnspecifiedAndKeepsTheNounReading() {
        let headword = accentedReading("verb, noun", british: "riːd", american: "rid")
        let labels = ["past tense, past participle read", "past read", "present tense read", "present participle read"]

        for label in labels {
            let note = PronunciationGroup(label: label, variants: [PronunciationVariant(accent: nil, ipa: "red")])
            let readings = [headword, note]
            for word in ["read", "RÉAD"] {
                XCTAssertNil(ReadingInContext.group(for: word, headword: "read", partOfSpeech: "verb", in: readings), label)
                XCTAssertEqual(ReadingInContext.group(for: word, headword: "read", partOfSpeech: "noun", in: readings), headword, label)
            }
            XCTAssertNil(ReadingInContext.group(for: "read", headword: "read", partOfSpeech: label, in: readings))
        }
    }

    func testWindLeavesSharedPartsOfSpeechUnspecifiedAndSkipsWound() {
        let readings = [
            PronunciationGroup(label: "noun, verb", variants: [PronunciationVariant(accent: nil, ipa: "wɪnd")]),
            accentedReading("verb, noun", british: "wʌɪnd", american: "waɪnd"),
            PronunciationGroup(label: "past tense, past participle wound", variants: [PronunciationVariant(accent: nil, ipa: "waʊnd")]),
        ]

        for partOfSpeech in ["verb", "noun", "past tense"] {
            XCTAssertNil(ReadingInContext.group(for: "wind", headword: "wind", partOfSpeech: partOfSpeech, in: readings))
        }
        XCTAssertNil(ReadingInContext.group(for: "wound", headword: "wind", partOfSpeech: "verb", in: readings))

        let singleHeadwordReading = [readings[0], readings[2]]
        for partOfSpeech in ["verb", "noun"] {
            XCTAssertEqual(ReadingInContext.group(for: "wind", headword: "wind", partOfSpeech: partOfSpeech, in: singleHeadwordReading), readings[0])
        }
    }

    func testSameSpellingPluralNoteBlocksOnlyTheNounReading() {
        let note = PronunciationGroup(label: "plural record", variants: [PronunciationVariant(accent: nil, ipa: "rɛkəd")])
        let readings = recordReadings + [note]

        XCTAssertNil(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "noun", in: readings))
        XCTAssertEqual(ReadingInContext.group(for: "record", headword: "record", partOfSpeech: "verb", in: readings), recordReadings[1])
    }

    func testSameSpellingNoteOfUnknownKindBlocksEveryReading() {
        let headword = accentedReading("verb, noun, adjective", british: "liːd", american: "lid")
        let note = PronunciationGroup(label: "comparative lead", variants: [PronunciationVariant(accent: nil, ipa: "lɛd")])
        let readings = [headword, note]

        for partOfSpeech in ["verb", "noun", "adjective"] {
            XCTAssertNil(ReadingInContext.group(for: "lead", headword: "lead", partOfSpeech: partOfSpeech, in: readings))
        }
    }

    private func accentedReading(_ label: String, british: String, american: String) -> PronunciationGroup {
        PronunciationGroup(label: label, variants: [
            PronunciationVariant(accent: .british, ipa: british),
            PronunciationVariant(accent: .american, ipa: american),
        ])
    }

    // MARK: Whether the tags may pick a reading

    private func tags(_ partOfSpeech: String?, lemma: String? = nil, afterPlural: Bool = false,
                      first: Bool = false) -> ReadingInContext.Tags {
        ReadingInContext.Tags(partOfSpeech: partOfSpeech, lemma: lemma, followsPluralNoun: afterPlural,
                              isFirstInSentence: first)
    }

    func testANounOrAdverbAfterAPluralNounIsNotTrusted() {
        // "Metals conduct heat", "The shops close at six": verbs the tagger reads as a noun or an adverb.
        XCTAssertFalse(ReadingInContext.tagIsReliable(tags("noun", afterPlural: true)))
        XCTAssertFalse(ReadingInContext.tagIsReliable(tags("adverb", afterPlural: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("verb", afterPlural: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("adjective", afterPlural: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("noun")))
    }

    func testAnAdverbOpeningASentenceIsNotTrusted() {
        // "Close your eyes": an imperative the tagger reads as an adverb.
        XCTAssertFalse(ReadingInContext.tagIsReliable(tags("adverb", first: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("noun", first: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("verb", first: true)))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags("adverb")))
        XCTAssertTrue(ReadingInContext.tagIsReliable(tags(nil)))
    }

    func testAnInflectionOfAnotherWordCannotTakeTheReadingOfItsOwnHeadword() {
        // "He used the map": the spelling is the headword "used", the lemma is "use".
        XCTAssertTrue(ReadingInContext.isInflectionOfAnotherWord(lemma: "use", headword: "used"))
        XCTAssertFalse(ReadingInContext.isInflectionOfAnotherWord(lemma: "used", headword: "used"))
        XCTAssertFalse(ReadingInContext.isInflectionOfAnotherWord(lemma: "Record", headword: "record"))
        XCTAssertFalse(ReadingInContext.isInflectionOfAnotherWord(lemma: nil, headword: "used"), "an unknown lemma does not block")
        XCTAssertFalse(ReadingInContext.isInflectionOfAnotherWord(lemma: "", headword: "used"))
    }

    func testChoosesReadingCombinesBothRules() {
        XCTAssertTrue(ReadingInContext.choosesReading(tags("verb", lemma: "record"), headword: "record"))
        XCTAssertFalse(ReadingInContext.choosesReading(tags("verb", lemma: "use"), headword: "used"))
        XCTAssertFalse(ReadingInContext.choosesReading(tags("noun", lemma: "conduct", afterPlural: true), headword: "conduct"))
        XCTAssertTrue(ReadingInContext.choosesReading(tags("noun", lemma: nil), headword: "record"))
    }

    func testSymbolsPunctuationAndWhitespaceDoNotCountAsPrecedingWords() throws {
        let text = "♫ Close your eyes!"
        let symbol = try XCTUnwrap(text.range(of: "♫"))
        let word = try XCTUnwrap(text.range(of: "Close"))
        let ignored: [NLTag] = [.other, .punctuation, .whitespace]
        for tag in ignored {
            XCTAssertFalse(ReadingInContext.isPrecedingWord(tag: tag, range: symbol, before: word.lowerBound))
        }
    }

    func testPrecedingWordsMustEndAtOrBeforeTheTargetStart() throws {
        let text = "Close your eyes!"
        let first = try XCTUnwrap(text.range(of: "Close"))
        let target = try XCTUnwrap(text.range(of: "your"))
        let touching = first.lowerBound..<target.lowerBound
        let overlapping = first.lowerBound..<target.upperBound
        XCTAssertTrue(ReadingInContext.isPrecedingWord(tag: .verb, range: first, before: target.lowerBound))
        XCTAssertTrue(ReadingInContext.isPrecedingWord(tag: nil, range: touching, before: target.lowerBound))
        XCTAssertFalse(ReadingInContext.isPrecedingWord(tag: .verb, range: overlapping, before: target.lowerBound))
        XCTAssertFalse(ReadingInContext.isPrecedingWord(tag: .pronoun, range: target, before: target.lowerBound))
    }

    func testNounsWithMissingLemmasRequireAFinalSToCountAsPlural() {
        XCTAssertTrue(ReadingInContext.nounIsPlural("travellers", lemma: nil))
        XCTAssertTrue(ReadingInContext.nounIsPlural("NEIGHBOURS", lemma: nil))
        XCTAssertFalse(ReadingInContext.nounIsPlural("XyloCorp", lemma: nil))
        XCTAssertFalse(ReadingInContext.nounIsPlural("XyloCorp", lemma: ""))
    }

    func testKnownLemmasTakePrecedenceOverTheFinalS() {
        XCTAssertFalse(ReadingInContext.nounIsPlural("News", lemma: "news"))
        XCTAssertTrue(ReadingInContext.nounIsPlural("people", lemma: "person"))
    }

    // MARK: Sentence cues

    private let leadReadings = [
        PronunciationGroup(label: "verb, noun, adjective", variants: [PronunciationVariant(accent: nil, ipa: "ˈliːd")]),
        PronunciationGroup(label: "noun", variants: [PronunciationVariant(accent: nil, ipa: "lɛd")]),
    ]

    private func cues(
        _ words: [String], target: Int = 0, targetClass: String? = "noun", nextClass: String? = nil,
        gap: String = " ", gapFromPreviousWord: String = " ", afterNext: Character? = nil, followsPluralNoun: Bool = false
    ) -> ReadingInContext.Cues {
        let tokens = words.enumerated().map { index, text in
            let partOfSpeech = index == target ? targetClass : index == target + 1 ? nextClass : nil
            return ReadingInContext.Cues.Word(text: text, partOfSpeech: partOfSpeech)
        }
        return ReadingInContext.Cues(
            words: tokens, targetIndex: target, gapFromPreviousWord: target == 0 ? "" : gapFromPreviousWord, gapToNextWord: gap,
            characterAfterNextWord: afterNext, followsPluralNoun: followsPluralNoun
        )
    }

    func testImperativeChoosesTheVerbAtTheStartOrAfterAllowedPrefixes() {
        let examples = [
            cues(["Record", "it", "now"]),
            cues(["Please", "record", "the", "call"], target: 1),
            cues(["Don't", "record", "it"], target: 1),
            cues(["DON’T", "record", "it"], target: 1),
            cues(["Never", "record", "them"], target: 1),
            cues(["Always", "record", "yourself"], target: 1),
            cues(["Do", "not", "record", "me"], target: 2),
            cues(["Please", "just", "record", "the", "call"], target: 2, gap: "\t"),
        ]

        for example in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "record", headword: "record", in: recordReadings,
                                             cues: example, fallback: recordReadings[0]),
                recordReadings[1]
            )
        }
    }

    func testImperativeKeepsTheNounBeforeDemonstrativesAdverbsAndConnectives() {
        let progress = [
            accentedReading("noun", british: "ˈprəʊɡrɛs", american: "ˈprɑɡrɛs"),
            accentedReading("verb", british: "prəˈɡrɛs", american: "prəˈɡrɛs"),
        ]
        let protest = [
            accentedReading("noun", british: "ˈprəʊtɛst", american: "ˈproʊtɛst"),
            accentedReading("verb", british: "prəˈtɛst", american: "prəˈtɛst"),
        ]
        let examples = [
            (cues(["Record", "this", "year", "12", "wins"], nextClass: "determiner"), recordReadings),
            (cues(["Progress", "often", "stalls"], nextClass: "adverb"), progress),
            (cues(["Protest", "and", "dissent", "are", "protected"], nextClass: "conjunction"), protest),
            (cues(["Progress", "after", "1990", "was", "slow"], nextClass: "preposition"), progress),
            (cues(["Protest", "if", "you", "must"], nextClass: "conjunction"), protest),
        ]

        for (example, readings) in examples {
            let word = example.words[0].text
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: word, headword: word, in: readings, cues: example, fallback: readings[0]),
                readings[0], example.words[1].text
            )
        }
    }

    func testImperativeRequiresHorizontalWhitespaceBeforeTheNextWord() {
        for gap in ["\n", " \r\n ", ", ", ""] {
            let example = cues(["Record", "it"], gap: gap)
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "Record", headword: "record", in: recordReadings,
                                             cues: example, fallback: recordReadings[0]),
                recordReadings[0], String(reflecting: gap)
            )
        }
    }

    func testImperativeRequiresEveryEarlierWordToBeAnAllowedPrefix() {
        let example = cues(["They", "just", "record", "the", "call"], target: 2)
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "record", headword: "record", in: recordReadings,
                                         cues: example, fallback: recordReadings[0]),
            recordReadings[0]
        )
    }

    func testImperativeKeepsTheFallbackForInflectedFormsAndSameSpellingInflections() {
        XCTAssertNil(
            ReadingInContext.chooseGroup(for: "records", headword: "record", in: recordReadings,
                                         cues: cues(["Records", "it"]), fallback: nil)
        )

        let headword = accentedReading("verb, noun", british: "riːd", american: "rid")
        let past = PronunciationGroup(label: "past tense, past participle read", variants: [
            PronunciationVariant(accent: nil, ipa: "red"),
        ])
        XCTAssertNil(
            ReadingInContext.chooseGroup(for: "Read", headword: "read", in: [headword, past],
                                         cues: cues(["Read", "it"]), fallback: nil)
        )
    }

    func testCollocationsChooseEachListedReading() {
        let tear = [
            accentedReading("verb, noun", british: "tɛː", american: "tɛr"),
            accentedReading("noun", british: "tɪə", american: "tɪr"),
        ]
        let bow = [
            accentedReading("noun, verb", british: "bəʊ", american: "boʊ"),
            accentedReading("verb, noun", british: "baʊ", american: "baʊ"),
        ]
        let wind = [
            accentedReading("noun, verb", british: "wɪnd", american: "wɪnd"),
            accentedReading("verb, noun", british: "wʌɪnd", american: "waɪnd"),
        ]
        let live = [
            accentedReading("verb", british: "lɪv", american: "lɪv"),
            accentedReading("adjective, adverb", british: "lʌɪv", american: "laɪv"),
        ]
        let examples: [(word: String, nextWords: [String], readings: [PronunciationGroup], expected: Int)] = [
            ("Lead", ["Singer"], leadReadings, 0),
            ("Lead", ["pipe", "pipes"], leadReadings, 1),
            ("Tear", ["gas"], tear, 1),
            ("Bow", ["tie", "ties"], bow, 0),
            ("Wind", ["farm", "farms", "turbine", "turbines"], wind, 0),
            ("Live", ["music", "show", "shows"], live, 1),
        ]

        for example in examples {
            for next in example.nextWords {
                XCTAssertEqual(
                    ReadingInContext.chooseGroup(
                        for: example.word, headword: example.word.lowercased(), in: example.readings,
                        cues: cues([example.word, next]), fallback: example.readings[1 - example.expected]
                    ),
                    example.readings[example.expected], "\(example.word) \(next)"
                )
            }
        }
    }

    func testOfLeadChoosesTheMetalAtTheEndOrBeforeAConjunction() {
        let examples = [
            cues(["made", "of", "lead"], target: 2),
            cues(["made", "of", "lead", "and", "tin"], target: 2, nextClass: "conjunction"),
        ]

        for example in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                             cues: example, fallback: nil),
                leadReadings[1]
            )
        }
    }

    func testOfLeadKeepsTheFallbackBeforeANounOrAdjective() {
        let examples = [
            cues(["a", "team", "of", "lead", "engineers"], target: 3, nextClass: "noun"),
            cues(["one", "of", "lead", "developers"], target: 2, nextClass: "noun"),
            cues(["of", "lead", "actors"], target: 1, nextClass: "adjective"),
        ]

        for example in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                             cues: example, fallback: leadReadings[0]),
                leadReadings[0]
            )
        }
    }

    func testOfLeadKeepsTheFallbackAcrossPunctuationOrALineBreak() {
        for gap in [" “", ", ", "\n", " - ", ""] {
            let example = cues(["Instead", "of", "lead", "say"], target: 2, nextClass: "verb", gapFromPreviousWord: gap)
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                             cues: example, fallback: leadReadings[0]),
                leadReadings[0], "Gap: \(gap.debugDescription)"
            )
        }
    }

    func testLeadAtTheStartKeepsTheFallbackWithoutAPreviousWord() {
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                         cues: cues(["lead", "is"], nextClass: "verb"), fallback: leadReadings[0]),
            leadReadings[0]
        )
    }

    func testTaggedContextPreservesTheGapFromThePreviousWord() throws {
        for (text, word, gap) in [("Instead of “lead”, say “guide”.", "lead", " “"),
                                  ("It is made of lead.", "lead", " "), ("Lead is dense.", "Lead", "")] {
            let range = try XCTUnwrap(text.range(of: word))
            let context = ReadingInContext.taggedContext(of: range, in: text, language: "en", includeCues: true)
            XCTAssertEqual(try XCTUnwrap(context.cues).gapFromPreviousWord, gap, text)
        }
    }

    func testNextWordCollocationsKeepTheFallbackForVerbsOrAfterPluralNouns() {
        let words = ["Plumbers", "lead", "pipes"]
        let examples = [
            cues(words, target: 1, targetClass: "verb"),
            cues(words, target: 1, targetClass: "verb", followsPluralNoun: true),
            cues(words, target: 1, targetClass: "noun", followsPluralNoun: true),
        ]

        for example in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                             cues: example, fallback: leadReadings[0]),
                leadReadings[0]
            )
        }
    }

    func testNextWordCollocationsRequireAWhitespaceGapAndSkipHyphenatedWords() {
        for gap in [", ", ""] {
            XCTAssertNil(
                ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                             cues: cues(["lead", "pipes"], gap: gap), fallback: nil)
            )
        }
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: leadReadings,
                                         cues: cues(["lead", "pipes"], gap: "\n"), fallback: nil),
            leadReadings[1]
        )

        let wind = [
            accentedReading("noun, verb", british: "wɪnd", american: "wɪnd"),
            accentedReading("verb, noun", british: "wʌɪnd", american: "waɪnd"),
        ]
        XCTAssertNil(
            ReadingInContext.chooseGroup(for: "wind", headword: "wind", in: wind,
                                         cues: cues(["wind", "turbine", "free"], afterNext: "-"), fallback: nil)
        )
    }

    func testCollocationChoosesTheFirstGroupMatchingOneOfItsFirstTwoVariants() {
        let matchInSecondVariant = accentedReading("noun", british: "lid", american: "əˈlɛd")
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: [matchInSecondVariant, leadReadings[1]],
                                         cues: cues(["lead", "pipe"]), fallback: leadReadings[1]),
            matchInSecondVariant
        )

        let matchInThirdVariant = PronunciationGroup(label: "noun", variants: [
            PronunciationVariant(accent: nil, ipa: "lad"),
            PronunciationVariant(accent: nil, ipa: "læd"),
            PronunciationVariant(accent: nil, ipa: "lɛd"),
        ])
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: [leadReadings[0], matchInThirdVariant],
                                         cues: cues(["lead", "pipe"]), fallback: leadReadings[0]),
            leadReadings[0]
        )
    }

    func testCollocationWithOneGroupKeepsTheFallback() {
        XCTAssertNil(
            ReadingInContext.chooseGroup(for: "lead", headword: "lead", in: [leadReadings[1]],
                                         cues: cues(["lead", "pipe"]), fallback: nil)
        )
    }

    // MARK: Wound and tag corrections

    private let woundReadings = [
        PronunciationGroup(label: "noun, verb", variants: [.init(accent: nil, ipa: "wuːnd")]),
        PronunciationGroup(label: "", variants: [
            .init(accent: .british, ipa: "wʌnd"),
            .init(accent: .american, ipa: "ˈwaʊːnd"),
        ]),
    ]
    private let contentReadings = [
        PronunciationGroup(label: "noun", variants: [.init(accent: nil, ipa: "ˈkɑntɛnt")]),
        PronunciationGroup(label: "adjective", variants: [.init(accent: nil, ipa: "kənˈtɛnt")]),
    ]
    private let closeReadings = [
        PronunciationGroup(label: "adjective, adverb", variants: [.init(accent: nil, ipa: "kloʊs")]),
        PronunciationGroup(label: "verb", variants: [.init(accent: nil, ipa: "kloʊz")]),
    ]
    private let refuseReadings = [
        PronunciationGroup(label: "noun", variants: [.init(accent: nil, ipa: "ˈrɛfjus")]),
        PronunciationGroup(label: "verb", variants: [.init(accent: nil, ipa: "rɪˈfjuz")]),
    ]

    private func chooseReading(
        _ example: ReadingInContext.Cues, in readings: [PronunciationGroup], fallback: PronunciationGroup?
    ) -> PronunciationGroup? {
        let word = example.words[example.targetIndex].text
        return ReadingInContext.chooseGroup(for: word, headword: word, in: readings, cues: example, fallback: fallback)
    }

    func testWoundUpAndDownUseTheUnlabelledReadingEvenForVerbsAndAfterPluralNouns() {
        let examples = [
            cues(["The", "session", "wound", "up", "early"], target: 2, targetClass: "verb"),
            cues(["Operations", "wound", "down"], target: 1, targetClass: "verb", gap: "\t", followsPluralNoun: true),
        ]

        for example in examples {
            XCTAssertEqual(chooseReading(example, in: woundReadings, fallback: woundReadings[0]), woundReadings[1])
        }
    }

    func testWoundKeepsItsReadingWithAHyphenPunctuationNoGapOrAnotherFollowingWord() {
        let examples = [
            cues(["It", "wound", "up", "and", "coming"], target: 1, targetClass: "verb", afterNext: "-"),
            cues(["It", "wound", "up", "on", "the", "shelf"], target: 1, targetClass: "verb", gap: ", "),
            cues(["It", "wound", "down"], target: 1, targetClass: "verb", gap: ""),
            cues(["She", "wound", "the", "clock"], target: 1, targetClass: "verb"),
            cues(["It", "wound", "around", "a", "spool"], target: 1, targetClass: "verb"),
        ]

        for example in examples {
            XCTAssertEqual(chooseReading(example, in: woundReadings, fallback: woundReadings[0]), woundReadings[0])
        }
    }

    func testWoundKeepsItsReadingWhenOnlyTheThirdVariantMatches() {
        let unlabelled = PronunciationGroup(label: "", variants: [
            .init(accent: nil, ipa: "wʌnd"),
            .init(accent: .british, ipa: "wəʊnd"),
            .init(accent: .american, ipa: "waʊnd"),
        ])
        let example = cues(["The", "shop", "wound", "down"], target: 2, targetClass: "verb")

        XCTAssertEqual(chooseReading(example, in: [woundReadings[0], unlabelled], fallback: woundReadings[0]), woundReadings[0])
    }

    func testContentTaggedAsAnAdjectiveUsesTheExactlyLabelledNounReadingBeforeANoun() {
        let example = cues(["Our", "content", "editors", "met"], target: 1, targetClass: "adjective", nextClass: "noun")
        let combined = PronunciationGroup(label: "noun, verb", variants: contentReadings[0].variants)

        XCTAssertEqual(chooseReading(example, in: contentReadings, fallback: contentReadings[1]), contentReadings[0])
        XCTAssertEqual(chooseReading(example, in: [combined, contentReadings[1]], fallback: contentReadings[1]), contentReadings[1])
    }

    func testContentKeepsItsReadingWithANounTagBeforeANounOrWithoutAFollowingNoun() {
        let noun = cues(["Our", "content", "editors", "met"], target: 1, targetClass: "noun", nextClass: "noun")
        let adjective = [
            cues(["She", "seemed", "content", "watching"], target: 2, targetClass: "adjective", nextClass: "verb"),
            cues(["They", "were", "content"], target: 2, targetClass: "adjective", gap: ""),
        ]

        XCTAssertEqual(chooseReading(noun, in: contentReadings, fallback: contentReadings[0]), contentReadings[0])
        for example in adjective {
            XCTAssertEqual(chooseReading(example, in: contentReadings, fallback: contentReadings[1]), contentReadings[1])
        }
    }

    func testCloseUsesTheAdjectiveReadingForAVerbTagBeforeTo() {
        let verbBeforeTo = cues(["They", "sat", "close", "to", "the", "gate"], target: 2, targetClass: "verb", gap: "\n")
        let verbBeforeThe = cues(["I", "went", "to", "close", "the", "door"], target: 3, targetClass: "verb")
        let adjectiveBeforeTo = cues(["They", "sat", "close", "to", "the", "gate"], target: 2, targetClass: "adjective")

        XCTAssertEqual(chooseReading(verbBeforeTo, in: closeReadings, fallback: closeReadings[1]), closeReadings[0])
        XCTAssertEqual(chooseReading(verbBeforeThe, in: closeReadings, fallback: closeReadings[1]), closeReadings[1])
        XCTAssertEqual(chooseReading(adjectiveBeforeTo, in: closeReadings, fallback: closeReadings[0]), closeReadings[0])
    }

    func testRefuseUsesTheVerbReadingForANounTagBeforeTo() {
        let nounBeforeTo = cues(["Both", "refuse", "to", "leave"], target: 1, targetClass: "noun")
        let nounBeforeWas = cues(["The", "refuse", "was", "collected"], target: 1, targetClass: "noun")
        let verbBeforeTo = cues(["Both", "refuse", "to", "leave"], target: 1, targetClass: "verb")

        XCTAssertEqual(chooseReading(nounBeforeTo, in: refuseReadings, fallback: refuseReadings[0]), refuseReadings[1])
        XCTAssertEqual(chooseReading(nounBeforeWas, in: refuseReadings, fallback: refuseReadings[0]), refuseReadings[0])
        XCTAssertEqual(chooseReading(verbBeforeTo, in: refuseReadings, fallback: refuseReadings[1]), refuseReadings[1])
    }

    func testTagCorrectionsRequireAnExistingReadingAndAWhitespaceGap() {
        let examples: [(words: [String], tag: String, nextTag: String?, readings: [PronunciationGroup], original: Int)] = [
            (["Our", "content", "editors", "met"], "adjective", "noun", contentReadings, 1),
            (["Stay", "close", "to", "me"], "verb", "preposition", closeReadings, 1),
            (["Both", "refuse", "to", "leave"], "noun", nil, refuseReadings, 0),
        ]

        for example in examples {
            let adjacent = cues(example.words, target: 1, targetClass: example.tag, nextClass: example.nextTag)
            XCTAssertNil(chooseReading(adjacent, in: example.readings, fallback: nil), example.words[1])

            for gap in [", ", ""] {
                let separated = cues(example.words, target: 1, targetClass: example.tag, nextClass: example.nextTag, gap: gap)
                let original = example.readings[example.original]
                XCTAssertEqual(chooseReading(separated, in: example.readings, fallback: original), original, example.words[1])
            }
        }
    }

    func testCloseAndRefuseKeepTheirReadingsWhenTheCorrectedGroupIsUnavailable() {
        let close = cues(["Stay", "close", "to", "me"], target: 1, targetClass: "verb")
        let otherAdjective = PronunciationGroup(label: "adjective", variants: [.init(accent: nil, ipa: "kləʊs")])
        let refuse = cues(["Both", "refuse", "to", "leave"], target: 1, targetClass: "noun")
        let sameSpellingInflection = PronunciationGroup(label: "past tense refuse", variants: refuseReadings[1].variants)

        XCTAssertEqual(chooseReading(close, in: closeReadings + [otherAdjective], fallback: closeReadings[1]), closeReadings[1])
        XCTAssertEqual(
            chooseReading(refuse, in: refuseReadings + [sameSpellingInflection], fallback: refuseReadings[0]),
            refuseReadings[0]
        )
    }

    func testImperativeReadingTakesPrecedenceOverTheContentCorrection() {
        let example = cues(["Please", "content", "the", "crowd"], target: 1, targetClass: "adjective", nextClass: "noun")
        let verb = PronunciationGroup(label: "verb", variants: contentReadings[1].variants)

        XCTAssertEqual(chooseReading(example, in: contentReadings + [verb], fallback: contentReadings[1]), verb)
    }

    // MARK: Tagger structure

    func testTagsMarkTheFirstWordOfEachSentence() throws {
        let text = "♫ Close your eyes! Open the door."
        let first = try XCTUnwrap(text.range(of: "Close"))
        let opening = try XCTUnwrap(text.range(of: "Open"))
        XCTAssertTrue(ReadingInContext.tags(of: first, in: text, language: "en").isFirstInSentence)
        XCTAssertTrue(ReadingInContext.tags(of: opening, in: text, language: "en").isFirstInSentence)
    }
}
