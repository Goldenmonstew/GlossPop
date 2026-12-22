import XCTest
@testable import GlossPop

// Fixtures are REAL DCSCopyTextDefinition outputs captured on-device (牛津英汉汉英词典 + Oxford),
// so these tests pin the parsing without depending on which dictionaries the test machine enables.
final class SystemDictionaryTests: XCTestCase {

    // MARK: - 汉英 (no " | " separators) layout

    func testChineseEntryUsesTermAsHeadwordAndExtractsPinyin() {
        let raw = "学习 xuéxí verb ① （获取知识技能） study▸ 学习文化 learn to read and write ▸ 在实践中学习 learn through practice ② （效仿） emulate▸ 学习他的英雄事迹 learn from his heroic deeds"
        let entry = SystemDictionary.parse(raw: raw, term: "学习")
        XCTAssertEqual(entry?.headword, "学习")
        XCTAssertEqual(entry?.pronunciation, "xuéxí")
        // The body must NOT duplicate the headword/pinyin, and senses/examples get their own lines.
        XCTAssertEqual(entry?.body.hasPrefix("verb"), true)
        XCTAssertEqual(entry?.body.contains("\n① "), true)
        XCTAssertEqual(entry?.body.contains("\n② "), true)
        XCTAssertEqual(entry?.body.contains("▸"), false)   // ▸ examples → "· " lines
        XCTAssertEqual(entry?.hasCJK, true)
    }

    func testHuiyiRegressionFromUserScreenshot() {
        // Real DCS output for 会议 — the user's screenshot showed this ENTIRE string rendered as the
        // bold headline plus the body duplicated below it. Pin the fixed parse.
        let raw = "会议 huìyì noun ① （指集会） meeting▸ 出席会议 attend a meeting ▸ 结束会议 close a meeting ▸ 举行会议 hold a meeting ▸ 宣布会议开始/结束 declare a meeting open/closed ▸ 召开会议 call a meeting ▸ 会议记录 minutes ▸ 会议日程 agenda of a meeting ▸ 紧急会议 urgent meeting ▸ 全体会议 plenary session ▸ 预备会议 preparatory meeting ② （指机构） council▸ 部长会议 council of ministers → 中国人民政治协商会议"
        let entry = SystemDictionary.parse(raw: raw, term: "会议")
        XCTAssertEqual(entry?.headword, "会议")          // NOT the whole entry
        XCTAssertEqual(entry?.pronunciation, "huìyì")
        XCTAssertEqual(entry?.body.hasPrefix("noun"), true)   // headword/pinyin not duplicated into the body
        XCTAssertEqual(entry?.body.contains("\n① "), true)
        XCTAssertEqual(entry?.body.contains("\n② "), true)
        XCTAssertEqual(entry?.body.contains("· 出席会议 attend a meeting"), true)
    }

    func testMultiSyllablePinyinIsFullyExtracted() {
        let raw = "人工智能 rénɡōnɡ zhìnénɡ noun ［Computing］ artificial intelligence (AI)▸ 人工智能语言 artificial intelligence language"
        let entry = SystemDictionary.parse(raw: raw, term: "人工智能")
        XCTAssertEqual(entry?.headword, "人工智能")
        XCTAssertEqual(entry?.pronunciation, "rénɡōnɡ zhìnénɡ")
        XCTAssertEqual(entry?.body.hasPrefix("noun"), true)
    }

    func testIdiomHyphenatedPinyin() {
        let raw = "一举两得 yījǔ-liǎnɡdé idiom kill two birds with one stone"
        let entry = SystemDictionary.parse(raw: raw, term: "一举两得")
        XCTAssertEqual(entry?.headword, "一举两得")
        XCTAssertEqual(entry?.pronunciation, "yījǔ-liǎnɡdé")
        XCTAssertEqual(entry?.body, "idiom kill two birds with one stone")
    }

    func testSenseLetterMarkerStopsPinyinExtraction() {
        let raw = "高兴 ɡāoxìnɡ A. adjective happy▸ 高兴得跳起来 jump for joy B. verb be willing to"
        let entry = SystemDictionary.parse(raw: raw, term: "高兴")
        XCTAssertEqual(entry?.pronunciation, "ɡāoxìnɡ")   // "A." is not a pinyin token
        XCTAssertEqual(entry?.body.hasPrefix("A. adjective"), true)
    }

    func testPlainASCIIWordsAreNeverEatenAsPinyin() {
        // A pipe-less entry whose body starts with ASCII words must keep them in the body.
        let raw = "电脑 diànnǎo noun computer▸ 个人电脑 personal computer"
        let entry = SystemDictionary.parse(raw: raw, term: "电脑")
        XCTAssertEqual(entry?.pronunciation, "diànnǎo")
        XCTAssertEqual(entry?.body.hasPrefix("noun computer"), true)
    }

    func testTraditionalLookupReturningSimplifiedEntryKeepsTermAsHeadword() {
        // raw does NOT start with the (traditional) term → no prefix strip, but headword stays the term.
        let raw = "学习 xuéxí verb ① （获取知识技能） study"
        let entry = SystemDictionary.parse(raw: raw, term: "學習")
        XCTAssertEqual(entry?.headword, "學習")
        XCTAssertEqual(entry?.pronunciation, "")            // first token 学习 is CJK → no pinyin strip
        XCTAssertEqual(entry?.body.contains("学习 xuéxí"), true)
    }

    // MARK: - Oxford (" | ") layout — unchanged behavior

    func testOxfordEntryParsesHeadwordPronBody() {
        let raw = "serendipity | BrE ˌsɛr(ə)nˈdɪpɪti, AmE ˌsɛrənˈdɪpədi | noun the occurrence of events by chance in a happy way"
        let entry = SystemDictionary.parse(raw: raw, term: "serendipity")
        XCTAssertEqual(entry?.headword, "serendipity")
        XCTAssertEqual(entry?.pronunciation, "BrE ˌsɛr(ə)nˈdɪpɪti, AmE ˌsɛrənˈdɪpədi")
        XCTAssertEqual(entry?.body.hasPrefix("noun"), true)
        XCTAssertEqual(entry?.hasCJK, false)
    }

    func testPhraseGuardRejectsFirstWordOnlyHit() {
        // Multi-word selection where DCS returned just the first word's entry → must be a miss.
        let raw = "ice | BrE ʌɪs, AmE aɪs | noun frozen water"
        XCTAssertNil(SystemDictionary.parse(raw: raw, term: "ice sculpture festival"))
    }

    func testPhraseGuardAcceptsExactPhraseHeadword() {
        let raw = "ice cream | BrE ˌʌɪs ˈkriːm | noun a frozen dessert"
        let entry = SystemDictionary.parse(raw: raw, term: "Ice Cream")   // case-insensitive
        XCTAssertEqual(entry?.headword, "ice cream")
    }

    func testPhraseGuardIsLenientAboutPunctuationApostrophesAndWhitespace() {
        let raw = "ice cream | BrE ˌʌɪs ˈkriːm | noun a frozen dessert"
        XCTAssertNotNil(SystemDictionary.parse(raw: raw, term: "ice cream."))    // trailing punctuation
        XCTAssertNotNil(SystemDictionary.parse(raw: raw, term: "ice  cream"))    // whitespace run
        let curly = "rock 'n' roll | BrE | noun music genre"
        XCTAssertNotNil(SystemDictionary.parse(raw: curly, term: "rock \u{2019}n\u{2019} roll")) // curly apostrophes
        let accent = "crème brûlée | BrE | noun custard dessert"
        XCTAssertNotNil(SystemDictionary.parse(raw: accent, term: "creme brulee")) // diacritic-insensitive
    }

    func testSpacedHeadwordsKeepTheirPrintedPrefixAndMoveTheLabelIntoTheBody() {
        for (head, term, label) in [
            ("noun phrase noun", "noun phrase", "noun"),
            ("proper noun noun", "proper noun", "noun"),
            ("Apollo 11 noun", "Apollo 11", "noun"),
            ("Apollo 11 2 A. noun", "Apollo 11", "A. noun"),
        ] {
            let entry = SystemDictionary.parse(raw: "\(head) | BrE | a sample sense", term: term)
            XCTAssertEqual(entry?.headword, term, head)
            XCTAssertEqual(entry?.body, "\(label) a sample sense", head)
        }
    }

    func testPhraseGuardRejectsLongerHeadwordWithTheSamePrefix() {
        let raw = "ice cream van noun | væn | a vehicle with a freezer"
        XCTAssertNil(SystemDictionary.parse(raw: raw, term: "ice cream"))
    }

    func testAPipeInsideADefinitionWithoutATranscriptionStaysInTheBody() throws {
        let raw = "@ symbol 1 used in email addresses between the name and the domain: someone@example.com. "
            + "2 at, used for a price per item: 3 pens @ £1 each | a room @ £80 a night."
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "@"))
        XCTAssertEqual(entry.headword, "@")
        XCTAssertEqual(entry.pronunciation, "")
        XCTAssertTrue(entry.body.hasPrefix("symbol"), entry.body)
        XCTAssertTrue(entry.body.contains("a room @ £80 a night"), entry.body)

        let piped = try XCTUnwrap(SystemDictionary.parse(raw: "hedge | hɛdʒ | noun a fence or boundary formed by bushes", term: "hedge"))
        XCTAssertEqual(piped.headword, "hedge")
        XCTAssertEqual(piped.pronunciation, "hɛdʒ")
    }

    func testPipelessPhraseGuardRejectsFirstWordHit() {
        // A pipe-less entry that opens with only the FIRST word of a spaced phrase is a sub-term hit.
        XCTAssertNil(SystemDictionary.parse(raw: "ice noun frozen water", term: "ice sculpture festival"))
    }

    func testPipelessExactPhraseAccepted() {
        let e = SystemDictionary.parse(raw: "ice cream noun a frozen dessert", term: "ice cream")
        XCTAssertEqual(e?.headword, "ice cream")
        XCTAssertEqual(e?.body.hasPrefix("noun"), true)
    }

    // MARK: - Pinyin after translations

    func testExpectedBehaviourRemovesPinyinFromEnglishChineseDefinitionsAndExamples() throws {
        let samples = [
            (
                "crochet", "BrE ˈkrəʊʃeɪ, AmE kroʊˈʃeɪ",
                "A. noun uncountable (art) 钩针编织 gōuzhēn biānzhī; (work) 钩针编织品 gōuzhēn biānzhīpǐn B. intransitive or transitive verb 用钩针编织 yòng gōuzhēn biānzhī",
                "A. noun uncountable (art) 钩针编织; (work) 钩针编织品 B. intransitive or transitive verb 用钩针编织"
            ),
            (
                "beautiful", "BrE ˈbjuːtɪf(ʊ)l, AmE ˈbjudəfəl",
                "adjective ① (attractive) 美丽的 měilì de▸ she is the most beautiful woman I know 她是我认识的女人中最漂亮的 ② (wonderful) 令人愉悦的 lìng rén yúyuè de ‹weather, holiday, feeling›③ (skilful) 出色的 chūsè de",
                "adjective ① (attractive) 美丽的▸ she is the most beautiful woman I know 她是我认识的女人中最漂亮的 ② (wonderful) 令人愉悦的 ‹weather, holiday, feeling›③ (skilful) 出色的"
            ),
            (
                "schedule", "BrE ˈʃɛdjuːl, AmE ˈskɛdʒəl",
                "A. noun ① (timetable for bus, train, etc.) 时刻表 shíkèbiǎo▸ railway or train schedules 火车时刻表 ③ (day-to-day-plans, timetable) 日程安排 rìchéng ānpái▸ a full schedule 满满的日程安排 ④ Law (of items) 清单 qīngdān; (of",
                "A. noun ① (timetable for bus, train, etc.) 时刻表▸ railway or train schedules 火车时刻表 ③ (day-to-day-plans, timetable) 日程安排▸ a full schedule 满满的日程安排 ④ Law (of items) 清单; (of"
            ),
            (
                "run", "BrE rʌn, AmE rən",
                "A. intransitive verb ① (move quickly) 跑 pǎo▸ to come running literal 跑过来 figurative 赶紧做某人喜欢的事 gǎnjǐn zuò mǒu rén xǐhuan de shì▸ the customers will come running 顾客会踊跃购买的",
                "A. intransitive verb ① (move quickly) 跑▸ to come running literal 跑过来 figurative 赶紧做某人喜欢的事▸ the customers will come running 顾客会踊跃购买的"
            ),
        ]
        for (term, pronunciation, rawBody, cleanBody) in samples {
            let entry = try XCTUnwrap(SystemDictionary.parse(raw: "\(term) | \(pronunciation) | \(rawBody)", term: term))
            XCTAssertEqual(entry.headword, term)
            XCTAssertEqual(entry.pronunciation, pronunciation)
            XCTAssertEqual(entry.body, SystemDictionary.formatBody(cleanBody), term)
            XCTAssertTrue(entry.hasCJK)
        }
    }

    func testExpectedBehaviourChineseTermKeepsPinyinInPronunciationAndBody() throws {
        let body = "noun ① meeting▸ 全体会议 quántǐ huìyì plenary session"
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: "会议 huìyì \(body)", term: "会议"))
        XCTAssertEqual(entry.headword, "会议")
        XCTAssertEqual(entry.pronunciation, "huìyì")
        XCTAssertEqual(entry.body, SystemDictionary.formatBody(body))
        let pipedEntry = SystemDictionary.parse(raw: "会议 | huìyì | \(body)", term: "会议")
        XCTAssertEqual(pipedEntry?.body, SystemDictionary.formatBody(body))
    }

    func testEdgeCaseSupplementaryHanTermKeepsBodyPinyin() {
        let body = "noun 吉祥 jíxiáng"
        let entry = SystemDictionary.parse(raw: "𠮷 | jí | \(body)", term: "𠮷")
        XCTAssertEqual(entry?.body, body)
    }

    func testExpectedBehaviourMonolingualBodyIsUnchanged() {
        let body = "noun an informal place to meet, such as a café."
        let entry = SystemDictionary.parse(raw: "meeting place | BrE ˈmiːtɪŋ pleɪs | \(body)", term: "meeting place")
        XCTAssertEqual(entry?.body, body)
        XCTAssertEqual(entry?.hasCJK, false)
    }

    func testExpectedBehaviourRemovesPinyinAcrossEllipsesSlashesAndParentheses() {
        assertPinyinBody(
            term: "time",
            raw: "为…安排时间 wèi… ānpái shíjiān ‹event›; 选择 xuǎnzé ‹moment›▸",
            expected: "为…安排时间 ‹event›; 选择 ‹moment›▸"
        )
        assertPinyinBody(
            term: "way",
            raw: "不妨碍某人/某事物 bù fáng'ài mǒu rén/mǒu shìwù (over and done with) 处理完某人/某事物 chǔlǐ wán mǒu rén/mǒu shìwù▸",
            expected: "不妨碍某人/某事物 (over and done with) 处理完某人/某事物▸"
        )
        assertPinyinBody(
            term: "hand",
            raw: "不许干涉（某人/某物）！ bùxǔ gānshè(mǒu rén/mǒu wù)！▸ to keep",
            expected: "不许干涉（某人/某物）！▸ to keep"
        )
        assertPinyinBody(
            term: "place",
            raw: "处于（某位置） chǔyú(mǒu wèizhi)▸ he placed",
            expected: "处于（某位置）▸ he placed"
        )
        assertPinyinBody(
            term: "work",
            raw: "干得（太）辛苦 gàn de (tài)xīnkǔ▸",
            expected: "干得（太）辛苦▸"
        )
        assertPinyinBody(
            term: "hand",
            raw: "把旧的…传下去 bǎ jiù de… chuán xiaqu ‹clothes›▸",
            expected: "把旧的…传下去 ‹clothes›▸"
        )
        assertPinyinBody(
            term: "thing",
            raw: "需要考虑的是… xūyào kǎolǜ de shì…▸ the thing is",
            expected: "需要考虑的是…▸ the thing is"
        )
    }

    func testExpectedBehaviourRemovesSpacedChinesePunctuationWithPinyin() {
        assertPinyinBody(
            term: "go",
            raw: "各就位，预备，跑！ gè jiùwèi ， yùbèi ， pǎo ！▸ from the word go 从一开始 cóng yīkāishǐ ㉘",
            expected: "各就位，预备，跑！▸ from the word go 从一开始 ㉘"
        )
        assertPinyinBody(
            term: "snow",
            raw: "“雪花” “ xuěhuā ” ③ informal (cocaine) 白面儿 báimiànr B. snows",
            expected: "“雪花” ③ informal (cocaine) 白面儿 B. snows"
        )
        assertPinyinBody(
            term: "text",
            raw: "《圣经》经文 《 Shèngjīng 》 jīngwén; figurative",
            expected: "《圣经》经文; figurative"
        )
    }

    func testExpectedBehaviourCountsEachDigitAsOneUnit() {
        assertPinyinBody(term: "first", raw: "6月1日 6 yuè 1 rì ③", expected: "6月1日 ③")
        assertPinyinBody(term: "seventy", raw: "70岁 7 0 suì B. adjective", expected: "70岁 B. adjective")
    }

    func testExpectedBehaviourCountsErhuaAndRecognisesPinyinAlpha() {
        assertPinyinBody(term: "slipping", raw: "离开一会儿 líkāi yīhuìr▸", expected: "离开一会儿▸")
        assertPinyinBody(
            term: "woman",
            raw: "她真有女人味儿啊！ tā zhēn yǒu nǚrén wèir ɑ ！ ",
            expected: "她真有女人味儿啊！ "
        )
    }

    func testExpectedBehaviourKeepsEnglishPhrasalVerbHeadings() {
        assertPinyinBody(
            term: "make",
            raw: "追赶 zhuīgǎn make away intransitive verb ① (make off) 逃走 táozǒu▸",
            expected: "追赶 make away intransitive verb ① (make off) 逃走▸"
        )
        assertPinyinBody(
            term: "take",
            raw: "动身去某处 dòngshēn qù mǒu chù take on A. [take sb on",
            expected: "动身去某处 take on A. [take sb on"
        )
        assertPinyinBody(
            term: "die",
            raw: "慢慢枯死 mànmàn kūsǐ die out intransitive verb",
            expected: "慢慢枯死 die out intransitive verb"
        )
    }

    func testExpectedBehaviourKeepsClosingParenthesesAroundPinyin() {
        for (term, raw, expected) in [
            ("run", "verb ① (逃跑 táopǎo) run away", "verb ① (逃跑) run away"),
            ("capital", "noun ▸ the capital (北京 Běijīng) is big", "noun ▸ the capital (北京) is big"),
            ("colloquial", "adjective （口语 kǒuyǔ） spoken", "adjective （口语） spoken"),
        ] {
            assertPinyinBody(term: term, raw: raw, expected: expected)
        }
    }

    func testExpectedBehaviourRemovesPinyinWithAClosingParenthesisBetweenSyllables() {
        assertPinyinBody(
            term: "organise",
            raw: "verb 为某人/某事物组织 wèi mǒu rén/mǒu shìwù)zǔzhī",
            expected: "verb 为某人/某事物组织"
        )
    }

    func testExpectedBehaviourKeepsUnmatchedFullWidthPunctuation() {
        assertPinyinBody(term: "flake", raw: "noun “雪花 xuěhuā” (snow)", expected: "noun “雪花” (snow)")
        assertPinyinBody(term: "flake", raw: "noun “雪花 xuěhuā ” (snow)", expected: "noun “雪花 ” (snow)")
        assertPinyinBody(
            term: "crochet",
            raw: "noun 钩针编织 gōuzhēn biānzhī；(work) 钩针编织品 gōuzhēn biānzhīpǐn",
            expected: "noun 钩针编织；(work) 钩针编织品"
        )
    }

    func testExpectedBehaviourRemovesMatchingFullWidthQuestionMark() {
        assertPinyinBody(term: "reconcile", raw: "他们和解了吗？ tāmen héjiěle ma ？", expected: "他们和解了吗？")
    }

    func testEdgeCasePinyinRunEndingInsideANumberStaysInTheBody() {
        for (term, body) in [
            ("half", "noun 约1.5倍 yuē 1.5 bèi"),
            ("about", "adverb 达5%左右 dá 5% zuǒyòu"),
            ("about", "adverb 约5 yuē 5%"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testEdgeCaseChineseSplitAcrossSpacesKeepsPinyin() {
        for (term, body) in [
            ("go", "exclamation 去吧, 他的书 qù ba , tā de shū"),
            ("heart", "noun 把… 放在心上 bǎ … fàng zài xīn shang"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testExpectedBehaviourRemovesPinyinWhenPreviousHanIsOnAnotherLine() {
        assertPinyinBody(term: "run", raw: "跑步\n 跑 pǎo", expected: "跑步\n 跑")
    }

    func testExpectedBehaviourRemovesPinyinAfterBracketedSenseNotes() {
        assertPinyinBody(
            term: "day",
            raw: "noun ④ (specific day) [特定的] 日子 rìzi ⑤ (period) 时期",
            expected: "noun ④ (specific day) [特定的] 日子 ⑤ (period) 时期"
        )
        assertPinyinBody(
            term: "snow",
            raw: "noun ② Television [电视或雷达屏幕上的] “雪花” “ xuěhuā ” ③ informal",
            expected: "noun ② Television [电视或雷达屏幕上的] “雪花” ③ informal"
        )
        assertPinyinBody(
            term: "rob",
            raw: "verb ⑤ (rob) [尤指持枪] 抢劫 qiǎngjié ‹person, bank›",
            expected: "verb ⑤ (rob) [尤指持枪] 抢劫 ‹person, bank›"
        )
        assertPinyinBody(
            term: "the",
            raw: "article [用于姓氏前] 哈布斯堡/邦廷一家 Hābùsībǎo/Bāngtíng yī jiā",
            expected: "article [用于姓氏前] 哈布斯堡/邦廷一家"
        )
        assertPinyinBody(
            term: "it",
            raw: "pronoun [指时间、距离或天气] 现在是6点/今天是星期五 xiànzài shì 6 diǎn/jīntiān shì xīngqīwǔ",
            expected: "pronoun [指时间、距离或天气] 现在是6点/今天是星期五"
        )
        assertPinyinBody(
            term: "man",
            raw: "noun [某地、某机构 从事某活动等的] 男子 nánzǐ",
            expected: "noun [某地、某机构 从事某活动等的] 男子"
        )
    }

    func testExpectedBehaviourKeepsPinyinForSplitGlossAfterBracketedSenseNote() {
        let body = "exclamation [口语] 去吧, 他的书 qù ba , tā de shū"
        assertPinyinBody(term: "go", raw: body, expected: body)
    }

    func testEdgeCaseMismatchedPinyinDigitsStayInTheBody() {
        for (term, body) in [
            ("make", "verb 跑1000米 pǎo yīqiān mǐ make away"),
            ("age", "noun 百岁 1 suì"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testEdgeCaseBareEnglishArticleDoesNotCompletePinyin() {
        for (term, body) in [
            ("child", "noun 10岁 shí suì a child"),
            ("ball", "verb 使结团 jié tuán a ball"),
            ("ball", "verb 使结团 jié tuán A ball"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testEdgeCaseMisdelimitedChineseSegmentKeepsPinyin() {
        let body = "好啦, 别怕 hǎo la , bié pà PHRASAL VERBS"
        assertPinyinBody(term: "come", raw: body, expected: body)
    }

    func testEdgeCaseIncompletePinyinStaysInTheBody() {
        for (term, body) in [
            ("Mat", "使结团 jié tuán▸ matted hair/wool 结团的毛发/缩绒毛"),
            ("spring", "向后跳 xiàn ghòu tiào ② (return with elastic force)"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testEdgeCaseLatinLettersAndUnmarkedTextStayInTheBody() {
        for (term, body) in [
            ("a", "A音 A yīn, A调 A diào"),
            ("karaoke", "卡拉OK kǎlā'ōukèi▸"),
            ("example", "中文 an example"),
        ] {
            assertPinyinBody(term: term, raw: body, expected: body)
        }
    }

    func testExpectedBehaviourPipelessEntryForLatinTermKeepsBodyPinyin() throws {
        let raw = "安哥拉 Ānɡēlā noun Angola▸ …"
        let entry = try XCTUnwrap(SystemDictionary.parse(raw: raw, term: "Angela"))
        XCTAssertEqual(entry.headword, "Angela")
        XCTAssertEqual(entry.pronunciation, "")
        XCTAssertEqual(entry.body, SystemDictionary.formatBody(raw))
    }

    private func assertPinyinBody(term: String, raw: String, expected: String,
                                  file: StaticString = #filePath, line: UInt = #line) {
        let entry = SystemDictionary.parse(raw: "\(term) | \(raw)", term: term)
        XCTAssertEqual(entry?.body, SystemDictionary.formatBody(expected), term, file: file, line: line)
    }

    // MARK: - Body line classification (drives the Look Up-style card typography)

    func testClassifyLines() {
        XCTAssertEqual(SystemDictionary.classifyLine("   · 出席会议 attend a meeting"), .example)
        XCTAssertEqual(SystemDictionary.classifyLine("① (指集会) meeting"), .sense)
        XCTAssertEqual(SystemDictionary.classifyLine("2. the sport of racing."), .sense)
        XCTAssertEqual(SystemDictionary.classifyLine("noun"), .posHeader)
        XCTAssertEqual(SystemDictionary.classifyLine("verb ① (获取知识技能) study"), .posHeader)
        XCTAssertEqual(SystemDictionary.classifyLine("ORIGIN late Middle English"), .sectionHeader)
        XCTAssertEqual(SystemDictionary.classifyLine("PHRASAL VERBS run into"), .sectionHeader)
        XCTAssertEqual(SystemDictionary.classifyLine("idiom kill two birds with one stone"), .plain)
        XCTAssertEqual(SystemDictionary.classifyLine("某个普通行"), .plain)
    }

    // MARK: - formatBody bilingual + Oxford rules

    func testFormatBodyCircledNumbersAndExampleMarkers() {
        let body = SystemDictionary.formatBody("verb ① （获取知识技能） study▸ 学习文化 learn ② （效仿） emulate‣ 学习他 learn from him")
        XCTAssertEqual(body.contains("\n① "), true)
        XCTAssertEqual(body.contains("\n② "), true)
        XCTAssertEqual(body.contains("· 学习文化"), true)
        XCTAssertEqual(body.contains("· 学习他"), true)
    }

    func testFormatBodyOxfordNumberedSensesAndBullets() {
        let body = SystemDictionary.formatBody("noun mass noun: 1 the action of running. 2 the sport of racing. • a related sub-sense.")
        XCTAssertEqual(body.contains("\n2. "), true)
        XCTAssertEqual(body.contains("\n   · a related sub-sense"), true)
    }

    // MARK: - Redirect detection

    func testIsRedirectTruthTable() {
        let redirects: [(selected: String, headword: String)] = [
            ("ordering", "order"),
            ("orders", "order"),
            ("studying", "study"),
            ("studies", "study"),
            ("happier", "happy"),
            ("happiest", "happy"),
            ("colors", "colour"),
            ("analyzing", "analyse"),
            ("criteria", "criterion"),
            ("reordering", "reorder"),
            ("programmes", "programme"),
            ("axes", "axe, US ax"),
            ("meanings", "meaning"),
            ("settings", "setting"),
            ("feelings", "feeling"),
            ("runs", "run"),
            ("theses", "thesis"),
            ("ordering,", "order"),
        ]
        for (selected, headword) in redirects {
            XCTAssertTrue(
                SystemDictionary.isRedirect(headword: headword, from: selected),
                "\(selected) → \(headword)"
            )
        }

        let notRedirects: [(selected: String, headword: String)] = [
            ("e-mail", "email, e-mail"),
            ("email", "email, e-mail"),
            ("crepe", "crêpe, crepe"),
            ("crêpe", "crêpe, crepe"),
            ("naive", "naive, naïve"),
            ("naïve", "naive, naïve"),
            ("Nehru", "Nehru, Jawaharlal"),
            ("Numerical", "numerical"),
            ("better", SystemDictionary.splitHead("better 1", term: "better").headword),
            ("cafe", "cafe"),
            ("Order", "order"),
            ("ordered", "ordered"),
            ("running", "running"),
            ("building", "building"),
            ("setting", "setting"),
            ("meaning", "meaning"),
            ("went", "went"),
            ("children", "children"),
            ("taking", "taking"),
            ("took", "took"),
            ("", "order"),
            ("   ", "order"),
            ("order", ""),
            ("order", "   "),
            ("", ""),
        ]
        for (selected, headword) in notRedirects {
            XCTAssertFalse(
                SystemDictionary.isRedirect(headword: headword, from: selected),
                "\(selected) → \(headword)"
            )
        }
    }
}
