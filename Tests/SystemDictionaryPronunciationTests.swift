import CoreFoundation
import XCTest
@testable import GlossPop

// Fixtures keep the head layouts and transcription fields printed by the system dictionaries; the
// definition text around them is invented.
final class SystemDictionaryPronunciationTests: XCTestCase {
    private func br(_ ipa: String) -> PronunciationVariant { PronunciationVariant(accent: .british, ipa: ipa) }
    private func am(_ ipa: String) -> PronunciationVariant { PronunciationVariant(accent: .american, ipa: ipa) }
    private func plain(_ ipa: String) -> PronunciationVariant { PronunciationVariant(accent: nil, ipa: ipa) }

    private func groups(_ raws: String...) -> [PronunciationGroup] {
        SystemDictionary.pronunciationGroups(fromEntries: raws.map(SystemDictionary.pronunciationReadings(inEntry:)))
    }

    // MARK: - Bilingual lettered layout

    private let recordBilingual = "record A. noun | BrE ˈrɛkɔːd, AmE ˈrɛkərd | ① (of facts) a written note▸ keep a note ② (disc) a vinyl disc B. transitive verb | BrE rɪˈkɔːd, AmE rəˈkɔrd | ① (write down) set down ② (on tape) capture sound C. intransitive verb | BrE rɪˈkɔːd, AmE rəˈkɔrd | capture sound PHRASAL VERBS record over | BrE rɪˈkɔːd ˈəʊvə | erase by capturing"

    func testLetteredHeadKeepsHeadwordAndMovesPartOfSpeechIntoBody() throws {
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: recordBilingual, term: "record"))
        XCTAssertEqual(entry.headword, "record")
        XCTAssertEqual(entry.pronunciation, "BrE ˈrɛkɔːd, AmE ˈrɛkərd")
        XCTAssertTrue(entry.body.hasPrefix("A. noun\n① "), entry.body)
        XCTAssertTrue(entry.body.contains("\n\nB. transitive verb  BrE rɪˈkɔːd, AmE rəˈkɔrd\n"), entry.body)
        XCTAssertTrue(entry.body.contains("\n\nC. intransitive verb  BrE rɪˈkɔːd, AmE rəˈkɔrd\n"), entry.body)
        let headers = entry.body.components(separatedBy: "\n").filter { $0.range(of: #"^[A-C]\. "#, options: .regularExpression) != nil }
        XCTAssertEqual(headers.count, 3)
        for line in headers { XCTAssertEqual(SystemDictionary.classifyLine(line), .posHeader, line) }
    }

    func testLetteredSectionsGroupByTranscriptionAndMergeVerbs() throws {
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: recordBilingual, term: "record"))
        XCTAssertEqual(entry.pronunciations, [
            PronunciationGroup(label: "noun", variants: [br("ˈrɛkɔːd"), am("ˈrɛkərd")]),
            PronunciationGroup(label: "verb", variants: [br("rɪˈkɔːd"), am("rəˈkɔrd")]),
        ])   // the phrasal verb's transcription is not a reading of the headword
    }

    func testLetteredSectionsWithoutTranscriptionsInheritTheCurrentReading() {
        let raw = "record | ˈrɛkɔːd | A. noun ① a note B. transitive verb | rɪˈkɔːd | ① save a clip C. intransitive verb ① capture sound D. adjective ① available to capture"
        XCTAssertEqual(groups(raw), [
            PronunciationGroup(label: "noun", variants: [plain("ˈrɛkɔːd")]),
            PronunciationGroup(label: "verb, adjective", variants: [plain("rɪˈkɔːd")]),
        ])
    }

    func testSingleReadingHasEmptyLabel() {
        let raw = "tomato | BrE təˈmɑːtəʊ, AmE təˈmeɪdoʊ | noun plural tomatoes ① countable (fruit) a red fruit ② uncountable (colour) bright red"
        let entry = SystemDictionary.parse(raw: raw, term: "tomato")
        XCTAssertEqual(entry?.headword, "tomato")
        XCTAssertEqual(entry?.body.hasPrefix("noun plural tomatoes\n① "), true)
        XCTAssertEqual(entry?.pronunciations, [PronunciationGroup(label: "", variants: [br("təˈmɑːtəʊ"), am("təˈmeɪdoʊ")])])
    }

    func testSeveralAlternatesPerAccentKeepPrintedOrder() {
        let raw = "schedule | BrE ˈʃɛdjuːl, ˈskɛdjuːl, AmE ˈskɛˌdʒul, ˈskɛdʒəl | A. noun ① a timetable B. transitive verb plan for a time"
        XCTAssertEqual(SystemDictionary.parse(raw: raw, term: "schedule")?.pronunciations, [
            PronunciationGroup(label: "", variants: [br("ˈʃɛdjuːl"), br("ˈskɛdjuːl"), am("ˈskɛˌdʒul"), am("ˈskɛdʒəl")]),
        ])
    }

    func testHeadTranscriptionCoversAllUnlabelledSectionsAsOneReading() throws {
        let raw = "either | BrE ˈʌɪðə, ˈiːðə, AmE ˈiðər, ˈaɪðər | A. adjective attributive ① one or the other B. pronoun plus singular verb each of two C. conjunction used before alternatives D. adverb also"
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "either"))
        XCTAssertEqual(entry.pronunciations, [
            PronunciationGroup(label: "", variants: [br("ˈʌɪðə"), br("ˈiːðə"), am("ˈiðər"), am("ˈaɪðər")]),
        ])
        XCTAssertTrue(entry.body.contains("\n\nB. pronoun plus singular verb each of two"), entry.body)
        XCTAssertTrue(entry.body.contains("\n\nD. adverb also"), entry.body)
    }

    // MARK: - Homograph numbers and other homographs

    private let lead1 = "lead 1 | BrE liːd, AmE lid | A. transitive verb past tense, past participle led ① guide someone ② be in charge B. intransitive verb past tense, past participle led go first C. noun ① first place D. adjective main PHRASAL VERBS lead off A. transitive verb begin"
    private let lead2 = "lead 2 | BrE lɛd, AmE lɛd | noun ① a soft grey metal ② pencil core"

    func testHomographNumberIsDroppedFromHeadword() {
        XCTAssertEqual(SystemDictionary.parse(raw: lead1, term: "lead")?.headword, "lead")
        XCTAssertEqual(SystemDictionary.parse(raw: lead2, term: "lead")?.headword, "lead")
        let present = "present 1 | AmE ˈprɛznt | A. adjective ① here ② now B. noun uncountable the current time"
        let entry = SystemDictionary.parse(raw: present, term: "present")
        XCTAssertEqual(entry?.headword, "present")
        XCTAssertEqual(entry?.pronunciation, "AmE ˈprɛznt")
        XCTAssertEqual(entry?.pronunciations, [PronunciationGroup(label: "", variants: [am("ˈprɛznt")])])
    }

    func testHomographsWithDifferentTranscriptionsStaySeparate() {
        XCTAssertEqual(groups(lead1, lead2), [
            PronunciationGroup(label: "verb, noun, adjective", variants: [br("liːd"), am("lid")]),
            PronunciationGroup(label: "noun", variants: [br("lɛd"), am("lɛd")]),
        ])
    }

    func testHomographsSharingATranscriptionMerge() {
        let present1 = "present 1 | AmE ˈprɛznt | A. adjective ① here ② now B. noun uncountable the current time"
        let present2 = "present 2 A. noun | AmE ˈprɛznt | a gift B. transitive verb | BrE prɪˈzɛnt, AmE priˈzɛnt | ① hand over ② show C. reflexive verb show oneself"
        XCTAssertEqual(SystemDictionary.parse(raw: present2, term: "present")?.headword, "present")
        XCTAssertEqual(groups(present1, present2), [
            PronunciationGroup(label: "adjective, noun", variants: [am("ˈprɛznt")]),
            PronunciationGroup(label: "verb", variants: [br("prɪˈzɛnt"), am("priˈzɛnt")]),
        ])
    }

    func testLiveHomographs() {
        let live1 = "live 1 | BrE lɪv, AmE lɪv | A. transitive verb spend one's days B. intransitive verb ① be alive ② dwell"
        let live2 = "live 2 | BrE lʌɪv, AmE laɪv | A. adjective ① not dead ② broadcast as it happens B. adverb as it happens"
        XCTAssertEqual(groups(live1, live2), [
            PronunciationGroup(label: "verb", variants: [br("lɪv"), am("lɪv")]),
            PronunciationGroup(label: "adjective, adverb", variants: [br("lʌɪv"), am("laɪv")]),
        ])
    }

    func testInflectionNoteBecomesItsOwnGroup() {
        let raw = "read | BrE riːd, AmE rid | A. transitive verb past tense, past participle read | red | ① look at words ② study B. intransitive verb past tense, past participle read | red | look at words C. noun informal a session of reading"
        let entry = SystemDictionary.parse(raw: raw, term: "read")
        XCTAssertEqual(entry?.headword, "read")
        XCTAssertEqual(entry?.pronunciation, "BrE riːd, AmE rid")
        XCTAssertEqual(entry?.pronunciations, [
            PronunciationGroup(label: "verb, noun", variants: [br("riːd"), am("rid")]),
            PronunciationGroup(label: "past tense, past participle read", variants: [plain("red")]),
        ])
    }

    func testRelatedRecordsAreNotHomographs() {
        XCTAssertTrue(SystemDictionary.isEntry(lead2, for: "lead"))
        XCTAssertTrue(SystemDictionary.isEntry("present 2 A. noun | AmE ˈprɛznt | a gift", for: "present"))
        XCTAssertTrue(SystemDictionary.isEntry("Apollo 11 | BrE | noun a mission", for: "Apollo 11"))
        XCTAssertFalse(SystemDictionary.isEntry("lede | liːd | (also lead) noun the opening line", for: "lead"))
        XCTAssertFalse(SystemDictionary.isEntry("LED | BrE ˌɛliːˈdiː | abbreviation a small lamp", for: "led"))
        XCTAssertFalse(SystemDictionary.isEntry("lead", for: "lead"))
    }

    func testRecordElementTypeIDsSkipUnexpectedElements() {
        let dictionary: CFTypeID = 42
        let record: CFTypeID = 43
        let unexpected: CFTypeID = 44
        let types = [dictionary, unexpected, record, dictionary]
        XCTAssertEqual(types.filter { DictionaryRecords.acceptsElement(typeID: $0, expected: dictionary) },
                       [dictionary, dictionary])
        XCTAssertEqual(types.filter { DictionaryRecords.acceptsElement(typeID: $0, expected: record) }, [record])
        XCTAssertFalse([unexpected].contains { DictionaryRecords.acceptsElement(typeID: $0, expected: record) })
    }

    func testHomographTextsKeepUniquePlainEntriesFromTheMatchingDictionary() {
        let publicText = "Apollo 11 | BrE | noun a mission"
        let other = "Apollo 11 2 A. noun | AmE | a second sense"
        let related = "Apollo 11 crew | kruː | noun a group"
        let texts = [other, related, publicText, other]
        XCTAssertEqual(DictionaryRecords.matchingTexts(texts, for: "Apollo 11", publicText: publicText),
                       [other, publicText])
        XCTAssertNil(DictionaryRecords.matchingTexts([other, related], for: "Apollo 11", publicText: publicText))
        XCTAssertNil(DictionaryRecords.matchingTexts(texts, for: "Apollo 11", publicText: related))
        let markup = "<name> | BrE | noun a label"
        XCTAssertNil(DictionaryRecords.matchingTexts([markup], for: "<name>", publicText: markup))
    }

    // MARK: - Monolingual Oxford layouts

    func testMonolingualSectionsWithUnlabelledTranscriptions() throws {
        let raw = "record noun | ˈrɛkɔːd | 1 a written account. 2 a disc. verb [with object] | rɪˈkɔːd | 1 set down in writing. DERIVATIVES recordable | rɪˈkɔːdəbl | adjective"
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "record"))
        XCTAssertEqual(entry.headword, "record")
        XCTAssertEqual(entry.pronunciation, "ˈrɛkɔːd")
        XCTAssertTrue(entry.body.hasPrefix("noun 1 a written account."), entry.body)
        XCTAssertTrue(entry.body.contains("\n\nverb [with object]  rɪˈkɔːd\n"), entry.body)
        XCTAssertEqual(SystemDictionary.classifyLine("verb [with object]  rɪˈkɔːd"), .posHeader)
        XCTAssertEqual(entry.pronunciations, [
            PronunciationGroup(label: "noun", variants: [plain("ˈrɛkɔːd")]),
            PronunciationGroup(label: "verb", variants: [plain("rɪˈkɔːd")]),
        ])
    }

    func testSectionTranscriptionFollowsAParenthesisedInflectionList() {
        let raw = "segment noun | ˈsɛɡmənt | a piece of a tile: label each segment verb (segments, segmenting or segmented) [with object] | sɛɡˈmɛnt | cut a tile into pieces."
        XCTAssertEqual(groups(raw), [
            PronunciationGroup(label: "noun", variants: [plain("ˈsɛɡmənt")]),
            PronunciationGroup(label: "verb", variants: [plain("sɛɡˈmɛnt")]),
        ])

        let example = "segment noun | ˈsɛɡmənt | a piece named for a verb (segments, segmenting or segmented) [with object] | sɛɡˈmɛnt | a sample."
        XCTAssertEqual(SystemDictionary.pronunciationReadings(inEntry: example), [
            SystemDictionary.PronunciationReading(kind: .sections(["noun"]), variants: [plain("ˈsɛɡmənt")]),
        ])
    }

    func testSectionTranscriptionFollowsASentenceAndParenthesisedInflections() {
        let raw = "permit noun | ˈpəːmɪt | a slip for a site. verb (permits, permitting, permitted) [with object] | pəˈmɪt | let a visitor in."
        XCTAssertEqual(groups(raw), [
            PronunciationGroup(label: "noun", variants: [plain("ˈpəːmɪt")]),
            PronunciationGroup(label: "verb", variants: [plain("pəˈmɪt")]),
        ])
    }

    func testSectionTranscriptionFollowsASenseNumberAndGrammarNote() {
        let raw = "implant noun | ˈɪmplɑːnt | an insert for a model. verb 1 [with object] | ɪmˈplɑːnt | place an insert. 2 [no object] regional | ɪmplænt | settle into place."
        XCTAssertEqual(groups(raw), [
            PronunciationGroup(label: "noun", variants: [plain("ˈɪmplɑːnt")]),
            PronunciationGroup(label: "verb", variants: [plain("ɪmˈplɑːnt")]),
        ])

        let example = "implant noun | ˈɪmplɑːnt | an insert named for the verb 1 [with object] | ɪmˈplɑːnt | a sample."
        XCTAssertEqual(SystemDictionary.pronunciationReadings(inEntry: example), [
            SystemDictionary.PronunciationReading(kind: .sections(["noun"]), variants: [plain("ˈɪmplɑːnt")]),
        ])
    }

    func testHeadwordUsageNoteStaysWithThePartOfSpeechInTheBody() throws {
        let raw = "recount (usually recount a story) verb [with object] | rɪˈkaʊnt, riˈkaʊnt | describe a scene. noun | ˈriːkaʊnt | a second tally."
        let expected = [
            PronunciationGroup(label: "verb", variants: [plain("rɪˈkaʊnt"), plain("riˈkaʊnt")]),
            PronunciationGroup(label: "noun", variants: [plain("ˈriːkaʊnt")]),
        ]
        XCTAssertEqual(groups(raw), expected)
        XCTAssertTrue(SystemDictionary.isEntry(raw, for: "recount"))
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "recount"))
        XCTAssertEqual(entry.headword, "recount")
        XCTAssertEqual(entry.pronunciation, "rɪˈkaʊnt, riˈkaʊnt")
        XCTAssertTrue(entry.body.hasPrefix("(usually recount a story) verb [with object] describe a scene."), entry.body)
        XCTAssertEqual(entry.pronunciations, expected)

        let remark = "recount noun | ˈriːkaʊnt | a second tally (usually recount a story) uses the verb | rɪˈkaʊnt | a sample."
        XCTAssertEqual(SystemDictionary.pronunciationReadings(inEntry: remark), [
            SystemDictionary.PronunciationReading(kind: .sections(["noun"]), variants: [plain("ˈriːkaʊnt")]),
        ])
        let related = "recount form (usually recount a story) noun | ˈriːkaʊnt | a tally sheet."
        XCTAssertFalse(SystemDictionary.isEntry(related, for: "recount"))
    }

    func testCompleteSectionTranscriptionDoesNotRequirePrecedingPunctuation() {
        let head = "contrast noun | ˈkɒntrɑːst |"
        for label in ["verb", "verb [with object]"] {
            let raw = "\(head) 1 a striking difference: notice the contrast \(label) | kənˈtrɑːst | 1 point out a difference."
            XCTAssertEqual(groups(raw), [
                PronunciationGroup(label: "noun", variants: [plain("ˈkɒntrɑːst")]),
                PronunciationGroup(label: "verb", variants: [plain("kənˈtrɑːst")]),
            ], raw)
        }

        for body in [
            "1 a difference between a verb and a noun | kənˈtrɑːst | a sample.",
            "1 a difference between verbs (see also verb | kənˈtrɑːst |).",
            "1 a difference between verbs (see cases | see also verb | kənˈtrɑːst |).",
            "1 a striking difference | verb | kənˈtrɑːst | a sample.",
            "1 a striking difference: notice the contrast verb | kənˈtrɑːst",
            "1 a striking difference: notice the contrast verb | another example | a sample.",
        ] {
            XCTAssertEqual(SystemDictionary.pronunciationReadings(inEntry: "\(head) \(body)"), [
                SystemDictionary.PronunciationReading(kind: .sections(["noun"]), variants: [plain("ˈkɒntrɑːst")]),
            ], body)
        }
    }

    func testPartOfSpeechAtEndOfDefinitionDoesNotClaimExampleField() {
        for example in ["red", "r\u{0303}ed", "r‿ed"] {
            let raw = "read verb | riːd | 1 label each noun and verb | \(example) | a sample."
            XCTAssertEqual(SystemDictionary.parse(raw: raw, term: "read")?.pronunciations, [
                PronunciationGroup(label: "", variants: [plain("riːd")]),
            ], raw)
        }
    }

    func testSectionWithoutBoundaryAcceptsStressMarksAndNonASCIILetters() {
        for ipa in ["ˈred", "ˌred", "rɛd", "reːd"] {
            let raw = "read verb | riːd | 1 label each noun and verb | \(ipa) | a sample."
            XCTAssertEqual(groups(raw), [
                PronunciationGroup(label: "verb", variants: [plain("riːd")]),
                PronunciationGroup(label: "verb", variants: [plain(ipa)]),
            ], raw)
        }
    }

    func testSectionWithClearBoundaryKeepsASCIITranscription() {
        for boundary in [". ", "! ", "? ", " [in a list] ", " (in a list) ", "\n    ", " B. "] {
            let raw = "read noun | rid | 1 label each noun and verb\(boundary)transitive verb | red | a sample."
            XCTAssertEqual(groups(raw), [
                PronunciationGroup(label: "noun", variants: [plain("rid")]),
                PronunciationGroup(label: "verb", variants: [plain("red")]),
            ], raw)
        }
    }

    func testMonolingualSectionWithoutTranscriptionInheritsTheCurrentReading() {
        let raw = "close adjective | kləʊs | 1 near. adverb 1 near. verb | kləʊz | 1 shut."
        XCTAssertEqual(groups(raw), [
            PronunciationGroup(label: "adjective, adverb", variants: [plain("kləʊs")]),
            PronunciationGroup(label: "verb", variants: [plain("kləʊz")]),
        ])
    }

    func testMonolingualInflectionPrintedBeforeTheHeadwordTranscription() throws {
        let raw = "read verb (past and past participle read | rɛd |) [with object] | riːd | 1 look at words: she read the note | he reads music. noun [usually in singular] | riːd | a session of reading. adjective [with submodifier] | rɛd | having knowledge from books."
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "read"))
        XCTAssertEqual(entry.headword, "read")
        XCTAssertEqual(entry.pronunciation, "riːd")
        XCTAssertTrue(entry.body.hasPrefix("verb (past and past participle read | rɛd |) [with object] 1 look at words"), entry.body)
        XCTAssertEqual(entry.pronunciations, [
            PronunciationGroup(label: "verb, noun", variants: [plain("riːd")]),
            PronunciationGroup(label: "adjective", variants: [plain("rɛd")]),
            PronunciationGroup(label: "past and past participle read", variants: [plain("rɛd")]),
        ])
    }

    func testMonolingualHomographsWithHeadTranscription() {
        let lead1 = "lead 1 | liːd | verb (past and past participle led | lɛd |) [with object] 1 guide someone. 2 be in charge. noun 1 first place. PHRASES lead the way | liːd ðə weɪ | go first"
        let lead2 = "lead 2 | lɛd | noun 1 a soft grey metal."
        XCTAssertEqual(SystemDictionary.parse(raw: lead1, term: "lead")?.headword, "lead")
        XCTAssertEqual(groups(lead1, lead2), [
            PronunciationGroup(label: "verb, noun", variants: [plain("liːd")]),
            PronunciationGroup(label: "noun", variants: [plain("lɛd")]),
            PronunciationGroup(label: "past and past participle led", variants: [plain("lɛd")]),
        ])
    }

    func testMonolingualHeadWithSeveralPartsOfSpeech() {
        let raw = "either | ˈʌɪðə, ˈiːðə | conjunction, adverb 1 used before alternatives. PHRASES either way | ˈʌɪðə weɪ | in any case"
        XCTAssertEqual(SystemDictionary.parse(raw: raw, term: "either")?.pronunciations, [
            PronunciationGroup(label: "", variants: [plain("ˈʌɪðə"), plain("ˈiːðə")]),
        ])
    }

    // MARK: - What produces no groups

    func testPinyinAndEmptyFieldsProduceNoGroups() {
        let chinese = "会议 huìyì noun ① （指集会） a gathering▸ 出席会议 attend one"
        XCTAssertEqual(SystemDictionary.parse(raw: chinese, term: "会议")?.pronunciations, [])
        XCTAssertEqual(SystemDictionary.parse(raw: "rock 'n' roll | BrE | noun a music genre", term: "rock 'n' roll")?.pronunciations, [])
        XCTAssertEqual(SystemDictionary.parse(raw: "record | ˈrɛkərd, rəˈkôrd | noun a note", term: "record")?.pronunciations, [])
    }

    func testExampleFieldsDoNotReplaceAMissingHeadTranscription() {
        for field in ["", "BrE", "rôk"] {
            let raw = "rock | \(field) | noun a stone | gravel | pebbles"
            XCTAssertEqual(SystemDictionary.pronunciationGroups(inEntry: raw), [], raw)
        }
    }

    func testSectionTranscriptionCanFollowAMissingHeadTranscription() {
        let raw = "rock | BrE | noun a stone | gravel | pebbles. verb | ɹɒk | 1 move back and forth."
        XCTAssertEqual(SystemDictionary.pronunciationReadings(inEntry: raw), [
            SystemDictionary.PronunciationReading(kind: .sections(["verb"]), variants: [plain("ɹɒk")]),
        ])
    }

    func testPartOfSpeechAndInflectionWordsInsideDefinitionsDoNotOwnExampleFields() {
        for definition in ["a stone named for a verb", "something from the past"] {
            let raw = "rock noun | ɹɒk | 1 \(definition) | gravel | pebbles. verb | ɹɑk | 1 sway."
            XCTAssertEqual(groups(raw), [
                PronunciationGroup(label: "noun", variants: [plain("ɹɒk")]),
                PronunciationGroup(label: "verb", variants: [plain("ɹɑk")]),
            ], raw)
        }
    }

    func testFieldValidation() {
        XCTAssertNil(SystemDictionary.pronunciationVariants(inField: " BrE "))
        XCTAssertNil(SystemDictionary.pronunciationVariants(inField: " the speech caused a stir "))
        XCTAssertNil(SystemDictionary.pronunciationVariants(inField: ""))
        XCTAssertEqual(SystemDictionary.pronunciationVariants(inField: " təˈmɑːtəʊ, -ˈmeɪt- "), [plain("təˈmɑːtəʊ")])
        XCTAssertEqual(SystemDictionary.pronunciationVariants(inField: " BrE ˌʌɪs ˈkriːm, AmE ˈaɪs ˌkrim "),
                       [br("ˌʌɪs ˈkriːm"), am("ˈaɪs ˌkrim")])
    }

    func testIPAValidator() {
        for ipa in ["ˈrɛkɔːd", "rəˈkɔrd", "ˌsɛr(ə)nˈdɪpɪti", "ˌʌɪs ˈkriːm", "red", "lid", "θɪŋ", "ˈbʌtə‿ɹ", "ˈæp(ə)l"] {
            XCTAssertTrue(IPATranscription.isValid(ipa), ipa)
        }
        for text in ["", "   ", "xuéxí", "huìyì", "rəˈkôrd", "BrE", "AmE ˈrɛkərd", "she read it", "1", "ˈ", "re|d", "a, b"] {
            XCTAssertFalse(IPATranscription.isValid(text), text)
        }
    }

    func testIPAValidatorRejectsCombiningPinyinTonesAndKeepsIPADiacritics() {
        for pinyin in ["xué", "nǐ hǎo", "xue\u{0301}", "ni\u{030C} ha\u{030C}o", "ma\u{0300}", "ma\u{0304}"] {
            XCTAssertFalse(IPATranscription.isValid(pinyin), pinyin)
        }
        for ipa in ["n\u{0329}", "t\u{0361}ʃ", "a\u{0303}"] {
            XCTAssertTrue(IPATranscription.isValid(ipa), ipa)
        }
    }

    // MARK: - Head splitting

    func testSplitHead() {
        XCTAssertEqual(SystemDictionary.splitHead("lead 1", term: "lead").headword, "lead")
        XCTAssertEqual(SystemDictionary.splitHead("record A. noun", term: "record").label, "A. noun")
        XCTAssertEqual(SystemDictionary.splitHead("present 2 A. noun", term: "present").headword, "present")
        XCTAssertEqual(SystemDictionary.splitHead("record noun", term: "record").label, "noun")
        XCTAssertEqual(SystemDictionary.splitHead("Apollo 11", term: "apollo 11").headword, "Apollo 11")
        XCTAssertEqual(SystemDictionary.splitHead("noun phrase", term: "noun phrase").headword, "noun phrase")
        XCTAssertEqual(SystemDictionary.splitHead("serendipity", term: "serendipity").label, "")
    }

    func testSplitHeadKeepsThePrintedPrefixWithLenientPhraseMatching() {
        let split = SystemDictionary.splitHead("Róck  ’n’ roll. 2 A. noun", term: "rock 'n' roll")
        XCTAssertEqual(split.headword, "Róck  ’n’ roll.")
        XCTAssertEqual(split.label, "A. noun")
    }

    func testSplitHeadPreservesNumberedAndPartOfSpeechHeadwords() {
        for term in ["Catch-22", "A", "verb", "会议"] {
            XCTAssertEqual(SystemDictionary.splitHead(term, term: term).headword, term)
            let line = SystemDictionary.splitHead("\(term) noun", term: term)
            XCTAssertEqual(line.headword, term)
            XCTAssertEqual(line.label, "noun")
        }
        XCTAssertEqual(SystemDictionary.splitHead("Apollo 110 noun", term: "Apollo 11").headword, "Apollo 110")
    }

    func testWordsInTheLookedUpHeadwordDoNotBecomeSectionLabels() {
        let raw = "noun phrase | ˌnaʊn ˈfreɪz | noun 1 a grammar label. abbreviation | ɛn piː | 1 a short label."
        XCTAssertEqual(SystemDictionary.parse(raw: raw, term: "noun phrase")?.pronunciations, [
            PronunciationGroup(label: "noun", variants: [plain("ˌnaʊn ˈfreɪz")]),
            PronunciationGroup(label: "abbreviation", variants: [plain("ɛn piː")]),
        ])
    }

    func testSpacedTermMatchesNumberedHeadword() {
        let raw = "ice cream 1 | BrE ˌʌɪs ˈkriːm | noun a frozen dessert"
        XCTAssertEqual(SystemDictionary.parse(raw: raw, term: "ice cream")?.headword, "ice cream")
    }

    func testEmptyTermHasNoGroups() {
        XCTAssertEqual(SystemDictionary.pronunciationGroups(for: "   "), [])
    }
}
