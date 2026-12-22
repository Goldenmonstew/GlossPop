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

    func testWindTakesTheReadingOfTheEntryThatListsThePartOfSpeechFirstAndSkipsWound() {
        let readings = [
            PronunciationGroup(label: "noun, verb", variants: [PronunciationVariant(accent: nil, ipa: "wɪnd")]),
            accentedReading("verb, noun", british: "wʌɪnd", american: "waɪnd"),
            PronunciationGroup(label: "past tense, past participle wound", variants: [PronunciationVariant(accent: nil, ipa: "waʊnd")]),
        ]

        XCTAssertEqual(ReadingInContext.group(for: "wind", headword: "wind", partOfSpeech: "noun", in: readings), readings[0])
        XCTAssertEqual(ReadingInContext.group(for: "Wind", headword: "wind", partOfSpeech: "verb", in: readings), readings[1])
        XCTAssertNil(ReadingInContext.group(for: "wind", headword: "wind", partOfSpeech: "past tense", in: readings))
        XCTAssertNil(ReadingInContext.group(for: "wound", headword: "wind", partOfSpeech: "verb", in: readings))

        let singleHeadwordReading = [readings[0], readings[2]]
        for partOfSpeech in ["verb", "noun"] {
            XCTAssertEqual(ReadingInContext.group(for: "wind", headword: "wind", partOfSpeech: partOfSpeech, in: singleHeadwordReading), readings[0])
        }
    }

    func testASharedPartOfSpeechListedFirstByBothOrNeitherEntryStaysUnspecified() {
        let row = [
            accentedReading("noun, verb", british: "rəʊ", american: "roʊ"),
            accentedReading("noun, verb", british: "raʊ", american: "raʊ"),
        ]
        let bass = [accentedReading("noun", british: "beɪs", american: "beɪs"), accentedReading("noun", british: "bas", american: "bæs")]
        let close = [
            accentedReading("adjective, adverb, noun", british: "kləʊs", american: "kloʊs"),
            accentedReading("verb, noun", british: "kləʊz", american: "kloʊz"),
        ]
        let content = [
            accentedReading("adjective, verb, noun", british: "kənˈtɛnt", american: "kənˈtɛnt"),
            accentedReading("noun", british: "ˈkɒntɛnt", american: "ˈkɑntɛnt"),
        ]

        for partOfSpeech in ["noun", "verb"] {
            XCTAssertNil(ReadingInContext.group(for: "row", headword: "row", partOfSpeech: partOfSpeech, in: row), partOfSpeech)
        }
        XCTAssertNil(ReadingInContext.group(for: "bass", headword: "bass", partOfSpeech: "noun", in: bass))
        XCTAssertNil(ReadingInContext.group(for: "close", headword: "close", partOfSpeech: "noun", in: close))
        XCTAssertEqual(ReadingInContext.group(for: "content", headword: "content", partOfSpeech: "noun", in: content), content[1])
        XCTAssertEqual(ReadingInContext.group(for: "content", headword: "content", partOfSpeech: "adjective", in: content), content[0])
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
            ("Lead", ["Singer", "role", "article", "guitar", "story", "time"], leadReadings, 0),
            ("Lead", ["pipe", "pipes", "poisoning", "paint", "pencil", "weights", "crystal"], leadReadings, 1),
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

    // MARK: Cues from the rest of the sentence

    private func tagged(_ words: [(String, String?)], target: Int) -> ReadingInContext.Cues {
        ReadingInContext.Cues(
            words: words.map { ReadingInContext.Cues.Word(text: $0.0, partOfSpeech: $0.1) }, targetIndex: target,
            gapFromPreviousWord: target == 0 ? "" : " ", gapToNextWord: target == words.count - 1 ? "" : " ",
            characterAfterNextWord: nil, followsPluralNoun: false
        )
    }

    private func sentence(_ text: String, target: Int, as partOfSpeech: String? = "verb") -> ReadingInContext.Cues {
        let words = text.split(separator: " ").map(String.init)
        return tagged(words.enumerated().map { ($1, $0 == target ? partOfSpeech : nil) }, target: target)
    }

    private let readReadings = [
        PronunciationGroup(label: "verb, noun", variants: [
            PronunciationVariant(accent: .british, ipa: "riːd"), PronunciationVariant(accent: .american, ipa: "rid"),
        ]),
        PronunciationGroup(label: "past tense, past participle read", variants: [PronunciationVariant(accent: nil, ipa: "red")]),
    ]

    func testReadIsReadInThePastAfterAPerfectOrPassiveOrWithAPastTimeWord() {
        let examples: [(String, Int)] = [
            ("I read the book yesterday", 1), ("I have read it", 2), ("Have you read it", 2), ("It was widely read", 3),
            ("She has already read it", 3), ("He read it last week", 1), ("I’ve read it", 1), ("It must be read", 3),
        ]
        for (text, target) in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings,
                                             cues: sentence(text, target: target), fallback: nil),
                readReadings[1], text
            )
        }
    }

    func testReadIsReadInThePresentAfterAModalOrToOrWithAPresentTimeWord() {
        let examples: [(String, Int)] = [
            ("I will read it tomorrow", 2), ("I want to read it", 3), ("Don't read it", 1), ("Please read the text", 1),
            ("Did you read it", 2), ("I read every day", 1), ("Can you read this", 2),
        ]
        for (text, target) in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings,
                                             cues: sentence(text, target: target), fallback: nil),
                readReadings[0], text
            )
        }
    }

    func testReadKeepsTheFallbackWhenNothingTellsTheTenseOrItIsANoun() {
        let examples: [(String, Int, String?)] = [
            ("I read books", 1, "verb"), ("They read it yesterday and will read it tomorrow", 1, "verb"),
            ("It was a good read", 4, "noun"), ("Read by millions", 0, "verb"), ("I just read the last page", 2, "verb"),
            ("They read the next chapter", 1, "verb"), ("Not read yet", 1, "verb"), ("Read", 0, "verb"),
        ]
        for (text, target, partOfSpeech) in examples {
            XCTAssertNil(
                ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings,
                                             cues: sentence(text, target: target, as: partOfSpeech), fallback: nil),
                text
            )
        }
    }

    func testReadIsReadInThePresentInAnOrderAndAfterAContractedAuxiliaryOrACausative() {
        let examples: [(String, Int)] = [
            ("Read it", 0), ("Read the last page", 0), ("Read what I sent yesterday", 0), ("Always read the label", 1),
            ("Can’t he read", 2), ("Didn't she read it", 2), ("Did n't she read it", 3), ("Let it read the file", 2),
            ("Make it read the disk", 2), ("I heard him read it", 3),
        ]
        for (text, target) in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings,
                                             cues: sentence(text, target: target), fallback: nil),
                readReadings[0], text
            )
        }
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings,
                                         cues: sentence("Haven't you read it", target: 2), fallback: nil),
            readReadings[1]
        )
    }

    /// "Well, read it." and "Here it is: read the instructions."
    func testAWordPartedFromTheOneBeforeByPunctuationIsNotReadByIt() {
        for (text, gap) in [("Well read it", ", "), ("it is read the instructions", ": ")] {
            let words = text.split(separator: " ").map(String.init)
            let target = words.firstIndex(of: "read")!
            let cues = ReadingInContext.Cues(
                words: words.map { ReadingInContext.Cues.Word(text: $0, partOfSpeech: $0 == "read" ? "verb" : nil) },
                targetIndex: target, gapFromPreviousWord: gap, gapToNextWord: " ", characterAfterNextWord: nil,
                followsPluralNoun: false
            )
            XCTAssertNil(ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings, cues: cues, fallback: nil), text)
        }
        let invalid = ReadingInContext.Cues(
            words: [("An", "determiner"), ("invalid", "adjective"), ("has", "verb")].map {
                ReadingInContext.Cues.Word(text: $0.0, partOfSpeech: $0.1)
            },
            targetIndex: 1, gapFromPreviousWord: " ", gapToNextWord: ", ", characterAfterNextWord: nil, followsPluralNoun: false
        )
        XCTAssertNil(ReadingInContext.correctedPartOfSpeech(in: invalid), "“An invalid, expired token”")
    }

    /// "Read yesterday" on a message, and "Well, just read it" with the comma before the adverb.
    func testReadWithoutAnOrderOrAfterACommaFurtherBack() {
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings, cues: sentence("Read yesterday", target: 0), fallback: nil),
            readReadings[1]
        )
        let cues = ReadingInContext.Cues(
            words: [("Well", false), ("just", true), ("read", false), ("it", false)].map {
                ReadingInContext.Cues.Word(text: $0.0, partOfSpeech: $0.0 == "read" ? "verb" : nil, followsPunctuation: $0.1)
            },
            targetIndex: 2, gapFromPreviousWord: " ", gapToNextWord: " ", characterAfterNextWord: nil, followsPluralNoun: false
        )
        XCTAssertNil(ReadingInContext.chooseGroup(for: "read", headword: "read", in: readReadings, cues: cues, fallback: nil))
    }

    func testAWordAfterThereIsIsANoun() {
        let existential = tagged([("There", nil), ("is", "verb"), ("content", "adjective"), ("on", "preposition")], target: 2)
        XCTAssertEqual(ReadingInContext.correctedPartOfSpeech(in: existential), "noun")
        let modifier = tagged([("There", nil), ("is", "verb"), ("minute", "adjective"), ("detail", "noun")], target: 2)
        XCTAssertNil(ReadingInContext.correctedPartOfSpeech(in: modifier))
    }

    /// "There is lead in the water", "This is content." but "They are content" and "I am content with it".
    func testANounThatNeedsNoArticleStaysANounAfterBe() {
        for (words, target) in [
            (["There", "is", "lead", "in"], 2), (["The", "pipe", "is", "lead"], 3), (["This", "is", "content"], 2),
            (["There", "is", "content", "on"], 2), (["The", "focus", "is", "content"], 3),
        ] {
            let cues = tagged(words.enumerated().map { ($1, $0 == target ? "noun" : nil) }, target: target)
            XCTAssertNil(ReadingInContext.correctedPartOfSpeech(in: cues), words.joined(separator: " "))
        }
        for (words, target) in [(["They", "are", "content"], 2), (["The", "king", "is", "content", "with"], 3)] {
            let cues = tagged(words.enumerated().map { ($1, $0 == target ? "noun" : nil) }, target: target)
            XCTAssertEqual(ReadingInContext.correctedPartOfSpeech(in: cues), "adjective", words.joined(separator: " "))
        }
    }

    func testAWordEndingItsPhraseAfterBeIsAnAdjective() {
        let minute = [
            accentedReading("noun, verb", british: "ˈmɪnɪt", american: "ˈmɪnət"),
            accentedReading("adjective", british: "mʌɪˈnjuːt", american: "maɪˈnut"),
        ]
        let adjective = [
            tagged([("The", "determiner"), ("changes", "noun"), ("were", "verb"), ("minute", "noun")], target: 3),
            tagged([("so", "adverb"), ("minute", "noun"), ("that", "conjunction")], target: 1),
        ]
        for cues in adjective {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "minute", headword: "minute", in: minute, cues: cues, fallback: minute[0]),
                minute[1]
            )
        }
        let noun = [
            tagged([("Wait", "verb"), ("a", "determiner"), ("minute", "noun")], target: 2),
            tagged([("It", "pronoun"), ("is", "verb"), ("minute", "noun"), ("hands", "noun")], target: 2),
        ]
        for cues in noun {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: "minute", headword: "minute", in: minute, cues: cues, fallback: minute[0]),
                minute[0]
            )
        }
    }

    func testAWordBetweenADeterminerAndAVerbIsANoun() {
        let invalid = [
            accentedReading("noun, verb", british: "ˈɪnvəlɪd", american: "ˈɪnvələd"),
            accentedReading("adjective", british: "ɪnˈvalɪd", american: "ɪnˈvæləd"),
        ]
        let subject = tagged([("The", "determiner"), ("invalid", "adjective"), ("was", "verb"), ("taken", "verb")], target: 1)
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "invalid", headword: "invalid", in: invalid, cues: subject, fallback: invalid[1]),
            invalid[0]
        )
        let modifier = tagged([("The", "determiner"), ("invalid", "adjective"), ("passwords", "noun")], target: 1)
        XCTAssertEqual(
            ReadingInContext.chooseGroup(for: "invalid", headword: "invalid", in: invalid, cues: modifier, fallback: invalid[1]),
            invalid[1]
        )
    }

    func testPrecedingWordsTellBowBassAndRowApart() {
        let bow = [
            accentedReading("noun, verb", british: "bəʊ", american: "boʊ"),
            accentedReading("verb, noun", british: "baʊ", american: "baʊ"),
        ]
        let bass = [accentedReading("noun", british: "beɪs", american: "beɪs"), accentedReading("noun", british: "bas", american: "bæs")]
        let row = [
            accentedReading("noun, verb", british: "rəʊ", american: "roʊ"),
            accentedReading("noun, verb", british: "raʊ", american: "raʊ"),
        ]
        let examples: [(String, Int, [PronunciationGroup], Int)] = [
            ("He took a bow", 3, bow, 1), ("a deep bow", 2, bow, 1), ("a silk bow", 2, bow, 0),
            ("We caught a sea bass", 4, bass, 1), ("a double bass", 2, bass, 0), ("the bass guitar", 1, bass, 0),
            ("We sat in the front row", 5, row, 0), ("three wins in a row", 4, row, 0), ("They had a row", 3, row, 1),
            ("a blazing row", 2, row, 1), ("a row of houses", 1, row, 0),
        ]
        for (text, target, readings, expected) in examples {
            XCTAssertEqual(
                ReadingInContext.chooseGroup(for: text.split(separator: " ").map(String.init)[target], headword: "x",
                                             in: readings, cues: sentence(text, target: target, as: "noun"), fallback: nil),
                readings[expected], text
            )
        }
        XCTAssertNil(
            ReadingInContext.chooseGroup(for: "row", headword: "row", in: row,
                                         cues: sentence("We row a boat", target: 1, as: "verb"), fallback: nil)
        )
    }

    // MARK: Words beside the target

    private func readings(_ groups: (label: String, british: String)...) -> [PronunciationGroup] {
        groups.map { PronunciationGroup(label: $0.label, variants: [PronunciationVariant(accent: .british, ipa: $0.british)]) }
    }

    /// Cues from words written with their tags, the target in brackets: "the/determiner [arms/noun] race/noun". A
    /// comma after a word parts it from the next one, and "_" stands for a word without a tag.
    private func cues(_ text: String, afterPlural: Bool = false, endsWithStop: Bool = true) -> ReadingInContext.Cues {
        var words: [ReadingInContext.Cues.Word] = [], target = 0, commas: Set<Int> = []
        for (index, token) in text.split(separator: " ").enumerated() {
            var token = String(token)
            if token.hasSuffix(",") { commas.insert(index); token = String(token.dropLast()) }
            if token.hasPrefix("[") { target = index; token = String(token.dropFirst().dropLast()) }
            let parts = token.split(separator: "/").map(String.init)
            words.append(.init(text: parts[0], partOfSpeech: parts[1] == "_" ? nil : parts[1], followsPunctuation: commas.contains(index - 1)))
        }
        return ReadingInContext.Cues(
            words: words, targetIndex: target,
            gapFromPreviousWord: target == 0 ? "" : commas.contains(target - 1) ? ", " : " ",
            gapToNextWord: target == words.count - 1 ? "" : commas.contains(target) ? ", " : " ",
            characterAfterNextWord: nil, followsPluralNoun: afterPlural, endsWithStop: endsWithStop
        )
    }

    private let nounAndVerb = [
        PronunciationGroup(label: "noun", variants: [PronunciationVariant(accent: .british, ipa: "ˈkɒntrakt")]),
        PronunciationGroup(label: "verb", variants: [PronunciationVariant(accent: .british, ipa: "kənˈtrakt")]),
    ]
    private let adjectiveAndVerb = [
        PronunciationGroup(label: "adjective", variants: [PronunciationVariant(accent: .british, ipa: "ˈanɪmət")]),
        PronunciationGroup(label: "verb", variants: [PronunciationVariant(accent: .british, ipa: "ˈanɪmeɪt")]),
    ]

    private func assertNeighbours(
        _ text: String, afterPlural: Bool = false, endsWithStop: Bool = true, in groups: [PronunciationGroup], say expected: String?,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            ReadingInContext.partOfSpeechFromNeighbours(
                in: cues(text, afterPlural: afterPlural, endsWithStop: endsWithStop), groups: groups
            ), expected, text, line: line
        )
    }

    func testAWordAfterAPluralSubjectIsItsVerb() {
        for text in [
            "metals/noun [contract/noun] when/pronoun they/pronoun cool/verb",
            "teachers/noun [contract/noun] the/determiner work/noun", "nurses/noun [contract/noun] it/pronoun",
            "colours/noun [contract/noun] well/adverb", "cows/adjective [contract/adjective] grass/noun slowly/adverb",
            "residents/noun [contract/noun] to/preposition the/determiner plan/noun",
            "in/preposition winter/noun, metals/noun [contract/noun] slowly/adverb",
            "muscles/noun [contract/noun] and/conjunction relax/verb", "shops/noun [discount/noun] old/adjective stock/noun",
            "students/noun [protest/noun] against/preposition rising/verb fees/noun",
            "users/noun [upload/adjective] photos/noun and/conjunction videos/noun",
            "metals/noun [conduct/noun] heat/noun better/adverb than/preposition wood/noun",
            "do/verb these/determiner colours/noun [contrast/noun] enough/adverb", "why/pronoun do/verb teenagers/noun [rebel/noun]",
        ] {
            assertNeighbours(text, afterPlural: true, in: nounAndVerb, say: "verb")
        }
        assertNeighbours("judges/noun [deliberate/adjective] in/preposition private/adjective", afterPlural: true, in: adjectiveAndVerb, say: "verb")
        // The past of another verb, spelt differently, does not matter.
        let wind = readings(("noun, verb", "wɪnd"), ("verb, noun", "wʌɪnd"), ("past tense, past participle wound", "waʊnd"))
        assertNeighbours("these/determiner roads/noun [wind/noun] through/preposition the/determiner hills/noun", afterPlural: true, in: wind, say: "verb")
        let wound = readings(("noun, verb", "wuːnd"), ("", "waʊnd"))
        assertNeighbours("devices/noun [wound/noun] with/preposition wire/noun", afterPlural: true, in: wound, say: nil)
        assertNeighbours("the/determiner sailors/noun [wound/verb] the/determiner rope/noun", afterPlural: true, in: wound, say: nil)
    }

    /// No noun is followed by "him" or "them", nor by "her" or "it" where nothing or a comma comes next.
    func testAWordBeforeAnObjectPronounIsAVerb() {
        for text in ["the/determiner news/noun [contract/noun] her/pronoun", "the/determiner delay/noun [contract/noun] it/pronoun",
                     "the/determiner news/noun [contract/noun] her/pronoun, so/conjunction she/pronoun left/verb",
                     "did/verb the/determiner noise/noun [contract/noun] them/pronoun", "music/noun to/preposition [entrance/noun] us/pronoun",
                     "the/determiner choir/noun [conduct/noun] themselves/pronoun well/adverb"] {
            assertNeighbours(text, in: nounAndVerb, say: "verb")
        }
        for text in ["the/determiner [contract/noun] her/determiner lawyer/noun wrote/verb", "the/determiner [contract/noun] it/pronoun signed/verb",
                     "the/determiner present/adjective [contract/noun] you/pronoun", "ran/verb project/noun [contract/noun] us/pronoun",
                     "is/verb the/determiner [suspect/noun] him/pronoun", "is/verb this/determiner [record/noun] it/pronoun",
                     "that/determiner [record/noun] me/pronoun and/conjunction Tom/noun made/verb"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
        // A pronoun may only stress another word.
        for text in ["i/pronoun signed/verb the/determiner [contract/noun] myself/pronoun", "check/verb the/determiner [record/noun] yourself/pronoun",
                     "they/pronoun built/verb the/determiner [console/noun] themselves/pronoun", "we/pronoun made/verb [progress/noun] ourselves/pronoun",
                     "the/determiner [contract/noun] itself/pronoun was/verb fair/adjective"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
    }

    /// "Did this upset you?" needs a verb; "Did this project work?" may have "work" for one.
    func testAQuestionNeedsAVerb() {
        for text in ["did/verb this/determiner [upset/noun] you/pronoun", "does/verb this/determiner [record/noun] audio/noun",
                     "will/verb this/determiner [increase/noun] the/determiner price/noun", "does/verb this/determiner [use/noun] much/adjective battery/noun",
                     "does/verb this/determiner [conflict/noun] with/preposition it/pronoun", "did/verb she/pronoun [contest/noun] that/determiner",
                     "did/verb n't/adverb it/pronoun [upset/noun] him/pronoun", "did/verb anyone/pronoun [object/noun]",
                     "does/verb your/determiner phone/noun [record/noun] calls/noun", "let/verb them/pronoun [record/noun]"] {
            assertNeighbours(text, in: nounAndVerb, say: "verb")
        }
        for text in ["did/verb this/determiner [project/noun] work/noun", "will/verb this/determiner [contract/noun] end/noun",
                     "could/verb this/determiner [increase/noun] more/adjective than/preposition double/noun",
                     "do/verb this/determiner [survey/noun] the/determiner right/adjective way/noun",
                     "did/verb this/determiner [contract/noun] the/determiner club/noun wants/verb pass/verb",
                     "does/verb the/determiner [record/noun] matter/noun", "let/verb this/determiner [record/noun] be/verb"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
        let present = readings(("adjective, noun", "ˈprɛznt"), ("verb", "prɪˈzɛnt"))
        assertNeighbours("did/verb anyone/pronoun [present/noun] object/noun", in: present, say: nil)
    }

    func testTheSecondHalfOfACompoundAfterAPluralIsNotAVerb() {
        for text in [
            // "The players contract the club offered was short"
            "the/determiner players/noun [contract/noun] the/determiner club/noun offered/verb was/verb short/adjective",
            "the/determiner players/noun [contract/noun] soon/adverb expired/verb",
            "the/determiner sales/noun [contract/noun] when/pronoun signed/verb",
            "goods/noun [contract/noun] in/preposition Europe/noun", "metres/noun [contract/noun] holder/noun",
            // "She read the drivers contract on Monday", "After the metals contract the firm grew"
            "she/pronoun read/verb the/determiner drivers/noun [contract/noun] on/preposition Monday/noun",
            "after/preposition the/determiner metals/noun [contract/noun] the/determiner firm/noun",
            "players/noun [contract/noun] of/preposition employment/noun", "the/determiner players/noun [contract/noun]",
            // "Will the arms contract last?", "Did the players contract expire?"
            "will/verb the/determiner arms/noun [contract/noun] last/adjective", "did/verb the/determiner players/noun [contract/noun] expire/verb",
            // "Returns object names", "Switches replay protection on", "Returns object if found"
            "returns/noun [object/noun] names/noun", "switches/noun [replay/noun] protection/noun on/preposition",
            "returns/noun [object/noun] if/preposition found/verb",
        ] {
            assertNeighbours(text, afterPlural: true, in: nounAndVerb, say: nil)
        }
        for text in ["the/determiner players/noun [contract/noun] ends/noun soon/adverb", "our/determiner drivers/noun [contract/noun] needs/noun work/noun",
                     "the/determiner sales/noun [contract/noun] this/determiner year/noun, which/pronoun we/pronoun signed/verb, was/verb fair/adjective",
                     "saves/noun [progress/noun] every/determiner five/_ minutes/noun",
                     "did/verb the/determiner players/noun [contract/noun] last/adverb"] {
            assertNeighbours(text, afterPlural: true, in: nounAndVerb, say: nil)
        }
        // A heading has no full stop.
        assertNeighbours("rebels/noun [contract/noun] deal/noun", afterPlural: true, endsWithStop: false, in: nounAndVerb, say: nil)
        assertNeighbours("metal/noun [contract/noun] when/pronoun it/pronoun cools/verb", in: nounAndVerb, say: nil)
        // "The parents protest and pay were discussed"
        assertNeighbours("the/determiner parents/noun [protest/noun] and/conjunction were/verb heard/verb", afterPlural: true, in: nounAndVerb, say: nil)
    }

    func testAnotherVerbMakesTheWordAfterAPluralANoun() {
        for text in ["the/determiner arms/noun [contract/noun] was/verb signed/verb", "arms/noun [export/noun] is/verb banned/verb",
                     "the/determiner arms/noun [export/noun] ban/noun was/verb lifted/verb",
                     "the/determiner sports/noun [record/noun] still/adverb stands/verb",
                     "he/pronoun said/verb the/determiner sales/noun [contract/noun] was/verb ready/adjective"] {
            assertNeighbours(text, afterPlural: true, in: nounAndVerb, say: "noun")
        }
        // "The files users upload are scanned", "The goods the ships transport are heavy", "What banks record is private",
        // "The services use data stored here", "Teachers record marks pupils have earned", "That prices increase is
        // obvious", "The analysts project growth will slow", "If sales increase will they hire?"
        for text in ["the/determiner files/noun users/noun [upload/noun] are/verb scanned/verb",
                     "the/determiner goods/noun the/determiner ships/noun [transport/noun] are/verb heavy/adjective",
                     "what/pronoun banks/noun [record/noun] is/verb private/adjective",
                     "the/determiner photos/noun that/preposition users/noun [upload/noun] are/verb small/adjective",
                     "the/determiner services/noun [use/noun] data/noun stored/verb here/adverb",
                     "teachers/noun [record/noun] marks/noun have/verb", "that/preposition prices/noun [increase/noun] is/verb obvious/adjective",
                     "that/preposition sales/noun [increase/noun] is/verb obvious/adjective",
                     "the/determiner analysts/noun [project/noun] growth/noun will/verb slow/verb",
                     "if/preposition sales/noun [increase/noun] will/verb they/pronoun hire/verb"] {
            assertNeighbours(text, afterPlural: true, in: nounAndVerb, say: nil)
        }
    }

    func testAnAdjectiveMayFollowAPluralNoun() {
        let present = readings(("adjective, noun", "ˈprɛznt"), ("verb", "prɪˈzɛnt"))
        assertNeighbours("the/determiner people/noun [present/noun] when/pronoun it/pronoun began/verb", afterPlural: true, in: present, say: nil)
        // The tagger took "sat" for a noun.
        assertNeighbours("the/determiner members/noun [present/adjective] sat/noun down/_", afterPlural: true, in: present, say: nil)
        assertNeighbours("the/determiner people/noun [present/noun] this/determiner morning/noun, however/adverb, left/verb",
                         afterPlural: true, in: present, say: nil)
    }

    func testAWordAfterASubjectPronounIsAVerb() {
        for text in ["they/pronoun [contract/adjective] water/noun", "i/pronoun [contract/noun] to/preposition that/determiner",
                     "do/verb they/pronoun [contract/noun] it/pronoun", "the/determiner trouble/noun is/verb they/pronoun [conflict/noun]",
                     "songs/noun i/pronoun [record/noun] are/verb sad/adjective"] {
            assertNeighbours(text, in: nounAndVerb, say: "verb")
        }
        // "Are they record sales?", "We graduate students are poor", "you content editors", "they, content with it"
        for text in ["are/verb they/pronoun [contract/noun] workers/noun",
                     "we/pronoun [contract/noun] workers/noun are/verb poor/adjective",
                     "you/pronoun [contract/noun] workers/noun need/verb help/noun",
                     "they/pronoun, [contract/noun] with/preposition it/pronoun", "a/determiner type/noun I/pronoun [defect/noun]"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
        // "I" may count a phase or a war.
        for text in ["the/determiner Phase/noun I/pronoun [contract/verb] ended/verb", "World/noun War/noun I/pronoun [conflict/verb] zones/noun",
                     "her/determiner Act/noun I/pronoun [entrance/verb]"] {
            assertNeighbours(text, in: nounAndVerb, say: "noun")
        }
    }

    /// "Are they content?" has its verb already, and nothing but an adjective fits; the tagger's verb in "The problem is
    /// they live far away" stands.
    func testAWordAfterBeAndItsSubjectIsAnAdjective() {
        let content = readings(("adjective, verb, noun", "kənˈtɛnt"), ("noun", "ˈkɒntɛnt")), live = readings(("verb", "lɪv"), ("adjective, adverb", "lʌɪv"))
        for text in ["are/verb they/pronoun [content/noun]", "were/verb n't/adverb they/pronoun [content/noun] with/preposition it/pronoun",
                     "nor/conjunction were/verb they/pronoun [content/noun]"] {
            assertNeighbours(text, in: content, say: "adjective")
        }
        assertNeighbours("are/verb they/pronoun [content/noun] editors/noun", in: content, say: nil)
        assertNeighbours("is/verb it/pronoun [content/adjective] or/conjunction not/adverb", in: content, say: "noun")
        assertNeighbours("is/verb it/pronoun [content/adjective] with/preposition that/determiner", in: content, say: nil)
        for text in ["is/verb it/pronoun [live/verb]", "is/verb this/determiner show/noun [live/verb]", "were/verb we/pronoun [live/verb] on/preposition air/noun"] {
            assertNeighbours(text, in: live, say: "adjective")
        }
        for text in ["the/determiner problem/noun is/verb they/pronoun [live/verb] far/adverb away/adverb",
                     "is/verb the/determiner house/noun people/noun [live/verb] in/preposition old/adjective"] {
            assertNeighbours(text, in: live, say: nil)
        }
        // "this" as in "so"
        let upset = readings(("verb", "ˌʌpˈsɛt"), ("noun", "ˈʌpsɛt"), ("adjective", "ˌʌpˈsɛt"))
        assertNeighbours("why/pronoun are/verb you/pronoun this/determiner [upset/noun] about/preposition it/pronoun", in: upset, say: "adjective")
        assertNeighbours("nobody/pronoun saw/verb this/determiner [upset/noun] coming/verb", in: upset, say: nil)
        // An adverb with a reading of its own: "Is it overall a success?"
        let overall = readings(("adjective, noun", "ˈəʊvərɔːl"), ("adverb", "ˌəʊvərˈɔːl"))
        assertNeighbours("is/verb it/pronoun [overall/verb] a/determiner success/noun", in: overall, say: nil)
    }

    /// Only live lives are lived.
    func testLivingALifeIsTheVerb() {
        let live = readings(("verb", "lɪv"), ("adjective, adverb", "lʌɪv"))
        for text in ["some/determiner [live/adjective] quiet/adjective lives/noun", "let/verb her/determiner [live/adjective] life/noun her/determiner way/noun",
                     "some/determiner [live/adjective] miles/noun away/adverb"] {
            assertNeighbours(text, in: live, say: "verb")
        }
        for text in ["some/determiner [live/adjective] music/noun", "a/determiner [live/adjective] life/noun drawing/noun class/noun",
                     "some/determiner [live/adjective] miles/noun davis/noun songs/noun"] {
            assertNeighbours(text, in: live, say: nil)
        }
        assertNeighbours("they/pronoun [live/verb] stream/verb every/determiner match/noun", in: live, say: "adjective")
        assertNeighbours("can/verb you/pronoun [project/verb] manage/verb this/determiner", in: nounAndVerb, say: "noun")
    }

    /// "to" opens an infinitive after "began" or "want"; after "access" or "exposed" it goes with a noun.
    func testToOpensAnInfinitiveOnlyAfterSomeWords() {
        for text in ["he/pronoun began/verb to/preposition [mouth/noun] the/determiner words/noun", "how/pronoun to/preposition [house/noun] them/pronoun"] {
            assertNeighbours(text, in: nounAndVerb, say: "verb")
        }
        for text in ["access/noun to/preposition [content/noun] every/determiner week/noun", "access/noun to/preposition [content/noun] the/determiner user/noun owns/verb",
                     "agreed/verb to/preposition [contract/noun] changes/noun", "back/adverb to/preposition [work/noun] in/preposition May/noun",
                     "she/pronoun was/verb led/verb to/preposition [suspect/verb] it/pronoun", "leads/verb to/preposition [record/verb] sales/noun"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
        for text in ["exposed/verb to/preposition [conflict/verb] every/determiner day/noun", "subjected/verb to/preposition [abuse/verb]",
                     "the/determiner talks/noun led/verb to/preposition [conflict/verb] this/determiner week/noun",
                     "it/pronoun was/verb put/verb to/preposition [use/verb] this/determiner morning/noun"] {
            assertNeighbours(text, in: nounAndVerb, say: "noun")
        }
    }

    func testAWordTheDictionaryKnowsAsNoNounIsAnAdjectiveBeforeOne() {
        for text in ["an/determiner [animate/noun] thing/noun", "a/determiner very/adverb [animate/noun] talk/noun",
                     "of/preposition [animate/noun] things/noun", "it/pronoun was/verb soft/adjective and/conjunction [animate/noun]"] {
            assertNeighbours(text, in: adjectiveAndVerb, say: "adjective")
        }
        // "Some animate old photos", "These animate quiet scenes", "apps that animate old photos" and "stay calm and
        // animate it" may have a verb there; "the animate command" is called by it.
        for text in ["the/determiner [animate/noun] command/noun", "to/preposition [animate/noun] things/noun",
                     "some/determiner [animate/noun] old/adjective photos/noun", "these/determiner [animate/noun] quiet/adjective scenes/noun",
                     "apps/noun that/preposition [animate/noun] old/adjective photos/noun", "her/determiner [animate/noun] photos/noun",
                     "they/pronoun quickly/adverb [animate/verb] things/noun", "of/preposition [animate/verb] things/noun",
                     "stay/verb calm/adjective and/conjunction [animate/verb] it/pronoun",
                     "calm/adjective and/conjunction [animate/noun] the/determiner scene/noun",
                     "in/preposition the/determiner north/adjective [animate/noun] milk/noun"] {
            assertNeighbours(text, in: adjectiveAndVerb, say: nil)
        }
        assertNeighbours("the/determiner [contract/noun] price/noun", in: nounAndVerb, say: nil)
    }

    func testAWordThatClosesADeterminersPhraseIsANoun() {
        for text in ["a/determiner weekly/adjective [digest/adjective] of/preposition the/determiner news/noun",
                     "a/determiner [rewrite/verb] followed/verb", "a/determiner complete/adjective [rewrite/verb]",
                     "the/determiner [digest/adjective] format/noun", "my/determiner [record/verb]",
                     "will/verb this/determiner [contract/verb] be/verb long/adjective", "is/verb this/determiner [upgrade/verb] free/adjective",
                     "note/verb that/preposition [reuse/verb] of/preposition it/pronoun is/verb unsafe/adjective"] {
            assertNeighbours(text, in: nounAndVerb, say: "noun")
        }
        // "The French object to it", "A few object to it", "Those object to it", "Let her record it"
        for text in ["the/determiner French/adjective [object/verb] to/preposition it/pronoun",
                     "a/determiner few/adjective [object/verb] to/preposition it/pronoun",
                     "those/determiner [object/verb] to/preposition it/pronoun", "the/determiner elderly/adjective [digest/adjective] food/noun slowly/adverb",
                     "let/verb her/determiner [record/verb] it/pronoun", "a/determiner friend/noun of/preposition his/determiner [object/verb] to/preposition it/pronoun",
                     "will/verb this/determiner [increase/verb] the/determiner price/noun", "we/pronoun each/determiner [record/verb] it/pronoun",
                     "the/determiner man/noun they/pronoun [suspect/verb] of/preposition theft/noun"] {
            assertNeighbours(text, in: nounAndVerb, say: nil)
        }
        let upset = readings(("verb", "ˌʌpˈsɛt"), ("noun", "ˈʌpsɛt"), ("adjective", "ˌʌpˈsɛt"))
        assertNeighbours("had/verb a/determiner stomach/noun [upset/adjective]", in: upset, say: "noun")
        assertNeighbours("made/verb his/determiner stomach/noun [upset/adjective]", in: upset, say: nil)
        assertNeighbours("left/verb a/determiner man/noun [upset/adjective]", in: upset, say: nil)
        assertNeighbours("got/verb a/determiner little/adjective [upset/verb]", in: upset, say: nil)
        assertNeighbours("seen/verb him/pronoun this/determiner [upset/adjective]", in: upset, say: nil)
        let arithmetic = readings(("noun", "əˈrɪθmətɪk"), ("adjective", "ˌarɪθˈmɛtɪk"))
        assertNeighbours("the/determiner [arithmetic/adjective] of/preposition it/pronoun", in: arithmetic, say: "noun")
        assertNeighbours("the/determiner [arithmetic/adjective] mean/noun", in: arithmetic, say: nil)
    }

    func testNeighboursOnlySuggestAReadingTheDictionaryHas() {
        // Two nouns: neither the duty nor the musical note is meant in "the do statement".
        assertNeighbours("the/determiner [do/verb] statement/noun", in: readings(("verb, noun", "duː"), ("noun", "dəʊ")), say: nil)
        assertNeighbours("they/pronoun [animate/noun] water/noun", in: readings(("noun", "a"), ("adjective", "b")), say: nil)
        assertNeighbours("they/pronoun [record/verb] it/pronoun", in: nounAndVerb, say: nil)
        // "we present-day people"
        let hyphenated = ReadingInContext.Cues(
            words: [.init(text: "we", partOfSpeech: "pronoun"), .init(text: "record", partOfSpeech: "noun"), .init(text: "day", partOfSpeech: "noun")],
            targetIndex: 1, gapFromPreviousWord: " ", gapToNextWord: "-", characterAfterNextWord: nil, followsPluralNoun: false
        )
        XCTAssertNil(ReadingInContext.partOfSpeechFromNeighbours(in: hyphenated, groups: nounAndVerb))
    }

    private let minuteReadings = [
        PronunciationGroup(label: "noun, verb", variants: [PronunciationVariant(accent: .british, ipa: "ˈmɪnɪt")]),
        PronunciationGroup(label: "adjective", variants: [PronunciationVariant(accent: .british, ipa: "mʌɪˈnjuːt")]),
    ]

    func testMinuteBeforeSomethingTinyIsAnAdjective() {
        for text in ["full/adjective of/preposition [minute/noun] particles/noun", "in/preposition [minute/noun] detail/noun",
                     "every/determiner [minute/noun] detail/noun", "a/determiner [minute/noun] chance/noun",
                     "into/preposition [minute/noun] tatters/noun", "[minute/noun] insects/noun swarm/verb",
                     "the/determiner [minute/noun] changes/noun in/preposition pressure/noun",
                     "tiny/adjective, [minute/noun] particles/noun"] {
            assertNeighbours(text, in: minuteReadings, say: "adjective")
        }
    }

    func testMinuteOfTimeStaysANoun() {
        for text in ["the/determiner [minute/noun] hand/noun", "a/determiner five/_ [minute/noun] walk/noun",
                     "a/determiner 30/_ [minute/noun] break/noun", "last/adjective [minute/noun] changes/noun",
                     "ten/_ [minute/noun] details/noun", "the/determiner [minute/noun] Tom/noun arrived/verb",
                     "wait/verb a/determiner [minute/noun] John/noun", "the/determiner [minute/noun] changes/noun happen/verb",
                     "ten/_ pence/noun per/preposition [minute/noun] charges/noun",
                     "at/preposition [minute/noun] intervals/noun", "with/preposition [minute/noun] hands/noun",
                     "hour/noun to/preposition [minute/noun] results/noun", "every/determiner [minute/noun] counts/verb",
                     "every/determiner [minute/noun] changes/noun things/noun", "in/preposition a/determiner [minute/noun] changes/noun came/verb",
                     "after/preposition a/determiner [minute/noun] care/noun staff/noun came/verb",
                     "call/verb me/pronoun the/determiner [minute/noun] details/noun are/verb confirmed/verb"] {
            assertNeighbours(text, in: minuteReadings, say: nil)
        }
        let hyphenated = ReadingInContext.Cues(
            words: [.init(text: "five", partOfSpeech: nil), .init(text: "minute", partOfSpeech: "noun"), .init(text: "details", partOfSpeech: "noun")],
            targetIndex: 1, gapFromPreviousWord: "-", gapToNextWord: " ", characterAfterNextWord: nil, followsPluralNoun: false
        )
        XCTAssertNil(ReadingInContext.partOfSpeechFromNeighbours(in: hyphenated, groups: minuteReadings))
    }

    func testInvalidAtTheEndOfAnArticlesPhraseIsAPerson() {
        let invalid = readings(("noun, verb", "ˈɪnvəlɪd"), ("adjective", "ɪnˈvalɪd"))
        for text in ["he/pronoun was/verb a/determiner wartime/noun [invalid/adjective]", "she/pronoun was/verb an/determiner [invalid/adjective]",
                     "an/determiner aged/adjective [invalid/adjective] in/preposition a/determiner cot/noun",
                     "an/determiner [invalid/adjective] for/preposition years/noun", "as/preposition a/determiner war/noun [invalid/adjective]",
                     "a/determiner helpless/adjective [invalid/adjective], unable/adjective to/_ walk/verb",
                     "an/determiner elderly/adjective [invalid/adjective] lived/adjective upstairs/noun"] {
            assertNeighbours(text, in: invalid, say: "noun")
        }
        for text in ["it/pronoun is/verb [invalid/adjective]", "an/determiner [invalid/adjective] password/noun",
                     "an/determiner [invalid/adjective], expired/verb code/noun", "an/determiner [invalid/adjective] or/conjunction old/adjective code/noun",
                     "an/determiner [invalid/adjective] encoded/verb string/noun", "an/determiner [invalid/adjective] one/_",
                     "an/determiner [invalid/adjective] for/preposition loop/noun", "and/conjunction the/determiner second/adjective [invalid/adjective]",
                     "they/pronoun declared/verb the/determiner marriage/noun [invalid/adjective]",
                     "it/pronoun makes/verb a/determiner passport/noun [invalid/adjective]",
                     "it/pronoun was/verb a/determiner passport/noun [invalid/adjective] for/preposition travel/noun"] {
            assertNeighbours(text, in: invalid, say: nil)
        }
        // "an invalid (or expired) code", "an invalid/expired token"
        for gap in [" (", "/"] {
            let cues = ReadingInContext.Cues(
                words: [.init(text: "an", partOfSpeech: "determiner"), .init(text: "invalid", partOfSpeech: "adjective"),
                        .init(text: "expired", partOfSpeech: "verb", followsPunctuation: true), .init(text: "token", partOfSpeech: "noun")],
                targetIndex: 1, gapFromPreviousWord: " ", gapToNextWord: gap, characterAfterNextWord: nil, followsPluralNoun: false
            )
            XCTAssertNil(ReadingInContext.partOfSpeechFromNeighbours(in: cues, groups: invalid), gap)
        }
    }

    func testAFormInSNeedsAWordBesideItThatAllowsNoOther() {
        func partOfSpeech(_ text: String) -> String? {
            let cues = cues(text)
            return ReadingInContext.partOfSpeechOfFormInS(tags(cues.words[cues.targetIndex].partOfSpeech), cues: cues)
        }
        for text in ["he/pronoun [confines/verb] himself/pronoun", "it/pronoun [conflicts/verb] with/preposition that/determiner",
                     "this/determiner [conflicts/noun] with/preposition that/determiner", "the/determiner news/noun [upsets/noun] her/pronoun",
                     "the/determiner author/noun [confines/noun] himself/pronoun to/preposition facts/noun"] {
            XCTAssertEqual(partOfSpeech(text), "verb", text)
        }
        for text in ["the/determiner [confines/noun] of/preposition the/determiner town/noun", "these/determiner [records/noun]",
                     "three/_ [suspects/noun] fled/verb", "it/pronoun has/verb many/adjective different/adjective [uses/noun]",
                     "there/pronoun are/verb two/_ [objects/noun] here/adverb", "one/_ of/preposition his/determiner [records/noun] was/verb lost/verb",
                     "the/determiner huge/adjective [increases/noun] were/verb rare/adjective", "her/determiner [records/noun] were/verb lost/verb"] {
            XCTAssertEqual(partOfSpeech(text), "noun", text)
        }
        for text in ["larger/adjective [conglomerates/verb]", "status/noun [updates/verb] from/preposition friends/noun",
                     "glass/noun [contracts/noun] as/preposition it/pronoun cools/verb",
                     "the/determiner dual/adjective [contrasts/noun] with/preposition the/determiner plural/noun",
                     "the/determiner first/adjective [implements/noun] heuristics/noun for/preposition parsing/verb",
                     "both/determiner [coordinates/verb] the/determiner same/adjective", "the/determiner [records/adjective]",
                     "season/noun three/_ [proceeds/noun] slowly/adverb", "one/_ [suspects/noun] that/preposition he/pronoun lied/verb",
                     "the/determiner [contracts/verb] themselves/pronoun are/verb fair/adjective",
                     // "Work permits this year cost more", "The woman next to her records it all", "What he told her conflicts with it"
                     "work/noun [permits/verb] this/determiner year/noun cost/verb more/adverb",
                     "next/adjective to/preposition her/determiner [records/noun] the/determiner meeting/noun",
                     "he/pronoun told/verb her/determiner [conflicts/noun] with/preposition it/pronoun",
                     "neither/_ of/preposition the/determiner two/_ [objects/noun] to/preposition it/pronoun",
                     "a/determiner jury/noun of/preposition twelve/_ [convicts/noun] the/determiner man/noun",
                     "the/determiner study/noun from/preposition 2020/_ [presents/noun] new/adjective evidence/noun",
                     "one/_ of/preposition those/determiner [rejects/noun] the/determiner plan/noun", "it/pronoun all/determiner [conflicts/noun] with/preposition that/determiner",
                     "a/determiner friend/noun of/preposition his/determiner [objects/noun] to/preposition it/pronoun",
                     "the/determiner rule/noun as/preposition such/adjective [conflicts/noun] with/preposition it/pronoun",
                     "he/pronoun signed/verb [contracts/noun] himself/pronoun", "it/pronoun lost/verb this/determiner [contents/noun]"] {
            XCTAssertNil(partOfSpeech(text), text)
        }
    }

    // MARK: Homographs that share a part of speech

    private func assertChosen(
        _ text: String, from groups: [PronunciationGroup], is expected: String?, line: UInt = #line
    ) {
        let cues = cues(text), word = cues.words[cues.targetIndex].text
        let group = ReadingInContext.chooseGroup(for: word, headword: word, in: groups, cues: cues, fallback: nil)
        XCTAssertEqual(group?.variants.first?.ipa, expected, text, line: line)
    }

    func testARowAboutSomethingIsAQuarrel() {
        let row = readings(("noun, verb", "rəʊ"), ("noun, verb", "raʊ"))
        for text in ["a/determiner [row/noun] among/preposition the/determiner crew/noun about/preposition how/pronoun to/_ go/verb",
                     "a/determiner [row/noun] over/preposition pay/noun", "the/determiner [row/noun] over/preposition pay/noun goes/verb on/_",
                     "a/determiner [row/noun] erupted/verb", "the/determiner [row/noun] broke/verb out/_ at/preposition noon/noun",
                     "after/preposition a/determiner [row/noun] with/preposition his/determiner wife/noun",
                     "there/pronoun was/verb a/determiner [row/noun] with/preposition the/determiner council/noun",
                     "a/determiner [row/noun] with/preposition him/pronoun yesterday/noun",
                     "involved/verb in/preposition a/determiner [row/noun] over/preposition fees/noun"] {
            assertChosen(text, from: row, is: "raʊ")
        }
        for text in ["the/determiner front/adjective [row/noun] erupted/verb", "three/_ in/preposition a/determiner [row/noun] over/preposition the/determiner weekend/noun",
                     "a/determiner [row/noun] of/preposition houses/noun"] {
            assertChosen(text, from: row, is: "rəʊ")
        }
        for text in ["the/determiner [row/noun] over/preposition there/adverb", "one/_ [row/noun] over/preposition",
                     "a/determiner [row/noun] about/preposition ten/_ feet/noun long/adjective",
                     "a/determiner [row/noun] about/preposition a/determiner metre/noun wide/adjective",
                     "the/determiner [row/noun] about/preposition halfway/adverb down/_", "the/determiner [row/noun] with/preposition ten/_ chairs/noun",
                     "drag/verb the/determiner [row/noun] over/preposition the/determiner header/noun",
                     "the/determiner [row/noun] broke/verb in/preposition the/determiner storm/noun",
                     "the/determiner same/adjective [row/noun] with/preposition him/pronoun", "the/determiner next/adjective [row/noun] with/preposition her/determiner husband/noun",
                     "a/determiner new/adjective [row/noun] over/preposition the/determiner weekend/noun", "do/verb that/determiner [row/noun] over/preposition again/adverb",
                     "the/determiner whole/adjective [row/noun] erupted/verb in/preposition cheers/noun", "a/determiner [row/noun] with/preposition him/pronoun in/preposition it/pronoun",
                     "they/pronoun [row/verb] over/preposition the/determiner lake/noun", "a/determiner [row/noun] with/preposition his/determiner name/noun"] {
            assertChosen(text, from: row, is: nil)
        }
    }

    func testDoveAfterAPersonIsDived() {
        let dove = readings(("noun", "dʌv"), ("", "dəʊv"))
        for text in ["he/pronoun [dove/verb] into/preposition the/determiner pool/noun", "she/pronoun [dove/verb] in/preposition",
                     "the/determiner children/noun [dove/verb] into/preposition it/pronoun", "and/conjunction [dove/verb] off/_ the/determiner pier/noun"] {
            assertChosen(text, from: dove, is: "dəʊv")
        }
        for text in ["the/determiner turtle/noun [dove/verb] in/preposition the/determiner tree/noun",
                     "the/determiner rock/noun [dove/verb] behind/preposition us/pronoun", "a/determiner [dove/noun] into/preposition the/determiner air/noun"] {
            assertChosen(text, from: dove, is: nil)
        }
        for text in ["a/determiner white/adjective [dove/verb] into/preposition", "the/determiner [dove/verb] cooed/adjective"] {
            assertChosen(text, from: dove, is: "dʌv")
        }
    }

    func testWoundIsThePastOfWindWhereToWoundHasAnotherForm() {
        let wound = readings(("noun, verb", "wuːnd"), ("", "waʊnd"))
        for text in ["she/pronoun [wound/verb] the/determiner clock/noun", "it/pronoun was/verb [wound/verb] tightly/adverb",
                     "has/verb he/pronoun [wound/verb] it/pronoun", "the/determiner river/noun [wound/verb] through/preposition the/determiner valley/noun",
                     "the/determiner vine/noun [wound/verb] itself/pronoun round/_ it/pronoun"] {
            assertChosen(text, from: wound, is: "waʊnd")
        }
        for text in ["did/verb he/pronoun [wound/verb] him/pronoun", "they/pronoun [wound/verb] him/pronoun", "to/_ [wound/verb] him/pronoun",
                     "let/verb it/pronoun [wound/verb] your/determiner pride/noun", "a/determiner gunshot/noun [wound/verb] through/preposition his/determiner chest/noun",
                     "there/pronoun was/verb [wound/verb] care/noun", "a/determiner deep/adjective [wound/noun]",
                     "the/determiner stab/noun [wound/verb] around/preposition his/determiner neck/noun healed/verb",
                     "words/noun [wound/verb] people/noun"] {
            assertChosen(text, from: wound, is: nil)
        }
    }

    func testRoadsWindThroughHills() {
        let wind = readings(("noun, verb", "wɪnd"), ("verb, noun", "wʌɪnd"))
        assertChosen("the/determiner roads/noun [wind/noun] through/preposition the/determiner hills/noun", from: wind, is: "wʌɪnd")
        for text in ["the/determiner roads/noun [wind/noun] damage/noun was/verb slight/adjective", "the/determiner storms/noun [wind/noun] up/_ north/adverb"] {
            assertChosen(text, from: wind, is: nil)
        }
    }

    func testBowRelayCloseAndAgedByTheWordsAroundThem() {
        let bow = readings(("noun, verb", "bəʊ"), ("verb, noun", "baʊ"))
        assertChosen("at/preposition the/determiner [bow/noun] of/preposition the/determiner ship/noun", from: bow, is: "baʊ")
        assertChosen("the/determiner ship's/noun [bow/noun] rose/verb", from: bow, is: "baʊ")
        assertChosen("from/preposition [bow/noun] to/preposition stern/noun", from: bow, is: "baʊ")
        for text in ["a/determiner [bow/noun] and/conjunction arrow/noun on/preposition the/determiner ship/noun",
                     "the/determiner stern/adjective teacher/noun wore/verb a/determiner [bow/noun]",
                     "put/verb a/determiner red/adjective [bow/noun] on/preposition the/determiner boat/noun"] {
            assertChosen(text, from: bow, is: nil)
        }
        assertChosen("he/pronoun tied/verb a/determiner [bow/noun]", from: bow, is: "bəʊ")

        let tear = readings(("verb, noun", "tɛː"), ("noun", "tɪə"))
        for text in ["[tear/noun] along/preposition the/determiner line/noun", "wear/noun and/conjunction [tear/noun]",
                     "a/determiner [tear/noun] in/preposition the/determiner sleeve/noun"] {
            assertChosen(text, from: tear, is: "tɛː")
        }
        for text in ["[tear/noun] gas/noun", "a/determiner [tear/noun] in/preposition her/determiner eye/noun",
                     "never/adverb shed/verb a/determiner [tear/noun] in/preposition public/noun", "wiped/verb a/determiner [tear/noun] in/preposition the/determiner tent/noun"] {
            XCTAssertNotEqual(ReadingInContext.spellingsFromSentence(in: cues(text)), ["tɛ"], text)
        }
        let invalid = readings(("noun, verb", "ˈɪnvəlɪd"), ("adjective", "ɪnˈvalɪd"))
        assertChosen("his/determiner [invalid/adjective] sister/noun", from: invalid, is: "ˈɪnvəlɪd")

        let relay = readings(("noun", "ˈriːleɪ"), ("verb", "rɪˈleɪ"), ("verb", "riːˈleɪ"))
        assertChosen("please/exclamation [relay/verb] the/determiner message/noun", from: relay, is: "rɪˈleɪ")
        assertChosen("transmitters/noun and/conjunction [relay/verb] stations/noun", from: relay, is: nil)
        assertChosen("they/pronoun [relay/verb] the/determiner carpet/noun", from: relay, is: nil)

        let close = readings(("adjective, adverb, noun", "kləʊs"), ("verb, noun", "kləʊz"))
        assertChosen("it/pronoun drew/verb to/preposition a/determiner [close/adjective]", from: close, is: "kləʊz")
        assertChosen("at/preposition the/determiner [close/noun] of/preposition trading/verb", from: close, is: "kləʊz")
        assertChosen("came/verb to/preposition a/determiner [close/adjective] in/preposition June/noun", from: close, is: "kləʊz")
        assertChosen("he/pronoun came/verb to/preposition a/determiner [close/adjective] friend/noun", from: close, is: nil)
        assertChosen("trapped/verb by/preposition the/determiner [close/adjective], humid/adjective air/noun", from: close, is: nil)

        let lead = readings(("verb, noun, adjective", "liːd"), ("noun", "lɛd"))
        assertChosen("is/verb it/pronoun [lead/verb]", from: lead, is: "lɛd")
        assertChosen("exposed/verb to/preposition [lead/verb] every/determiner day/noun", from: lead, is: "lɛd")
        assertChosen("is/verb it/pronoun [lead/noun] singer/noun", from: lead, is: "liːd")

        let aged = readings(("adjective, noun", "eɪdʒd"), ("verb", "ˈeɪdʒɪd"))
        assertChosen("an/determiner [aged/adjective] parent/noun", from: aged, is: "ˈeɪdʒɪd")
        assertChosen("homes/noun for/preposition the/determiner [aged/adjective]", from: aged, is: "ˈeɪdʒɪd")
        for text in ["an/determiner [aged/adjective] cheese/noun", "a/determiner boy/noun [aged/adjective] five/_",
                     "middle/adjective [aged/adjective] women/noun"] {
            assertChosen(text, from: aged, is: nil)
        }
    }

    func testACommonVerbKeepsTheReadingOfItsFirstEntry() {
        let examples = [
            ("process", readings(("noun, verb", "ˈprəʊsɛs"), ("verb", "prəˈsɛs")), "ˈprəʊsɛs"),
            ("lower", readings(("adjective, verb", "ˈləʊə"), ("verb", "ˈlaʊə")), "ˈləʊə"),
            ("second", readings(("adjective, noun, adverb, verb", "ˈsɛk(ə)nd"), ("verb", "sɪˈkɒnd")), "ˈsɛk(ə)nd"),
            // Not a rule for every verb: to wind a clock is the second entry.
            ("wind", readings(("noun, verb", "wɪnd"), ("verb, noun", "wʌɪnd")), "wʌɪnd"),
        ]
        for (word, groups, ipa) in examples {
            XCTAssertEqual(
                ReadingInContext.group(for: word, headword: word, partOfSpeech: "verb", in: groups)?.variants.first?.ipa, ipa, word
            )
        }
        // The noun in "do-it-yourself" is not the musical note, which has an entry of its own.
        let note = readings(("verb, noun", "duː"), ("noun", "dəʊ"))
        XCTAssertNil(ReadingInContext.group(for: "do", headword: "do", partOfSpeech: "noun", in: note))
    }

    func testAxesOfAGraphAreNotForChopping() {
        let axes = readings(("noun", "ˈaksɪs"), ("plural axes", "ˈaksiːz"))
        for text in ["the/determiner x/noun and/conjunction y/noun [axes/noun]", "the/determiner vertical/adjective [axes/noun]",
                     "the/determiner [axes/noun] of/preposition the/determiner graph/noun", "two/_ [axes/noun] of/preposition symmetry/noun"] {
            assertChosen(text, from: axes, is: "ˈaksiːz")
        }
        // A word elsewhere in the sentence does not count: "Their main tools were axes and shovels".
        for text in ["two/_ [axes/noun] for/preposition chopping/verb", "both/determiner [axes/noun]",
                     "main/adjective tools/noun were/verb [axes/noun] and/conjunction shovels/noun",
                     "the/determiner main/adjective battle/noun [axes/noun]"] {
            assertChosen(text, from: axes, is: nil)
        }
    }

    func testAReadingListedForBothPartsOfSpeechIsToldApart() {
        let verb = PronunciationGroup(label: "verb", variants: [
            .init(accent: .british, ipa: "ˈɛkspɔːt"), .init(accent: .british, ipa: "ɛkˈspɔːt"), .init(accent: .american, ipa: "ˈɛkˌspɔrt"),
        ])
        let noun = PronunciationGroup(label: "noun", variants: [
            .init(accent: .british, ipa: "ˈɛkspɔːt"), .init(accent: .american, ipa: "ˈɛkˌspɔrt"),
        ])
        let own = PronunciationGroup(label: "verb", variants: [
            .init(accent: .british, ipa: "ɛkˈspɔːt"), .init(accent: .american, ipa: "ˈɛkˌspɔrt"),
        ])
        XCTAssertEqual(ReadingInContext.groups([verb, noun], toldApartFrom: noun), [own, noun])
        XCTAssertEqual(ReadingInContext.groups([verb, noun], toldApartFrom: verb), [verb, noun], "the noun has no other")
        XCTAssertEqual(ReadingInContext.groups(recordReadings, toldApartFrom: recordReadings[0]), recordReadings)
    }

    /// Words that open clauses and phrases in odd places must not take a rule past the ends of the sentence.
    func testNoRuleReachesBeyondTheSentence() {
        let vocabulary = ["as", "to", "that", "we", "arms", "the", "was", "with", "about"]
        for target in ["row", "minute", "invalid", "relay", "wound", "dove", "record"] {
            for first in vocabulary {
                for second in vocabulary {
                    for index in 0...2 {
                        for (partOfSpeech, afterPlural) in [("noun", true), ("noun", false), ("verb", true), ("adjective", false)] {
                            var texts = [first, second]
                            texts.insert(target, at: index)
                            let cues = ReadingInContext.Cues(
                                words: texts.map { .init(text: $0, partOfSpeech: $0 == target ? partOfSpeech : "noun") }, targetIndex: index,
                                gapFromPreviousWord: index == 0 ? "" : " ", gapToNextWord: index == 2 ? "" : " ", characterAfterNextWord: nil,
                                followsPluralNoun: afterPlural, endsWithStop: true
                            )
                            _ = ReadingInContext.spellingsFromSentence(in: cues)
                            _ = ReadingInContext.partOfSpeechFromNeighbours(in: cues, groups: nounAndVerb + adjectiveAndVerb)
                            _ = ReadingInContext.partOfSpeechFromNeighbours(in: cues, groups: nounAndVerb)
                            _ = ReadingInContext.partOfSpeechOfFormInS(tags(partOfSpeech), cues: cues)
                        }
                    }
                }
            }
        }
    }

    func testAPluralTakenForAnAdjectiveIsStillAPlural() {
        XCTAssertTrue(ReadingInContext.isPluralNoun("Cows", tag: .adjective, lemma: "cow"))
        XCTAssertFalse(ReadingInContext.isPluralNoun("various", tag: .adjective, lemma: "various"))
        XCTAssertFalse(ReadingInContext.isPluralNoun("famous", tag: .adjective, lemma: nil))
        XCTAssertFalse(ReadingInContext.isPluralNoun("better", tag: .adjective, lemma: "good"))
        XCTAssertFalse(ReadingInContext.isPluralNoun("Does", tag: .verb, lemma: "do"))
        XCTAssertTrue(ReadingInContext.isPluralNoun("colours", tag: .noun, lemma: nil))
        XCTAssertTrue(ReadingInContext.isPluralNoun("people", tag: .noun, lemma: "person"))
        XCTAssertFalse(ReadingInContext.isPluralNoun("parking", tag: .noun, lemma: "park"))
        XCTAssertFalse(ReadingInContext.isPluralNoun("standalone", tag: .noun, lemma: "stand-alone"))
    }

    // MARK: With the system's tagger

    /// The British transcription chosen for the first `word` of `text` by the system's own tagger, from made-up
    /// groups; nil when it is left to the voice. A form in -s goes with the groups of its headword, as in a look-up.
    private func chosen(_ word: String, in text: String) throws -> String? {
        let runs = try XCTUnwrap(SentenceTokens.runs(of: text, language: "en"))
        let run = try XCTUnwrap(runs.first { $0.kind == .word && $0.text == word }, text)
        let spelling = word.lowercased()
        let entry = try XCTUnwrap([spelling, String(spelling.dropLast()), String(spelling.dropLast(2))].first { homographs[$0] != nil }, word)
        let form = WrittenForm.make(word: word, headword: entry == "axes" ? "axis" : entry, groups: homographs[entry] ?? []) { _ in [] }
        let context = TokenContext.make(run: run, in: text, language: "en", form: form)
        return context.group(for: word)?.variants.first?.ipa
    }

    /// Made-up groups shaped like the dictionary's.
    private var homographs: [String: [PronunciationGroup]] {
        [
            "abstract": readings(("adjective, noun", "ˈabstrakt"), ("verb", "əbˈstrakt")),
            "abuse": readings(("verb", "əˈbjuːz"), ("noun", "əˈbjuːs")),
            "animate": readings(("adjective", "ˈanɪmət"), ("verb", "ˈanɪmeɪt")),
            "approximate": readings(("adjective", "əˈprɒksɪmət"), ("verb", "əˈprɒksɪmeɪt")),
            "arithmetic": readings(("noun", "əˈrɪθmətɪk"), ("adjective", "ˌarɪθˈmɛtɪk")),
            "articulate": readings(("adjective", "ɑːˈtɪkjʊlət"), ("verb", "ɑːˈtɪkjʊleɪt")),
            "axes": readings(("noun", "ˈaksɪs"), ("plural axes", "ˈaksiːz")),
            "bow": readings(("noun, verb", "bəʊ"), ("verb, noun", "baʊ")),
            "close": readings(("adjective, adverb, noun", "kləʊs"), ("verb, noun", "kləʊz")),
            "compact": readings(("adjective", "kəmˈpakt"), ("noun", "ˈkɒmpakt"), ("verb", "kəmˈpakt")),
            "conduct": readings(("noun", "ˈkɒndʌkt"), ("verb", "kənˈdʌkt")),
            "conflict": readings(("noun", "ˈkɒnflɪkt"), ("verb", "kənˈflɪkt")),
            "console": readings(("noun", "ˈkɒnsəʊl"), ("verb", "kənˈsəʊl")),
            "content": readings(("adjective, verb, noun", "kənˈtɛnt"), ("noun", "ˈkɒntɛnt")),
            "contract": readings(("noun", "ˈkɒntrakt"), ("verb", "kənˈtrakt")),
            "contrast": readings(("noun", "ˈkɒntrɑːst"), ("verb", "kənˈtrɑːst")),
            "convict": readings(("verb", "kənˈvɪkt"), ("noun", "ˈkɒnvɪkt")),
            "desert": readings(("verb", "dɪˈzəːt"), ("noun", "ˈdɛzət")),
            "diffuse": readings(("verb", "dɪˈfjuːz"), ("adjective", "dɪˈfjuːs")),
            "digest": readings(("verb", "dʌɪˈdʒɛst"), ("noun", "ˈdʌɪdʒɛst")),
            "do": readings(("verb, noun", "duː"), ("noun", "dəʊ")),
            "dove": readings(("noun", "dʌv"), ("", "dəʊv")),
            "entrance": readings(("noun", "ˈɛntrəns"), ("verb", "ɪnˈtrɑːns")),
            "excuse": readings(("noun", "ɪkˈskjuːs"), ("verb", "ɪkˈskjuːz")),
            "export": readings(("noun", "ˈɛkspɔːt"), ("verb", "ɪkˈspɔːt")),
            "increase": readings(("verb", "ɪnˈkriːs"), ("noun", "ˈɪnkriːs")),
            "invalid": readings(("noun, verb", "ˈɪnvəlɪd"), ("adjective", "ɪnˈvalɪd")),
            "lead": readings(("verb, noun, adjective", "liːd"), ("noun", "lɛd")),
            "live": readings(("verb", "lɪv"), ("adjective, adverb", "lʌɪv")),
            "lower": readings(("adjective, verb", "ˈləʊə"), ("verb", "ˈlaʊə")),
            "minute": readings(("noun, verb", "ˈmɪnɪt"), ("adjective", "mʌɪˈnjuːt")),
            "mouth": readings(("noun", "maʊθ"), ("verb", "maʊð")),
            "object": readings(("noun", "ˈɒbdʒɪkt"), ("verb", "əbˈdʒɛkt")),
            "overall": readings(("adjective, noun", "ˈəʊvərɔːl"), ("adverb", "ˌəʊvərˈɔːl")),
            "permit": readings(("noun", "ˈpəːmɪt"), ("verb", "pəˈmɪt")),
            "present": readings(("adjective, noun", "ˈprɛznt"), ("verb", "prɪˈzɛnt")),
            "process": readings(("noun, verb", "ˈprəʊsɛs"), ("verb", "prəˈsɛs")),
            "produce": readings(("verb", "prəˈdjuːs"), ("noun", "ˈprɒdjuːs")),
            "progress": readings(("noun", "ˈprəʊɡrɛs"), ("verb", "prəˈɡrɛs")),
            "project": readings(("noun", "ˈprɒdʒɛkt"), ("verb", "prəˈdʒɛkt")),
            "protest": readings(("noun", "ˈprəʊtɛst"), ("verb", "prəˈtɛst")),
            "record": readings(("noun", "ˈrɛkɔːd"), ("verb", "rɪˈkɔːd")),
            "redo": readings(("verb", "ˌriːˈduː"), ("noun", "ˈriːduː")),
            "refund": readings(("verb", "rɪˈfʌnd"), ("noun", "ˈriːfʌnd")),
            "refuse": readings(("verb", "rɪˈfjuːz"), ("noun", "ˈrɛfjuːs")),
            "relay": readings(("noun", "ˈriːleɪ"), ("verb", "rɪˈleɪ"), ("verb", "riːˈleɪ")),
            "rewrite": readings(("verb", "ˌriːˈrʌɪt"), ("noun", "ˈriːrʌɪt")),
            "row": readings(("noun, verb", "rəʊ"), ("noun, verb", "raʊ")),
            "separate": readings(("adjective", "ˈsɛprət"), ("noun", "ˈsɛprət"), ("verb", "ˈsɛpəreɪt")),
            "subject": readings(("noun, adjective", "ˈsʌbdʒɪkt"), ("verb", "səbˈdʒɛkt")),
            "subordinate": readings(("adjective, noun", "səˈbɔːdɪnət"), ("verb", "səˈbɔːdɪneɪt")),
            "suspect": readings(("verb", "səˈspɛkt"), ("noun, adjective", "ˈsʌspɛkt")),
            "tear": readings(("verb, noun", "tɛː"), ("noun", "tɪə")),
            "transfer": readings(("verb", "transˈfəː"), ("noun", "ˈtransfəː")),
            "transport": readings(("noun", "ˈtranspɔːt"), ("verb", "tranˈspɔːt")),
            "update": readings(("verb", "ˌʌpˈdeɪt"), ("noun", "ˈʌpdeɪt")),
            "upset": readings(("verb", "ˌʌpˈsɛt"), ("noun", "ˈʌpsɛt"), ("adjective", "ˌʌpˈsɛt")),
            "use": readings(("noun", "juːs"), ("verb", "juːz")),
            "used": readings(("verb, adjective", "juːst"), ("adjective", "juːzd")),
            "wind": readings(("noun, verb", "wɪnd"), ("verb, noun", "wʌɪnd"), ("past tense, past participle wound", "waʊnd")),
            "wound": readings(("noun, verb", "wuːnd"), ("", "waʊnd")),
        ]
    }

    private func assertRead(_ examples: [(text: String, word: String, ipa: String?)], line: UInt = #line) throws {
        for (text, word, ipa) in examples { XCTAssertEqual(try chosen(word, in: text), ipa, text, line: line) }
    }

    func testTaggedSentencesTellHomographsApart() throws {
        try assertRead([
            ("It is full of minute particles.", "minute", "mʌɪˈnjuːt"),
            ("She described it in minute detail.", "minute", "mʌɪˈnjuːt"),
            ("Every minute detail was planned.", "minute", "mʌɪˈnjuːt"),
            ("He was a wartime invalid.", "invalid", "ˈɪnvəlɪd"),
            ("The news upset her.", "upset", "ˌʌpˈsɛt"),
            ("She cared for an elderly invalid.", "invalid", "ˈɪnvəlɪd"),
            ("He dove into the pool.", "dove", "dəʊv"),
            ("Metals contract when they cool.", "contract", "kənˈtrakt"),
            ("Prices increase when demand rises.", "increase", "ɪnˈkriːs"),
            ("Residents object to the noise.", "object", "əbˈdʒɛkt"),
            ("Workers protest against the cuts.", "protest", "prəˈtɛst"),
            ("Ships transport grain.", "transport", "tranˈspɔːt"),
            ("There was a row among the oarsmen about how to row.", "row", "raʊ"),
            ("A row over pay led to a strike.", "row", "raʊ"),
            ("A row broke out between the players.", "row", "raʊ"),
            ("Tea is the main export.", "export", "ˈɛkspɔːt"),
            ("They abstract water from the river.", "abstract", "əbˈstrakt"),
            ("They subordinate everything to profit.", "subordinate", "səˈbɔːdɪneɪt"),
            ("She is an articulate speaker.", "articulate", "ɑːˈtɪkjʊlət"),
            ("These colours contrast well.", "contrast", "kənˈtrɑːst"),
            ("The light was soft and diffuse.", "diffuse", "dɪˈfjuːs"),
            ("She reads a weekly digest of the news.", "digest", "ˈdʌɪdʒɛst"),
            ("Cows digest grass slowly.", "digest", "dʌɪˈdʒɛst"),
            ("Please relay the message.", "relay", "rɪˈleɪ"),
            ("He began to mouth the words.", "mouth", "maʊð"),
            ("It was music to entrance us.", "entrance", "ɪnˈtrɑːns"),
            ("Are the rooms separate?", "separate", "ˈsɛprət"),
            ("Is it live or recorded?", "live", "lʌɪv"),
            ("Were you content with it?", "content", "kənˈtɛnt"),
            ("Did anyone object?", "object", "əbˈdʒɛkt"),
            ("Does your phone record calls?", "record", "rɪˈkɔːd"),
            ("Is this update free?", "update", "ˈʌpdeɪt"),
            ("Can you project manage this?", "project", "ˈprɒdʒɛkt"),
            ("They live stream every match.", "live", "lʌɪv"),
            ("They finished a complete rewrite.", "rewrite", "ˈriːrʌɪt"),
            ("The arithmetic was wrong.", "arithmetic", "əˈrɪθmətɪk"),
            ("Are they content?", "content", "kənˈtɛnt"),
            ("She wound the cable.", "wound", "waʊnd"),
            ("They process the data.", "process", "ˈprəʊsɛs"),
            ("Please lower your voice.", "lower", "ˈləʊə"),
            ("The afternoon drew to a close.", "close", "kləʊz"),
            ("It shows normal wear and tear.", "tear", "tɛː"),
            ("There is a tear in the fabric.", "tear", "tɛː"),
            ("The arms contract was signed.", "contract", "ˈkɒntrakt"),
            ("The arms export ban was lifted.", "export", "ˈɛkspɔːt"),
            ("The sports record still stands.", "record", "ˈrɛkɔːd"),
            ("Goods transport in Europe is slow.", "transport", "ˈtranspɔːt"),
            ("Sales increase was modest.", "increase", "ˈɪnkriːs"),
            ("The jobs protest turned violent.", "protest", "ˈprəʊtɛst"),
        ])
    }

    func testTaggedSentencesKeepTheReadingTheyHad() throws {
        try assertRead([
            ("The minute hand is longer.", "minute", "ˈmɪnɪt"),
            ("It is a five minute walk.", "minute", "ˈmɪnɪt"),
            ("It is a five-minute walk.", "minute", "ˈmɪnɪt"),
            ("They made last minute changes.", "minute", "ˈmɪnɪt"),
            ("The minute Tom arrived, we left.", "minute", "ˈmɪnɪt"),
            ("Wait a minute.", "minute", "ˈmɪnɪt"),
            ("It is invalid.", "invalid", "ɪnˈvalɪd"),
            ("The court declared the marriage invalid.", "invalid", "ɪnˈvalɪd"),
            ("You entered an invalid or expired code.", "invalid", "ɪnˈvalɪd"),
            ("A white dove flew past.", "dove", "dʌv"),
            ("We saw a dove in the garden.", "dove", "dʌv"),
            ("The turtle dove in the tree sang.", "dove", nil),
            ("The files users record are private.", "record", nil),
            ("The sales contract the company signed was unfair.", "contract", nil),
            ("The systems record every call we make.", "record", nil),
            ("Returns object names.", "object", nil),
            ("You need a parking permit.", "permit", "ˈpəːmɪt"),
            ("The console itself can be turned.", "console", "ˈkɒnsəʊl"),
            ("The contract her lawyer wrote is fair.", "contract", "ˈkɒntrakt"),
            ("The export it depends on is tea.", "export", "ˈɛkspɔːt"),
            ("Physicians used a tube.", "used", nil),
            ("He used to live here.", "used", nil),
            ("Rebels record deal", "record", nil),
            ("The members present as the vote began left.", "present", "ˈprɛznt"),
            ("Access to content the user owns is free.", "content", "ˈkɒntɛnt"),
            ("We sat in the front row over the weekend.", "row", "rəʊ"),
            ("They won three in a row over the weekend.", "row", "rəʊ"),
            ("Sit in the row over there.", "row", nil),
            ("Plant a row about ten feet long.", "row", nil),
            ("We row over the lake.", "row", nil),
            ("They export tea.", "export", "ɪkˈspɔːt"),
            ("The strange object fell.", "object", "ˈɒbdʒɪkt"),
            ("Let her present the award.", "present", "prɪˈzɛnt"),
            ("They live in caves.", "live", "lɪv"),
            ("He is a close friend.", "close", "kləʊs"),
            ("It was a deep wound.", "wound", "wuːnd"),
            ("They wound him.", "wound", "wuːnd"),
            ("The relay race was won.", "relay", "ˈriːleɪ"),
            ("There was a tear in her eye.", "tear", "tɪə"),
            ("Use the do statement.", "do", "duː"),
        ])
    }

    /// Words beside the target that only seem to tell: "myself" may stress another word, "this" may be a subject or
    /// say how much, "to" may go with a noun and "I" may count wars. Without a transcription the voice reads the word.
    func testMisleadingNeighboursDoNotOverruleTheTagger() throws {
        try assertRead([
            ("The problem is they live far away.", "live", "lɪv"),
            ("The only thing is we close at five.", "close", "kləʊz"),
            ("The issue is they separate the files.", "separate", "ˈsɛpəreɪt"),
            ("Is it lead?", "lead", "lɛd"),
            ("Is it arithmetic or algebra?", "arithmetic", "əˈrɪθmətɪk"),
            ("Is it content or an ad?", "content", "ˈkɒntɛnt"),
            ("I signed the contract myself.", "contract", "ˈkɒntrakt"),
            ("I wrapped the present myself.", "present", "ˈprɛznt"),
            ("Did you check the record yourself?", "record", "ˈrɛkɔːd"),
            ("They built the console themselves.", "console", "ˈkɒnsəʊl"),
            ("I live close myself.", "close", "kləʊs"),
            ("Does this record audio?", "record", "rɪˈkɔːd"),
            ("Will this increase the price?", "increase", "ɪnˈkriːs"),
            ("Does this conflict with the rule?", "conflict", "kənˈflɪkt"),
            ("Did this upset you?", "upset", "ˌʌpˈsɛt"),
            ("Does this use much battery?", "use", "juːz"),
            ("I have never seen him this upset.", "upset", "ˌʌpˈsɛt"),
            ("Why are you this upset about it?", "upset", "ˌʌpˈsɛt"),
            ("I didn't know a camera could be this compact.", "compact", "kəmˈpakt"),
            ("He does it every day.", "does", nil),
            ("This does not work.", "does", nil),
            ("He redoes the work.", "redoes", nil),
            ("The bridge was put to use this morning.", "use", "juːs"),
            ("Workers are exposed to lead every day.", "lead", "lɛd"),
            ("Members get access to content every week.", "content", "ˈkɒntɛnt"),
            ("Children were subjected to abuse every day.", "abuse", "əˈbjuːs"),
            ("The talks led to conflict this week.", "conflict", "ˈkɒnflɪkt"),
            ("Some live quiet lives.", "live", "lɪv"),
            ("Some live miles away.", "live", "lɪv"),
            ("Let her live life her own way.", "live", "lɪv"),
            ("These approximate real values.", "approximate", nil),
            ("People that live normal lives rarely make the news.", "live", "lɪv"),
            ("Filters that diffuse harsh light work well.", "diffuse", nil),
            ("Apps that animate old photos are popular.", "animate", nil),
            ("He never shed a tear in public.", "tear", "tɪə"),
            ("She wiped away a tear in silence.", "tear", "tɪə"),
            ("He fought back a tear in front of everyone.", "tear", "tɪə"),
            ("The doctors suspect stress is the cause.", "suspect", "səˈspɛkt"),
            ("The analysts project growth will slow.", "project", nil),
            ("The economists project inflation will fall.", "project", nil),
            ("That prices increase is obvious.", "increase", nil),
            ("That workers protest is no surprise.", "protest", nil),
            ("The woman sitting next to her records the meeting.", "records", nil),
            ("What he told her conflicts with the evidence.", "conflicts", nil),
            ("Neither of the two objects to the plan.", "objects", nil),
            ("A jury of twelve convicts the defendant.", "convicts", nil),
            ("The study from 2020 presents new evidence.", "presents", nil),
            ("Work permits this year cost more.", "permits", nil),
            ("Work permits the city issued have expired.", "permits", nil),
            ("I sat in the same row with him.", "row", nil),
            ("She sat in the next row with her husband.", "row", nil),
            ("We planted a new row over the weekend.", "row", nil),
            ("Do that row over again.", "row", nil),
            ("He was impressed by the close, careful attention to detail.", "close", "kləʊs"),
            ("She was shocked at the close, personal questions.", "close", "kləʊs"),
            ("He felt trapped by the close, humid air.", "close", "kləʊs"),
            ("The Phase I contract was signed in May.", "contract", "ˈkɒntrakt"),
            ("The World War I conflict reshaped Europe.", "conflict", "ˈkɒnflɪkt"),
            ("Her Act I entrance won loud applause.", "entrance", "ˈɛntrəns"),
            ("The sales contract this year, which we signed, was fair.", "contract", nil),
            ("The people present this morning, however, disagreed.", "present", nil),
            ("Saves progress every five minutes.", "progress", nil),
            ("The minute bubbles appear, turn down the heat.", "minute", "ˈmɪnɪt"),
            ("Call me the minute details are confirmed.", "minute", "ˈmɪnɪt"),
            ("You entered an invalid (or expired) code.", "invalid", "ɪnˈvalɪd"),
            ("The server returned an invalid/expired token.", "invalid", "ɪnˈvalɪd"),
            ("The first key is valid, and the second invalid.", "invalid", "ɪnˈvalɪd"),
            ("Don't let it wound your pride.", "wound", "wuːnd"),
            ("He had a gunshot wound through his chest.", "wound", "wuːnd"),
            ("The stern teacher wore a bow in her hair.", "bow", "bəʊ"),
            ("They put a red bow on the new boat.", "bow", "bəʊ"),
            ("Their main tools were axes and shovels.", "axes", nil),
        ])
    }

    /// Everyday sentences, each with a sound of the right reading: the one chosen has it, or none is chosen and the
    /// voice decides.
    func testEverydaySentencesAreNotMisread() throws {
        let examples = """
        Can you project manage this?|project|ˈprɒ
        They project manage every build.|project|ˈprɒ
        Do you live stream your games?|live|lʌɪv
        They live stream every match.|live|lʌɪv
        Can we live chat later?|live|lʌɪv
        That record me and Tom made is lost.|record|ˈrɛk
        Is it overall a success?|overall|ˌəʊvərˈɔːl
        Is this compact enough for you?|compact|kəmˈ
        Is the house people live in old?|live|lɪv
        She got a little upset.|upset|ʌpˈs
        He was a little upset about it.|upset|ʌpˈs
        I am a bit upset.|upset|ʌpˈs
        After a minute care staff came.|minute|ˈmɪn
        The whole row erupted in cheers.|row|rəʊ
        The front row erupted in laughter.|row|rəʊ
        A row erupted between them.|row|raʊ
        She wiped away a tear in the tent.|tear|tɪə
        He shed a tear in the paper shop.|tear|tɪə
        There was a tear in the tent.|tear|tɛː
        You wrote an invalid for loop.|invalid|ɪnˈv
        If sales increase will you hire more people?|increase|ɪnˈk
        There was a row with him in it.|row|rəʊ
        There was a row with him about money.|row|raʊ
        Neither were they present.|present|ˈprɛ
        Seldom are they close friends.|close|kləʊs
        Is that present yours?|present|ˈprɛ
        Can this project end now?|project|ˈprɒ
        Will this contract last?|contract|ˈkɒn
        Will this project work?|project|ˈprɒ
        Did this protest work?|protest|ˈprəʊ
        Does this contract end in May?|contract|ˈkɒn
        Does this object move?|object|ˈɒb
        Did that record sell?|record|ˈrɛk
        Could this conflict spread?|conflict|ˈkɒn
        Could this increase help us?|increase|ˈɪn
        Has this update failed?|update|ˈʌp
        Did the protest upset people?|protest|ˈprəʊ
        Did the protest upset people?|upset|ʌpˈs
        Did the record break any rules?|record|ˈrɛk
        Do the players object?|object|əbˈdʒ
        Does your contract permit pets?|contract|ˈkɒn
        Does your contract permit pets?|permit|pəˈm
        Did your boss refund the money?|refund|fʌnd
        Whatever you do I object.|object|əbˈdʒ
        What do you use this for?|use|juːz
        Who are the people present?|present|ˈprɛ
        They separate after ten years.|separate|eɪt
        It was they who object.|object|əbˈdʒ
        What it is they object to is unclear.|object|əbˈdʒ
        Are your parents still content?|content|kənˈt
        Were you content with it?|content|kənˈt
        Is it present in milk?|present|ˈprɛ
        Are you subject to tax?|subject|ˈsʌb
        What is it subject to?|subject|ˈsʌb
        The boat drew close.|close|kləʊs
        At the close of play we led.|close|kləʊz
        She lives in a close near here.|close|kləʊs
        It is close, warm weather.|close|kləʊs
        He was at the close, tense final.|close|kləʊs
        Never before had a record sold so quickly.|record|ˈrɛk
        Whoever kept this record clearly loved detail.|record|ˈrɛk
        If you want to record, press the red button twice.|record|rɪˈk
        Off the record, I think he is wrong.|record|ˈrɛk
        My son has every record they ever made.|record|ˈrɛk
        What time does the camera start to record?|record|rɪˈk
        There goes another world record!|record|ˈrɛk
        It takes two hours to record one chapter.|record|rɪˈk
        "Did you keep a record?" she asked.|record|ˈrɛk
        I'm afraid there is no record of your call.|record|ˈrɛk
        Could you record me while I sing?|record|rɪˈk
        Among the guests present was a famous chef.|present|ˈprɛ
        Would you like me to present first?|present|prɪˈz
        Her present to him was a watch.|present|ˈprɛ
        There's no time like the present.|present|ˈprɛ
        Tomorrow our team presents its results.|presents|prɪˈz
        None of the presents had a name on it.|presents|ˈprɛ
        Neither doctor was present at the time.|present|ˈprɛ
        As I was about to present, the lights went out.|present|prɪˈz
        The museum's most precious object is a tiny spoon.|object|ˈɒb
        Unless you object, we'll start without her.|object|əbˈdʒ
        Nobody seemed to object, so he went on.|object|əbˈdʒ
        What strange object did you find on the beach?|object|ˈɒb
        My neighbour objects whenever we have guests.|objects|əbˈdʒ
        She picked up the objects one by one.|objects|ˈɒb
        With the project behind schedule, everyone worked late.|project|ˈprɒ
        Our science project won second prize.|project|ˈprɒ
        He can project his voice across a huge hall.|project|prəˈdʒ
        Whose project is due on Friday?|project|ˈprɒ
        Analysts now project slower growth.|project|prəˈdʒ
        Without a signed contract, I won't start.|contract|ˈkɒn
        Your phone contract runs out next month.|contract|ˈkɒn
        Steel will contract as the night gets colder.|contract|kənˈt
        How did she contract malaria?|contract|kənˈt
        Is there anything odd in the contract?|contract|ˈkɒn
        He tore up the contract and walked out.|contract|ˈkɒn
        The older contracts were all on paper.|contracts|ˈkɒn
        These two reports conflict on every point.|conflict|kənˈf
        Try to avoid conflict at the dinner table.|conflict|ˈkɒn
        My shift conflicts with the school run.|conflicts|kənˈf
        The conflict, sadly, went on for years.|conflict|ˈkɒn
        The jar's contents smelled of vinegar.|contents|ˈkɒn
        Most of the site's content is free.|content|ˈkɒn
        Who writes the content for your page?|content|ˈkɒn
        Give me a minute, would you?|minute|ˈmɪn
        We missed the bus by less than a minute.|minute|ˈmɪn
        Sixty seconds make one minute.|minute|ˈmɪn
        The engraving is so minute you need a lens.|minute|mʌɪ
        With minute strokes she painted each eyelash.|minute|mʌɪ
        Just a minute, I'm on the phone.|minute|ˈmɪn
        It'll only take a minute or so.|minute|ˈmɪn
        The doctor found minute traces of blood.|minute|mʌɪ
        Once expired, the voucher is invalid.|invalid|ɪnˈv
        Sorry, that code is invalid.|invalid|ɪnˈv
        Any vote cast after nine is invalid.|invalid|ɪnˈv
        An invalid since childhood, he rarely went out.|invalid|ˈɪnv
        Error 12: invalid file name.|invalid|ɪnˈv
        Do penguins live at the North Pole?|live|lɪv
        Few people live to be a hundred.|live|lɪv
        My cousins, who live in Leeds, are twins.|live|lɪv
        Nothing beats seeing them play live.|live|lʌɪv
        Careful, that cable is live!|live|lʌɪv
        How do bees live through the winter?|live|lɪv
        We'd love to live nearer the sea.|live|lɪv
        The town where I live has no cinema.|live|lɪv
        Tonight's live final starts at eight.|live|lʌɪv
        Could you close the window a little?|close|kləʊz
        Don't sit too close to the fire.|close|kləʊs
        Close behind them came two dogs.|Close|kləʊs
        The two sisters have always been close.|close|kləʊs
        Her answer was close, but not quite right.|close|kləʊs
        The deal is about to close.|close|kləʊz
        The bakery closes at noon on Sundays.|closes|kləʊz
        Please stay close, children.|close|kləʊs
        Keep the raw meat separate from the salad.|separate|rət
        They booked two separate rooms.|separate|rət
        How do you separate the yolk from the white?|separate|eɪt
        In the end the couple decided to separate.|separate|eɪt
        These are three separate problems.|separate|rət
        Oil and water separate quickly.|separate|eɪt
        What's the use of complaining?|use|juːs
        Which app do you use most?|use|juːz
        Use your head!|Use|juːz
        The pool is for the use of guests only.|use|juːs
        Mum lets me use her laptop.|use|juːz
        Is there any use in waiting?|use|juːs
        It's of no use to anyone now.|use|juːs
        I never use that much salt.|use|juːz
        Some plants have medical uses.|uses|juːs
        Reports of abuse rose sharply.|abuse|juːs
        Anyone who abuses the staff will be asked to leave.|abuses|juːz
        He hurled abuse at the driver.|abuse|juːs
        Don't abuse my trust.|abuse|juːz
        Being tired is no excuse for being rude.|excuse|kjuːs
        You can't excuse that kind of behaviour.|excuse|kjuːz
        Any excuse for a party!|excuse|kjuːs
        Would you excuse us for a moment?|excuse|kjuːz
        How could anyone refuse such an offer?|refuse|fjuːz
        Heaps of refuse lined the alley.|refuse|ˈrɛf
        Whenever I offer help, they refuse.|refuse|fjuːz
        Which path should we take? You lead.|lead|liːd
        Our horse was in the lead until the last fence.|lead|liːd
        Does this road lead to the coast?|lead|liːd
        The pencil isn't really made of lead.|lead|lɛd
        Clip the lead to the dog's collar.|lead|liːd
        Skipping breakfast can lead to headaches.|lead|liːd
        She was close to tears when she saw the tear in her coat.|tear|tɛː
        A single tear slid down his nose.|tear|tɪə
        Try not to tear the wrapping.|tear|tɛː
        He blinked back a tear and waved.|tear|tɪə
        Mind you don't tear your tights.|tear|tɛː
        Her violin bow needs new hair.|bow|bəʊ
        Finish the parcel with a gold bow.|bow|bəʊ
        The pianist stood up to take a bow.|bow|baʊ
        Robin Hood drew his bow.|bow|bəʊ
        We leaned over the bow of the ferry to watch the dolphins.|bow|baʊ
        In Japan people bow when they meet.|bow|baʊ
        My seat was in the third row.|row|rəʊ
        It rained five days in a row.|row|rəʊ
        They had a blazing row about the car.|row|raʊ
        Sorry about the row last night, we were celebrating.|row|raʊ
        Each row has twelve seats.|row|rəʊ
        A row over a parking space turned nasty.|row|raʊ
        Shall we row across to the island?|row|rəʊ
        Sow the seeds in a row about an inch deep.|row|rəʊ
        Hold on to your hat in this wind!|wind|wɪnd
        You have to wind the handle slowly.|wind|wʌɪnd
        A chilly wind swept across the square.|wind|wɪnd
        Remember to wind your watch.|wind|wʌɪnd
        The nurse cleaned the wound gently.|wound|wuːnd
        It was only a flesh wound.|wound|wuːnd
        She wound her scarf twice round her neck.|wound|waʊnd
        Luckily, the wound was not deep.|wound|wuːnd
        A white dove landed on the sill.|dove|dʌv
        The goalkeeper dove to his left and missed.|dove|dəʊv
        I dove off the pier without thinking.|dove|dəʊv
        Firefighters broke in with axes.|axes|sɪz
        Both axes start at zero on this chart.|axes|siːz
        Camels cross the desert at night.|desert|ˈdɛz
        Would a true friend desert you?|desert|dɪˈz
        There isn't a single tree in the desert.|desert|ˈdɛz
        Soldiers were shot if they tried to desert.|desert|dɪˈz
        Physics is the subject I like least.|subject|ˈsʌb
        They won't subject the animals to any tests.|subject|səbˈdʒ
        Let's change the subject, shall we?|subject|ˈsʌb
        I strongly suspect it was the cat.|suspect|səˈsp
        The suspects were released this morning.|suspects|ˈsʌs
        She suspects nothing.|suspects|səˈsp
        Do I need a permit for a campfire?|permit|ˈpəː
        The guard would not permit us to enter.|permit|pəˈm
        Fishing permits are sold at the bar.|permits|ˈpəː
        Coffee is the country's biggest export.|export|ˈɛk
        The firm exports toys to forty countries.|exports|ɪkˈsp
        The steady increase in noise drove us mad.|increase|ˈɪn
        Will the landlord increase the rent?|increase|ɪnˈk
        Accidents increase in icy weather.|increase|ɪnˈk
        A small increase would be fair.|increase|ˈɪn
        What on earth upset the baby?|upset|ʌpˈs
        Mum gets upset if we're late.|upset|ʌpˈs
        It was the biggest upset of the tournament.|upset|ˈʌp
        Try not to upset your sister.|upset|ʌpˈs
        Too many sweets will upset your stomach.|upset|ʌpˈs
        Have you installed the latest update?|update|ˈʌp
        I'll update you as soon as I hear.|update|ˌʌpˈ
        Any updates on the train times?|updates|ˈʌp
        His transfer to Madrid fell through.|transfer|ˈtr
        Can you transfer the call to Anna?|transfer|sˈf
        Bank transfers take a day.|transfers|ˈtr
        Lack of transport is a real problem here.|transport|ˈtr
        Special trucks transport the horses.|transport|ˈspɔː
        You'll get a full refund within a week.|refund|ˈriː
        They promised to refund us the difference.|refund|fʌnd
        Hundreds turned up to protest.|protest|prəˈt
        In protest, she sent back the medal.|protest|ˈprəʊ
        Students will protest outside the ministry.|protest|prəˈt
        The march was a protest against cuts.|protest|ˈprəʊ
        Are you making any progress with your maths?|progress|ˈprəʊ
        Things rarely progress as planned.|progress|ɡrɛs
        The patient's progress surprised us all.|progress|ˈprəʊ
        This hen produces an egg a day.|produces|prəˈdj
        Buy local produce whenever you can.|produce|ˈprɒ
        What do they produce in that factory?|produce|prəˈdj
        Her conduct during the interview was perfect.|conduct|ˈkɒn
        Who's going to conduct the choir tonight?|conduct|kənˈd
        Does wood conduct electricity?|conduct|kənˈd
        In contrast, his brother is very shy.|contrast|ˈkɒn
        The dark sofa contrasts nicely with the walls.|contrasts|kənˈtr
        What a contrast to last year!|contrast|ˈkɒn
        The convict escaped through a window.|convict|ˈkɒn
        Without proof the court cannot convict.|convict|kənˈv
        No words could console the widow.|console|kənˈs
        My games console is broken.|console|ˈkɒn
        We hired a compact car for the weekend.|compact|kəmˈp
        She keeps a mirror compact in her bag.|compact|ˈkɒm
        I need time to digest the news.|digest|dʌɪˈdʒ
        Reader's Digest used to lie in every waiting room.|Digest|ˈdʌɪ
        Do you have the approximate dimensions?|approximate|mət
        Children often can't articulate what they feel.|articulate|leɪt
        What an articulate little girl!|articulate|lət
        Don't talk with your mouth full.|mouth|maʊθ
        My sister swam the last leg of the relay.|relay|ˈriː
        Could you relay that to the others?|relay|rɪˈl
        Does it matter who won?|Does|dʌz
        That sofa does look comfortable.|does|dʌz
        Visa applications take weeks to process.|process|ˈprəʊ
        Lower the volume, please.|Lower|ˈləʊ
        """
        for example in examples.split(separator: "\n") {
            let parts = example.split(separator: "|").map(String.init)
            guard parts.count == 3 else { XCTFail(String(example)); continue }
            if let ipa = try chosen(parts[1], in: parts[0]) { XCTAssertTrue(ipa.contains(parts[2]), "\(parts[0]) /\(ipa)/") }
        }
    }
}
