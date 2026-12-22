import XCTest
@testable import GlossPop

final class SystemDictionaryFullEntryTests: XCTestCase {
    /// Invented entries in the layout of the bilingual dictionary, by the term that is looked up: like the system's
    /// search, each term brings back its homographs, the words it is a form of, and some that only look alike.
    private let search: [String: [String]] = [
        "zig": ["zig 1 | BrE zɪɡ, AmE zɪɡ | verb past tense, past participle zog ① (turn sharply) 急转", "zig 2 | BrE zɪɡ | noun ① (a hat) 帽子"],
        "zog": [
            "zig 1 | BrE zɪɡ, AmE zɪɡ | verb past tense, past participle zog ① (turn sharply) 急转", "zig 2 | BrE zɪɡ | noun ① (a hat) 帽子",
            "zog 1 | BrE zɒɡ, AmE zɑɡ | past tense, past participle → zig1 A, B", "zog 2 | BrE zɒɡ, AmE zɑɡ | noun ① (the near side) 近侧",
        ],
        "zag": ["zag | BrE zaɡ, AmE zæɡ | plural → zig2"],
        "zug": ["zug | BrE zʌɡ, AmE zəɡ | noun ① (a kind of bread) 面包", "ZUG | BrE zɛdjuːˈdʒiː | abbreviation 祖格组织"],
        "loop": ["loop | BrE luːp | plural → loop"],
        "zaxes": ["zaxe, US zax | BrE zaks, AmE zæks | noun ① (a tool) 工具", "zaxis | BrE ˈzaksɪs | noun plural zaxes | ˈzaksiːz | ① (a line) 轴线", "zaks | BrE zaks | noun ① (a fish) 鱼"],
        "zaxe": ["zaxe, US zax | BrE zaks, AmE zæks | noun ① (a tool) 工具"],
        "zunning": ["zun | BrE zʌn | verb present participle zunning ① (move) 跑", "zunning | BrE ˈzʌnɪŋ | noun ① (exercise) 锻炼"],
    ]

    private func records(_ word: String) -> [SystemDictionary.Record] {
        (search[word] ?? []).map { .init(name: String($0.prefix { $0 != " " && $0 != "," }), text: $0) }
    }

    /// `public` is the text the system's single-entry lookup would return.
    private func full(_ word: String, public text: Int = 0) throws -> SystemDictionary.Entry {
        let all = records(word)
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: all[text].text, term: word))
        return SystemDictionary.fullEntry(entry, text: all[text].text, term: word, records: all, referenced: records)
    }

    private func lines(_ entry: SystemDictionary.Entry) -> [String] { entry.body.split(separator: "\n").map(String.init) }

    func testAFormThatOnlyRefersElsewhereShowsWhatItRefersToAndItsHomographs() throws {
        let entry = try full("zog", public: 2)
        XCTAssertEqual(entry.headword, "zog", "the card stays headed by the form that was looked up")
        XCTAssertEqual(entry.pronunciation, "BrE zɒɡ, AmE zɑɡ")
        XCTAssertEqual(Array(lines(entry).prefix(2)), ["zog¹", "past tense, past participle → zig"])
        for text in ["急转", "zog²", "近侧"] { XCTAssertTrue(entry.body.contains(text), "\(text) in \(entry.body)") }
        XCTAssertFalse(entry.body.contains("帽子"), "the other homograph of “zig” is not meant")
    }

    func testAnOutlineHasTheSensesWithoutExamples() {
        let body = "A. verb\n① (turn) 急转\n   · to zig left 向左急转\n② (stop) 停\nB. noun\n① (a turn) 急转弯\nPHRASAL VERBS\nzig off 离开"
        XCTAssertEqual(SystemDictionary.outline(of: body), "A. verb\n① (turn) 急转\n② (stop) 停\nB. noun\n① (a turn) 急转弯")
        XCTAssertEqual(SystemDictionary.outline(of: body, limit: 2), "A. verb\n① (turn) 急转\n…")
    }

    func testAReferenceToANumberedHomographFindsThatOne() throws {
        let entry = try full("zag")
        XCTAssertEqual(lines(entry).first, "plural → zig")
        XCTAssertTrue(entry.body.contains("帽子"))
        XCTAssertFalse(entry.body.contains("急转"))
    }

    func testAFormOfTwoWordsShowsBothAndNoLookalike() throws {
        let entry = try full("zaxes")
        XCTAssertEqual(entry.headword, "zaxe, US zax")
        XCTAssertTrue(SystemDictionary.isRedirect(headword: entry.headword, from: "zaxes"), "the card says what it leads to")
        XCTAssertTrue(entry.body.contains("工具"))
        XCTAssertTrue(lines(entry).contains("→ zaxis"), entry.body)
        XCTAssertTrue(entry.body.contains("轴线"))
        XCTAssertFalse(entry.body.contains("鱼"))
    }

    func testAFormWithAMeaningOfItsOwnPointsToItsBaseWord() throws {
        let entry = try full("zunning", public: 1)
        XCTAssertEqual(entry.headword, "zunning")
        XCTAssertTrue(entry.body.contains("锻炼"))
        XCTAssertEqual(lines(entry).last, "→ zun")
        XCTAssertFalse(entry.body.contains("move"), "only a pointer, not another whole entry")
    }

    func testAnEntryWithAMeaningAndNoHomographStaysAsItIs() throws {
        XCTAssertEqual(try full("zug").body, SystemDictionary.parse(raw: search["zug"]![0], term: "zug")?.body, "“ZUG” is another word")
        XCTAssertEqual(try full("loop").body, "plural → loop", "a reference to a reference is not followed")
    }

    func testEveryReadingOfAChineseWordIsListedCurrentOnesFirst() throws {
        let texts = ["甲乙 jiǎyí adjective literary bygone", "甲乙 jiǎyǐ A. adjective cheap▸ 甲乙很好。 Very good.", "甲乙 jiàyì → 丙丁, 戊己"]
        let records = texts.map { SystemDictionary.Record(name: "甲乙", text: $0) } + [.init(name: "甲乙人", text: "甲乙人 jiǎyǐrén noun person")]
        let entry = SystemDictionary.fullEntry(try XCTUnwrap(SystemDictionary.parse(raw: texts[0], term: "甲乙")), text: texts[0], term: "甲乙", records: records) { _ in [] }
        XCTAssertEqual(entry.pronunciation, "jiǎyǐ / jiǎyí")
        XCTAssertEqual(lines(entry).filter { SystemDictionary.classifyLine($0) == .sectionHeader && $0.hasPrefix("甲乙") }, ["甲乙¹ jiǎyǐ", "甲乙² jiǎyí", "甲乙³ jiàyì"])
        XCTAssertFalse(entry.body.contains("person"))
    }

    func testANeutralToneReadingIsAReading() throws {
        let records = [
            SystemDictionary.Record(name: "甲", text: "甲 jia auxiliary ① used after a verb", pinyin: "jia"),
            SystemDictionary.Record(name: "甲", text: "甲 1 jiǎ A. verb finish", pinyin: "jiǎ"),
        ]
        let entry = SystemDictionary.fullEntry(try XCTUnwrap(SystemDictionary.parse(raw: records[0].text, term: "甲")), text: records[0].text, term: "甲", records: records) { _ in [] }
        XCTAssertEqual(entry.pronunciation, "jia / jiǎ")
        XCTAssertEqual(lines(entry).filter { SystemDictionary.classifyLine($0) == .sectionHeader }, ["甲¹ jia", "甲² jiǎ"])
        XCTAssertFalse(entry.body.contains("jia auxiliary"), entry.body)
        XCTAssertNotEqual(SystemDictionary.classifyLine("甲 noun phrase"), .sectionHeader)
    }

    func testAChineseEntryThatOnlyNamesAnotherWordShowsItsMeaning() throws {
        let entry = SystemDictionary.fullEntry(
            try XCTUnwrap(SystemDictionary.parse(raw: "甲丙 jiǎbǐng noun → 甲种丙型jiǎzhǒng bǐngxíng", term: "甲丙")), text: "", term: "甲丙",
            records: [.init(name: "甲丙", text: "甲丙 jiǎbǐng noun → 甲种丙型jiǎzhǒng bǐngxíng")]
        ) { _ in [.init(name: "甲种丙型", text: "甲种丙型 jiǎzhǒng bǐngxíng noun fast railway")] }
        XCTAssertEqual(lines(entry), ["→ 甲种丙型", "noun fast railway"])
        XCTAssertNil(SystemDictionary.chineseReference(in: "verb know clearly→ 丙丁, 戊己"))
        XCTAssertNil(SystemDictionary.chineseReference(in: "verb know clearly → 丙丁 bǐngdīng"), "it has a meaning of its own")
        XCTAssertEqual(SystemDictionary.chineseReference(in: "（甲鐵）\nnoun → 丙丁bǐngdīng"), "丙丁", "after the Traditional form")
    }

    func testTheTraditionalFormAndNumberBeforeThePinyinAreNotTheMeaning() throws {
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: "甲 2 （曱） jiǎ verb know clearly", term: "甲"))
        XCTAssertEqual(entry.pronunciation, "jiǎ")
        XCTAssertEqual(lines(entry), ["（曱）", "verb know clearly"])
    }

    func testALiteraryReadingIsToldBehindTheTraditionalForm() throws {
        let records = ["甲 1 （曱） jiǎ verb literary bygone", "甲 2 （曱） jiá verb know clearly → 丙丁 bǐngdīng", "甲 3 （曱） jiā → 丙丁"].map { SystemDictionary.Record(name: "甲", text: $0) }
        let entry = SystemDictionary.fullEntry(try XCTUnwrap(SystemDictionary.parse(raw: records[0].text, term: "甲")), text: records[0].text, term: "甲", records: records) { _ in [] }
        XCTAssertEqual(entry.pronunciation, "jiá / jiǎ", "current first, and no reading that only refers elsewhere")
    }

    func testReferencesAreToldFromMeanings() {
        for (body, headword, number) in [
            ("past tense → go A, B", "go", nil), ("plural → mouse", "mouse", nil), ("past tense → see1", "see", 1),
            ("past tense, past participle (mainly British) → spell3", "spell", 3), ("plural noun → goose A", "goose", nil),
            ("plural form of mouse.", "mouse", nil), ("past of go1.", "go", 1), ("→ be", "be", nil), ("noun → vitamin B", "vitamin B", nil),
            ("noun → plan B", "plan B", nil),
        ] as [(String, String, Int?)] {
            let reference = SystemDictionary.reference(in: body)
            XCTAssertEqual(reference?.headword, headword, body)
            XCTAssertEqual(reference?.number, number, body)
        }
        for body in ["noun ① (a hat) 帽子", "A. present participle → lie1 A\nB. noun 说谎", "a small hat worn at sea for luck.", ""] {
            XCTAssertNil(SystemDictionary.reference(in: body), body)
        }
    }

    /// "color" said "US = colour" and nothing else, "anyone" "= anybody".
    func testAnotherSpellingIsFollowedToItsMeaning() throws {
        let entries = [
            "zolour": "zolour | BrE ˈzʌlə | British A. noun ① (hue) 颜色 ▸ a bright zolour 亮色", "zould": "zould 1 British, zold US | BrE zəʊld | noun ① (shape) 模具",
            "zantidote": "zantidote | BrE ˈzantɪdəʊt | noun 解毒", "zpurge": "zpurge | BrE zpəːdʒ | transitive verb 清除", "zloop": "zloop | BrE zluːp | noun = zcolor",
        ]
        let second = "zould 2 British, zold US | BrE zəʊld | noun (fungus) 霉菌"
        func shown(_ raw: String, _ term: String) throws -> [String] {
            let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: term))
            return lines(SystemDictionary.fullEntry(entry, text: raw, term: term, records: [.init(name: term, text: raw)]) { word in
                (entries[word].map { [$0] } ?? []).map { .init(name: word, text: $0) } + (word == "zould" ? [.init(name: word, text: second)] : [])
            }).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        XCTAssertEqual(try shown("zolor | BrE ˈzʌlə | noun, transitive verb US = zolour", "zolor"),
                       ["noun, transitive verb US = zolour", "→ zolour", "British", "A. noun", "① (hue) 颜色", "· a bright zolour 亮色"])
        let both = try shown("zold | BrE zəʊld | noun, transitive verb US = zould1, zould2", "zold")
        XCTAssertEqual(both.filter { $0.hasPrefix("→") }, ["→ zould¹", "→ zould²"])
        XCTAssertTrue(both.contains { $0.contains("模具") } && both.contains { $0.contains("霉菌") }, "\(both)")
        let sections = try shown("zdetox informal | BrE ˈziːtɒks | A. noun = zantidoteB. transitive or intransitive verb | BrE ziːˈtɒks | = zpurge", "zdetox")
        XCTAssertTrue(sections.contains { $0.contains("解毒") } && sections.contains { $0.contains("清除") }, "\(sections)")
        // Not to a word that is only a reference itself, one that is not there, or beside a meaning.
        for raw in ["zcolor | BrE ˈzʌlə | noun = zloop", "zcolor | BrE ˈzʌlə | abbreviation = zxyz", "zcolor | BrE ˈzʌlə | noun ① 颜色 ② = zolour"] {
            XCTAssertFalse(try shown(raw, "zcolor").contains { $0.hasPrefix("→") }, raw)
        }
        for (body, words) in [("abbreviation = application 5", ["application"]), ("A. noun = doctor A1", ["doctor"]), ("noun the sum a = b", ["b"]), ("noun a thing", [])] {
            XCTAssertEqual(SystemDictionary.equivalents(in: body).map(\.headword), words, body)
        }
    }

    func testAPhraseWithTwoSpellingsAndAnEntryUnderAnotherNameAreShown() throws {
        let raw = "zet cetera, zetcetera | BrE zɛt ˈsɛt(ə)rə | adverb 等等"
        for term in ["zet cetera", "Zet cetera"] { XCTAssertEqual(SystemDictionary.parse(raw: raw, term: term)?.body, "adverb 等等", term) }
        XCTAssertNil(SystemDictionary.parse(raw: "zet | BrE zɛt | noun 网", term: "zet cetera"), "only the first word")
        // "™" is filed as "TM".
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: "ZM abbreviation ① = zrademark A1 ② = Zranscendental Meditation", term: "\u{2124}"))
        let shown = SystemDictionary.fullEntry(entry, text: "", term: "\u{2124}", records: [.init(name: "ZM", text: "ZM abbreviation ① = zrademark A1")]) { word in
            word == "zrademark" ? [.init(name: word, text: "zrademark | BrE zreɪd | noun 商标")] : []
        }
        XCTAssertTrue(shown.body.hasSuffix("→ zrademark\nnoun 商标"), shown.body)
    }

    func testEitherSpellingHeadsTheEntryAndFormsLeadToTheFirst() throws {
        let raw = "zlavour British, zlavor US | BrE ˈzleɪvə, AmE ˈzleɪvər | A. noun ① (taste) 味道"
        for (term, headword, first, isRedirect) in [
            ("zlavour", "zlavour", "British, zlavor US", false), ("zlavor", "zlavor", "zlavour British, zlavor US", false),
            ("zlavours", "zlavour", "British, zlavor US", true),
        ] {
            let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: term))
            XCTAssertEqual(entry.headword, headword)
            XCTAssertEqual(lines(entry).prefix(2), [first, "A. noun"])
            XCTAssertEqual(SystemDictionary.isRedirect(headword: entry.headword, from: term), isRedirect, term)
        }
        XCTAssertEqual(SystemDictionary.parse(raw: "zapprox A. | BrE zəˈprɒks | adjective 大约的 B. verb ① 接近", term: "zapproxed")?.headword, "zapprox")
        XCTAssertEqual(SystemDictionary.parse(raw: "zetox informal | BrE ˈziːtɒks | noun 戒", term: "zetoxing")?.headword, "zetox")
        XCTAssertFalse(SystemDictionary.isRedirect(headword: "zehaviour, US zehavior", from: "zehavior"))
        // Two words, of which the second only looks like a label, and a note before the part of speech.
        for head in ["medium rare", "charm offensive", "rhyming slang", "Black British"] {
            XCTAssertEqual(SystemDictionary.splitHead(head, term: String(head.split(separator: " ")[0])).headword, head)
        }
        XCTAssertEqual(SystemDictionary.splitHead("flat (British) noun", term: "flat").label, "(British) noun")
    }

    func testLabelsOfRegionAndRegisterAreNotPartOfTheHeadword() throws {
        for (raw, term, usage) in [
            ("zlavour British, zlavor US | BrE ˈzleɪvə, AmE ˈzleɪvər | A. noun uncountable ① (taste) 味道", "zlavour", "British, zlavor US"),
            ("zetox informal | BrE ˈziːtɒks | A. noun = zetoxification", "zetox", "informal"),
            ("zetox informal derogatory A. noun | BrE ˈziːtɒks | ① (cure) 戒", "zetox", "informal derogatory"),
            ("zilogram (British also) zilogramme | BrE ˈzɪləɡram | noun 千克", "zilogram", "(British also) zilogramme"),
        ] {
            let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: term))
            XCTAssertEqual(entry.headword, term, raw)
            XCTAssertFalse(SystemDictionary.isRedirect(headword: entry.headword, from: term), raw)
            XCTAssertEqual(lines(entry).first, usage)
            XCTAssertTrue(entry.body.contains("noun"), entry.body)
        }
        // The letter of the first section belongs to the body, and other spellings to the headword.
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: "zapprox A. | BrE zəˈprɒks | adjective 大约的 B. verb ① (come close) 接近", term: "zapprox"))
        XCTAssertEqual(entry.headword, "zapprox")
        XCTAssertEqual(lines(entry).first, "A. adjective 大约的")
        XCTAssertEqual(SystemDictionary.parse(raw: "zaxe, US zax | zaks | noun a tool", term: "zaxe")?.headword, "zaxe, US zax")
    }

    /// The bilingual dictionary runs a section into the text before it.
    func testEverySectionBeginsAParagraph() throws {
        let raw = "zadvance | BrE zədˈvɑːns | A. intransitive verb ① (move) 前进 ② (rise) «price» 上涨B. transitive or intransitive verb ① (lend) 预支 ‹sum›"
            + "C. plural noun ▸ the zadvanced 先进者 D. zadvances plural noun (overtures) 求爱 E. in zadvance adverb phrase 预先 "
            + "PHRASAL VERBS zadvance on A. transitive verb [zadvance on sth] 逼近 ‹town›B. intransitive verb 推进"
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "zadvance"))
        let sections = lines(entry).filter { $0.range(of: #"^[A-H]\. "#, options: .regularExpression) != nil }
        XCTAssertEqual(sections.map { String($0.prefix(20)).trimmingCharacters(in: .whitespaces) }, [
            "A. intransitive verb", "B. transitive or int", "C. plural noun", "D. zadvances plural", "E. in zadvance adver", "A. transitive verb [",
            "B. intransitive verb",
        ])
        for section in sections { XCTAssertEqual(SystemDictionary.classifyLine(section), .posHeader, section) }
        // A letter that is not the next one, and initials, are text.
        for text in ["noun a vitamin, as in Vitamin B. Some noun phrase", "noun as in Vitamin A. This noun is new", "noun the U.S.A. noun phrase", "noun by George A. Zomero, a noun"] {
            XCTAssertEqual(SystemDictionary.formatBody(text), text)
        }
    }

    func testAPhraseInAListOfWordsIsNoHomograph() {
        let list = SystemDictionary.Record(name: "zear", text: "zear, nose, and throat noun ▸ zear, nose and throat (department) 耳鼻喉科")
        let piped = SystemDictionary.Record(name: "zear", text: "zear, nose, and throat | BrE zɪə | noun 耳鼻喉科")
        XCTAssertEqual(SystemDictionary.heads(of: list, term: "zear"), [])
        XCTAssertEqual(SystemDictionary.heads(of: piped, term: "zear"), ["zear, nose, and throat"])
        XCTAssertEqual(SystemDictionary.heads(of: .init(name: "zl", text: "zl, zL abbreviation 毫升"), term: "zl"), ["zl"])
        let spellings = SystemDictionary.Record(name: "zmail", text: "zmail, z-mail | BrE ˈziːmeɪl | noun 邮件")
        XCTAssertEqual(SystemDictionary.heads(of: spellings, term: "zmail"), ["zmail", "z-mail"])
        XCTAssertEqual(SystemDictionary.heads(of: .init(name: "丙丁", text: "丙丁bǐngdīng noun"), term: "丙丁"), ["丙丁"])
    }

    func testCapitalsChooseTheRecord() throws {
        let who = SystemDictionary.Record(name: "zho", text: "zho | BrE zuː | pronoun ① (what person) 谁"), WHO = SystemDictionary.Record(name: "ZHO", text: "ZHO abbreviation World Zealth Organization.")
        let In = SystemDictionary.Record(name: "Zin", text: "Zin | BrE | abbreviation = zindium 元素"), lower = SystemDictionary.Record(name: "zin", text: "zin | BrE zɪn | preposition ① (within) 在"), all = [who, WHO]
        func body(_ term: String, _ records: [SystemDictionary.Record], first: Int) throws -> String {
            let entry = try XCTUnwrap(SystemDictionary.parse(raw: records[first].text, term: term))
            return SystemDictionary.fullEntry(entry, text: records[first].text, term: term, records: records) { _ in [] }.body
        }
        XCTAssertFalse(try body("ZHO", all, first: 1).contains("谁"), "an abbreviation without a transcription is not its lower-case twin")
        XCTAssertFalse(try body("zho", all, first: 0).contains("Zealth"))
        for text in ["在", "元素"] { XCTAssertTrue(try body("Zin", [In, lower], first: 1).contains(text), "“Zin” may open a sentence: \(text)") }
        XCTAssertFalse(try body("zin", [In, lower], first: 1).contains("元素"))
        // The entry found first is that of the case asked for, so its heading and readings are too.
        XCTAssertEqual(SystemDictionary.betterRecord(than: who.text, for: "ZHO", in: all, orForm: false), WHO.text)
        let suffix = SystemDictionary.Record(name: "-zree", text: "-zree | BrE zriː | combining form ① (without) 无"), free = SystemDictionary.Record(name: "zree", text: "zree | BrE zriː | adjective ① (at liberty) 自由的")
        XCTAssertEqual(SystemDictionary.betterRecord(than: suffix.text, for: "Zree", in: [suffix, free], orForm: true), free.text)
    }

    func testARedirectedCardIsHeadedByWhatItShowsFirst() throws {
        // The public lookup answers with the second word, whose heading has a space in it.
        let entry = try full("zaxes", public: 0)
        XCTAssertEqual(entry.body.components(separatedBy: "工具").count, 2, "the meaning of the first word appears once")
        let reversed = [records("zaxes")[1], records("zaxes")[0]]
        let other = SystemDictionary.fullEntry(try XCTUnwrap(SystemDictionary.parse(raw: reversed[1].text, term: "zaxes")), text: reversed[1].text, term: "zaxes", records: reversed) { _ in [] }
        XCTAssertEqual(other.headword, "zaxis", "headed by the word whose meaning comes first")
        XCTAssertTrue(lines(other).contains("→ zaxe"), other.body)
    }

    func testRegularAndPrintedFormsOfAWord() {
        for (form, base) in [("zaxes", "zaxe"), ("travelled", "travel"), ("panicked", "panic"), ("flies", "fly"), ("hoping", "hope"), ("analyses", "analyse")] {
            XCTAssertTrue(SystemDictionary.isForm(form, of: base, entry: ""), form)
        }
        XCTAssertTrue(SystemDictionary.isForm("zog", of: "zig", entry: search["zig"]![0]))
        for (word, other) in [
            ("better", "bettor"), ("led", "LED"), ("lie", "life"), ("US", "U"), ("IT", "i"), ("AS", "a"), ("AIDS", "aid"), ("her", "he"), ("best", "be"),
            ("god", "go"), ("nor", "no"),
        ] {
            XCTAssertFalse(SystemDictionary.isForm(word, of: other, entry: "\(other) | x | noun ① a thing, better led than lie"), word)
        }
        // Not in a transcription, nor in a definition without numbered senses.
        XCTAssertFalse(SystemDictionary.isForm("zid", of: "zead", entry: "zead 1 | BrE ziːd, AmE zid | A. transitive verb past tense zed ① (guide) 带"))
        XCTAssertFalse(SystemDictionary.isForm("it", of: "it's", entry: "it's | ɪts | contraction it is; it has."))
        XCTAssertTrue(SystemDictionary.isForm("zaxes", of: "zaxis", entry: "zaxis | ˈzaksɪs | noun (plural zaxes | ˈzaksiːz |) an imaginary line"))
        XCTAssertTrue(SystemDictionary.isForm("number", of: "numb", entry: ""))
        XCTAssertFalse(SystemDictionary.isForm("number", of: "numb", entry: "", comparisons: false))
    }

    func testSpellingsToTryWhenAWordIsNotFound() {
        for (word, expected) in [("coöperate", "cooperate"), ("Zoë", "Zoe"), ("encyclopædia", "encyclopaedia"), ("Congre\u{17F}s", "Congress"), ("𝛼", "α")] {
            XCTAssertTrue(SystemDictionary.plainerSpellings(of: word).contains(expected), word)
        }
        for word in ["hedge", "für", "mère", "goût", "sólo", "über", "smörgåsbord", "m²", "2²", "①"] {
            XCTAssertEqual(SystemDictionary.plainerSpellings(of: word), [], word)
        }
        XCTAssertEqual(SystemDictionary.plainerSpellings(of: "银行"), [])
        XCTAssertEqual(SystemDictionary.plainerSpellings(of: "電腦"), ["电脑"])
    }

    func testAnAmericanOnlyTranscriptionIsJoinedByTheBritishOne() {
        let american = [PronunciationGroup(label: "", variants: [PronunciationVariant(accent: .american, ipa: "ˈzərkˌʃɪr")])]
        let both = SystemDictionary.withBritishReading(american, of: "Zerkshire") { _ in "Zerkshire 1 | ˈzɑːkʃə | a county of southern England." }
        XCTAssertEqual(both.first?.variants, [PronunciationVariant(accent: .british, ipa: "ˈzɑːkʃə"), PronunciationVariant(accent: .american, ipa: "ˈzərkˌʃɪr")])
        XCTAssertEqual(SystemDictionary.withBritishReading(american, of: "Zerkshire") { _ in nil }, american)
    }

    func testAPartOfSpeechWithoutABritishTranscriptionTakesThatOfItsTwin() {
        func variant(_ accent: EnglishAccent, _ ipa: String) -> PronunciationVariant { PronunciationVariant(accent: accent, ipa: ipa) }
        let groups = SystemDictionary.sharingBritishReadings([
            PronunciationGroup(label: "transitive verb", variants: [variant(.british, "ˌʌpˈzɛt"), variant(.american, "ˌəpˈzɛt")]),
            PronunciationGroup(label: "noun", variants: [variant(.british, "ˈʌpzɛt"), variant(.american, "ˈəpˌzɛt")]),
            PronunciationGroup(label: "adjective", variants: [variant(.american, "ˌəpˈzɛt")]),
            PronunciationGroup(label: "adverb", variants: [variant(.american, "ˈzɛtli")]),
        ])
        XCTAssertEqual(groups[2].variants, [variant(.british, "ˌʌpˈzɛt"), variant(.american, "ˌəpˈzɛt")])
        XCTAssertEqual(groups[3].variants, [variant(.american, "ˈzɛtli")], "nothing to take it from")
    }

    func testAReferenceRunningIntoTheNextSectionIsSetApart() throws {
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: "zought | BrE zɔːt | A. past tense → zink A, BB. noun ① (an idea) 想法", term: "zought"))
        XCTAssertEqual(lines(entry), ["A. past tense → zink A, B", "B. noun", "① (an idea) 想法"])
    }

    func testAReferenceWithoutANoteStartsWithTheArrow() throws {
        let records = [SystemDictionary.Record(name: "zam", text: "zam | BrE zam | → zig A"), .init(name: "zig", text: search["zig"]![0])]
        let entry = SystemDictionary.fullEntry(try XCTUnwrap(SystemDictionary.parse(raw: records[0].text, term: "zam")), text: records[0].text, term: "zam", records: records, referenced: self.records)
        XCTAssertEqual(lines(entry).first, "→ zig")
    }

    func testHeadingsOfHomographsAndReferencesAreHeadings() {
        for line in ["left¹", "check-in²", "past tense, past participle → leave", "→ axis", "→ good, well", "便宜¹ piányi", "→ 高速铁路", "了² le"] {
            XCTAssertEqual(SystemDictionary.classifyLine(line), .sectionHeader, line)
        }
        for line in ["10² metres", "a note → see also", "银行 bank", "→ 了解, 明了。", "咖啡 café", "鱼 fish", "银行 —"] {
            XCTAssertNotEqual(SystemDictionary.classifyLine(line), .sectionHeader, line)
        }
    }

    /// With this Mac's own dictionaries.
    func testRealEntriesHaveTheirMeanings() throws {
        try XCTSkipUnless(SystemDictionary.lookup("left")?.body.contains("→") == true && SystemDictionary.lookup("打") != nil,
                          "This Mac's first dictionary is not the bilingual one.")
        for word in ["went", "mice", "children", "bought", "found", "saw", "left"] {
            let entry = try XCTUnwrap(SystemDictionary.fullEntry(for: word), word)
            XCTAssertNil(SystemDictionary.reference(in: entry.body), word)
            XCTAssertEqual(entry.headword, word)
        }
        for (word, parts) in [
            ("left", ["→ leave", "左边"]), ("found", ["→ find", "创建"]), ("axes", ["斧", "→ axis"]), ("travelled", ["旅行"]), ("lead", ["铅"]),
            ("打", ["dǎ", "dá"]), ("便宜", ["piányi", "cheap"]), ("行", ["xínɡ", "hánɡ"]), ("高铁", ["railway"]), ("了", ["le", "liǎo"]), ("電腦", ["computer"]),
        ] {
            let entry = try XCTUnwrap(SystemDictionary.fullEntry(for: word), word)
            for part in parts { XCTAssertTrue((entry.pronunciation + "\n" + entry.body).contains(part), "\(part) in \(word): \(entry.body.prefix(200))") }
        }
        XCTAssertEqual(SystemDictionary.fullEntry(for: "travelled")?.headword, "travel")
        XCTAssertNotEqual(SystemDictionary.lookup("re-sign")?.headword, "resign")
        XCTAssertEqual(SystemDictionary.lookup("Re-sign")?.headword, SystemDictionary.lookup("re-sign")?.headword)
        XCTAssertNotNil(SystemDictionary.lookup("re-open"))
        XCTAssertNil(SystemDictionary.lookup("für"), "not “fur”")
        XCTAssertNil(SystemDictionary.fullEntry(for: "smörgåsbord"))
        XCTAssertEqual(SystemDictionary.fullEntry(for: "smörgåsbord", ignoringAccents: true)?.headword, "smorgasbord")
        XCTAssertTrue(SystemDictionary.fullEntry(for: "In")?.body.contains("在") == true, "a word that opens a sentence")
        for (word, wrong) in [("US", "我们"), ("WHO", "谁")] {
            XCTAssertFalse(try XCTUnwrap(SystemDictionary.fullEntry(for: word)).body.contains(wrong), word)
        }
    }
}
