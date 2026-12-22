import XCTest
@testable import GlossPop

final class SelectionTextTests: XCTestCase {
    private let terms: Set<String> = [
        "example", "information", "well-being", "etc.", "a.m.", "'tis", "dogs'", "self", "esteem", "of", "the",
        "pre-war", "mother-in-law",
    ]
    /// The entry the dictionary opens for a text. "Ph.D." is filed without its stops; the letters of "U.S." and "A.D."
    /// are other words too.
    private let entries = [
        "Ph.D.": "PhD", "PhD": "PhD", "phd": "PhD", "UK": "UK", "uk": "UK", "BSc": "BSc", "US": "US", "us": "us",
        "AD": "AD", "ad": "ad", "e.g.": "e.g.", "eg": "e.g.", "a.m.": "a.m.", "am": "am", "P.M.": "p.m.", "PM": "PM",
    ]

    private func prepared(_ text: String) -> String {
        SelectionText.prepared(text, isTerm: terms.contains, headword: { entries[$0] })
    }

    /// `String` compares by canonical equivalence, which would hide a decomposed letter or a compatibility sign.
    private func assertPrepared(_ text: String, _ expected: String, line: UInt = #line) {
        XCTAssertEqual(prepared(text).unicodeScalars.map(\.value), expected.unicodeScalars.map(\.value), text, line: line)
    }

    func testQuotationMarksBracketsAndPunctuationAroundAWordOrPhraseAreRemoved() {
        let examples = [
            ("“hedge”", "hedge"), ("‘hedge’", "hedge"), ("\"hedge\"", "hedge"), ("(hedge)", "hedge"), ("[hedge]", "hedge"),
            ("「对冲」", "对冲"), ("hedge.", "hedge"), ("hedge,", "hedge"), ("hedge;", "hedge"), ("hedge?", "hedge"),
            ("“hedge.”", "hedge"), ("(hedge).", "hedge"), ("“hedge", "hedge"), ("hedge”", "hedge"), ("hedge)", "hedge"),
            ("¿Dónde", "Dónde"), ("  hedge \n", "hedge"), ("(give up)", "give up"),
            ("“call it a day”", "call it a day"), ("“(give up)”", "give up"), ("“don’t”", "don’t"), ("(etc.).", "etc."), ("(e.g.,", "e.g."), ("“a.m.”", "a.m."), ("(U.S.).", "U.S."),
        ]
        for (text, expected) in examples {
            XCTAssertEqual(prepared(text), expected, text)
        }
    }

    func testMarksThatBelongToTheTextStay() {
        let kept = [
            "etc.", "a.m.", "U.S.", "e.g.", "'tis", "dogs'", "C#", "C++", ".NET", "book(s)", "@", "&", "…", "?", "3.14",
            "“I'm fine.”", "He said, “I’m fine.”", "Hello, world.", "我爱你。", "x = y + 1", "“foo” and “bar”",
            "\"apple\" or \"orange\"", "(a + b) * (c + d)", "「苹果」和「橘子」", "《三体》和《流浪地球》", "[\"a\", \"b\"]",
        ]
        for text in kept {
            XCTAssertEqual(prepared(text), text, text)
        }
    }

    func testInvisibleCharactersAreRemovedButJoinersStay() {
        XCTAssertEqual(prepared("hel\u{200B}lo"), "hello")
        XCTAssertEqual(prepared("ex\u{00AD}ample"), "example")
        XCTAssertEqual(prepared("\u{202A}hedge\u{202C}"), "hedge")
        XCTAssertEqual(prepared("\u{FEFF}hedge\u{2060}"), "hedge")
        XCTAssertEqual(prepared("\u{200E}hedge\u{200F}"), "hedge")
        XCTAssertEqual(prepared("👩\u{200D}💻"), "👩\u{200D}💻")
        XCTAssertEqual(prepared("می\u{200C}خواهم"), "می\u{200C}خواهم")
    }

    func testAJoinerInsideALatinWordIsRemoved() {
        for text in ["wo\u{200D}rd", "wo\u{200C}rd", "wo\u{200C}\u{200D}rd"] { assertPrepared(text, "word") }
        assertPrepared("naï\u{200C}ve", "naïve")
        assertPrepared("nai\u{0308}\u{200C}ve", "naïve")
        assertPrepared("cafe\u{0301}\u{200D}s", "cafés")
        for text in ["👨\u{200D}👩\u{200D}👧", "می\u{200C}خواهم", "क्\u{200D}ष", "SMS\u{200C}ها", "OK\u{200D}👍"] {
            assertPrepared(text, text)
        }
    }

    func testCharactersInPlaceOfAnApostropheBetweenLettersAreApostrophes() {
        for mark in ["\u{02BC}", "`", "\u{00B4}", "‘", "\u{2032}", "\u{FF07}"] { assertPrepared("don\(mark)t", "don't") }
        assertPrepared("O`Brien", "O'Brien")
        assertPrepared("Qur\u{02BC}an", "Qur'an")
        assertPrepared("I don`t know if he can`t.", "I don't know if he can't.")
        assertPrepared("I don`t run `git pull` if it isn`t safe.", "I don't run `git pull` if it isn't safe.")
        assertPrepared("I don‘t think it’s true.", "I don't think it’s true.")
        // Beside code and quotations, which begin with the same mark.
        assertPrepared("I don`t run `./build.sh`.", "I don't run `./build.sh`.")
        assertPrepared("Don`t use `--flag` with it", "Don't use `--flag` with it")
        assertPrepared("5 o`clock or 6 o`clock", "5 o'clock or 6 o'clock")
        assertPrepared("O`Brien and O`Neill", "O'Brien and O'Neill")
        assertPrepared("O‘Reilly’s book", "O'Reilly’s book")
        assertPrepared("‘don‘t’", "don't")
        assertPrepared("He said ‘I don‘t’.", "He said ‘I don't’.")
    }

    func testCodeAndMarksThatAreNoApostropheStay() {
        for text in [
            "`git pull`", "`git`", "Run `git pull` before you start.", "Every `View`s body", "Use`git`now", "使用`git pull`命令",
            "sql`SELECT * FROM users`", "gql`query {\n  name\n}`", "a ` b", "don’t", "5´", "x´ + y´", "1990´s", "пʼять", "Hawai\u{02BB}i",
            "He said‘hello’to me.", "He said‘hello world’to me.", "the `Foo`s and `Bar`s", "run `npm install`s output",
        ] {
            assertPrepared(text, text)
        }
    }

    func testTheOtherHyphensAreHyphens() {
        assertPrepared("well\u{2011}known", "well-known")
        assertPrepared("well\u{2010}known", "well-known")
        assertPrepared("10\u{2011}20", "10-20")
        assertPrepared("exam\u{2010}\nple", "example")
        assertPrepared("x\u{2212}y", "x\u{2212}y")
    }

    func testAnEnDashIsAHyphenInACompoundTheDictionaryHas() {
        assertPrepared("pre–war", "pre-war")
        assertPrepared("Pre–war", "Pre-war")
        assertPrepared("mother–in–law", "mother-in-law")
        assertPrepared("mother-in–law", "mother-in-law")
        assertPrepared("The pre–war years, 1919–39.", "The pre-war years, 1919–39.")
        for text in ["10–20", "2019–20", "mid–1990s", "London–Paris", "pages v–vii", "Wait—what?", "He left – early.", "北京–上海"] {
            assertPrepared(text, text)
        }
    }

    func testTheEllipsisOrDashBeforeAWordIsRemoved() {
        for text in ["…word", "……word", "...word", "....word", "—word", "–word", "— word", "– word", "—word—", "…word…", "...word...",
                     "“…word”", "…“word”", "…word,", "—'word"] {
            assertPrepared(text, "word")
        }
        assertPrepared("——鲁迅", "鲁迅")
        assertPrepared("…well-known", "well-known")
        assertPrepared("…e.g.", "e.g.")
    }

    func testEllipsesAndDashesThatBelongToTheTextStay() {
        for text in ["--verbose", "-v", "-ness", "-5", "–5", "—5", "...5", ".NET", "..", "../notes", "...", "…", "—", "——", "– 5 °C",
                     "…and so on", "...and he left", "— He left.", "…你好吗"] {
            assertPrepared(text, text)
        }
    }

    /// "'em" is not "em", a unit in printing, nor "'til" the abbreviation "TIL".
    func testAWordWithoutItsFirstSyllableKeepsTheApostrophe() {
        for text in ["'cause", "'em", "'til", "'bout", "'round", "'cos", "'Cause", "'twas", "’cause", "’em"] {
            assertPrepared(text, text)
        }
        for text in ["'em,", "“'em”", "'em.", "('em)", "…'em", "'em”"] { assertPrepared(text, "'em") }
        assertPrepared("‘em", "’em")
        for (text, word) in [("'word", "word"), ("'causes", "causes"), ("'cause'", "cause"), ("‘cause’", "cause"), ("'Emma", "Emma")] {
            assertPrepared(text, word)
        }
        for text in ["cause", "'causes", "'em-dash", "'", "", "“em"] { XCTAssertFalse(SelectionText.isClippedWord(text), text) }
    }

    func testTheResultIsComposed() {
        assertPrepared("ni\u{30C} ha\u{30C}o", "n\u{1D0} h\u{1CE}o")
        assertPrepared("cafe\u{301}", "caf\u{E9}")
        assertPrepared("e\u{200B}\u{301}", "\u{E9}")
        assertPrepared("\u{FF45}\u{301}", "\u{E9}")
        // Characters that merely resemble others are not composed forms of them.
        for text in ["2 \u{B5}g", "x²", "½", "\u{FB01}nance", "e\u{FB00}ect", "①", "Ⅻ", "㎏", "™", "…"] { assertPrepared(text, text) }
    }

    func testMathematicalLettersAndTheLongSArePlainLetters() {
        assertPrepared("𝛼", "α")
        assertPrepared("𝒙", "x")
        assertPrepared("𝟏𝟎", "10")
        assertPrepared("𝑤𝑒𝑖𝑔\u{210E}𝑡", "weight")
        assertPrepared("𝑥² ∈ ℝ", "x² ∈ ℝ")
        assertPrepared("Congreſs", "Congress")
        for text in ["ℝ", "\u{210E}", "ʃ", "∫"] { assertPrepared(text, text) }
    }

    func testAnAbbreviationIsSpeltAsTheDictionaryFilesIt() {
        for text in ["Ph.D.", "Ph.D", "(Ph.D.)", "“Ph.D.”", "Ph.D.,", "(Ph.D.)."] { assertPrepared(text, "PhD") }
        for text in ["U.K.", "U.K", "(U.K.)"] { assertPrepared(text, "UK") }
        assertPrepared("B.Sc.", "BSc")
        // A double-click leaves the last stop out.
        assertPrepared("e.g", "e.g.")
        assertPrepared("a.m", "a.m.")
        // To the dictionary "A.M." is "AM", a kind of radio.
        for (text, expected) in [("A.M.", "a.m."), ("(A.M.)", "a.m."), ("P.M", "p.m."), ("E.g.", "e.g."), ("I.E.", "i.e.")] {
            assertPrepared(text, expected)
        }
        for text in ["e.g.", "a.m.", "P.S.", "U.S.", "U.S", "A.D.", "J.K.", "i.o", "etc.", "Mr.T", "node.js", "example.com", "v1.2",
                     "in the U.K.", "Ph.D. student"] {
            assertPrepared(text, text)
        }
    }

    func testAWordBrokenOverALineIsJoinedWhenTheDictionaryKnowsTheWholeWord() {
        XCTAssertEqual(prepared("exam-\nple"), "example")
        XCTAssertEqual(prepared("exam- \n ple"), "example")
        XCTAssertEqual(prepared("well-\nbeing"), "well-being")
        XCTAssertEqual(prepared("self-\nesteem"), "self-esteem")
        XCTAssertEqual(prepared("The exam-\nple shows it."), "The example shows it.")
        XCTAssertEqual(prepared("Exam-\nple"), "Example")
        XCTAssertEqual(prepared("Infor-\nmation is key."), "Information is key.")
        XCTAssertEqual(prepared("Wissen-\nschaft"), "Wissenschaft", "neither half is a word on its own")
        XCTAssertEqual(prepared("state-of-\nthe-art"), "state-of-the-art")
        XCTAssertEqual(prepared("Part one-\nPart two"), "Part one-\nPart two")
    }

    func testFullWidthLatinIsFoldedOnlyWhenEveryLetterIsFullWidth() {
        XCTAssertEqual(prepared("ｈｅｌｌｏ"), "hello")
        XCTAssertEqual(prepared("ＨＥＬＬＯ　ＷＯＲＬＤ"), "HELLO WORLD")
        XCTAssertEqual(prepared("你好，ｗｏｒｌｄ"), "你好，ｗｏｒｌｄ")
    }

    func testTheQueryToLookUpIsPrepared() {
        XCTAssertEqual(LookUpPolicy.query("  “hedge,” "), "hedge")
        XCTAssertNil(LookUpPolicy.query("\u{200B}\u{00AD} "))
    }

    /// The Mac's own dictionaries: a compound, a phrasal verb and an idiom are terms; a word with the comma after
    /// it, a word in quotation marks and a short sentence are not.
    func testTheSystemDictionaryKnowsWholeTermsOnly() throws {
        try XCTSkipUnless(SystemDictionary.lookup("hedge") != nil, "No English dictionary on this Mac.")
        for term in ["check-in", "well-being", "give up", "call it a day"] {
            XCTAssertTrue(SystemDictionary.isTerm(term), term)
        }
        for text in ["hedge,", "“hedge”", "Come here", "I see", ""] {
            XCTAssertFalse(SystemDictionary.isTerm(text), text)
        }
    }

    func testTheSystemDictionaryDecidesAsTheTestsAssume() throws {
        try XCTSkipUnless(
            SystemDictionary.lookup("PhD") != nil && SystemDictionary.lookup("pre-war") != nil, "No English dictionary on this Mac."
        )
        for (text, expected) in [
            ("Ph.D.", "PhD"), ("Ph.D", "PhD"), ("U.K.", "UK"), ("U.S.", "U.S."), ("e.g.", "e.g."), ("e.g", "e.g."), ("a.m.", "a.m."),
            ("pre–war", "pre-war"), ("London–Paris", "London–Paris"), ("'cause", "'cause"), ("'tis", "'tis"), ("don`t", "don't"),
        ] {
            XCTAssertEqual(SelectionText.prepared(text), expected, text)
        }
    }
}
