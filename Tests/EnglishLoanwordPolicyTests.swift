import XCTest
@testable import GlossPop

private enum LoanwordFixtures {
    static let paella = SystemDictionary.parse(
        raw: "paella | BrE pʌɪˈɛlə, AmE paɪˈɛlə, paɪˈeɪə | noun", term: "paella"
    )
    static let croissant = SystemDictionary.parse(
        raw: "croissant | BrE ˈk(r)wasɒ̃, ˈk(r)wɑːsɒ̃, AmE ˌk(r)wɑˈsɑn(t) | noun", term: "croissant"
    )
    static let cafe = SystemDictionary.parse(
        raw: "cafe | BrE ˈkafeɪ, AmE kæˈfeɪ | noun", term: "café"
    )
    static let crepe = SystemDictionary.parse(
        raw: "crêpe, crepe | BrE kreɪp, krɛp, AmE kreɪp, krɛp | noun", term: "crêpe"
    )
    static let chorizo = SystemDictionary.parse(
        raw: "chorizo | tʃəˈriːsəʊ, tʃəˈriːzəʊ | noun", term: "chorizo"
    )
    static let biryani = SystemDictionary.parse(
        raw: "biryani | ˌbɪriˈɑːni | noun", term: "biryani"
    )
    static let bonjour = SystemDictionary.parse(
        raw: "bonjour | bɒ̃ˈʒʊə, bɒnˈʒʊə, bɒnˈʒɔː | exclamation", term: "bonjour"
    )
    static let rioja = SystemDictionary.parse(
        raw: "Rioja | riˈɒkə | a wine", term: "Rioja"
    )
    static let periPeri = SystemDictionary.parse(
        raw: "peri-peri | pɛriˈpɛri | noun", term: "piri-piri"
    )
    static let fajitas = SystemDictionary.parse(
        raw: "fajitas | fəˈhiːtəz | plural noun", term: "fajita"
    )
    static let oder = SystemDictionary.parse(
        raw: "Oder | ˈəʊdə | a river of central Europe", term: "oder"
    )
    static let uber = SystemDictionary.parse(
        raw: "uber- | ˈuːbə | combining form", term: "über"
    )
    static let gaudi = SystemDictionary.parse(
        raw: "Gaudí, Antonio | ɡaʊˈdiː, ˈɡaʊdiː | Spanish architect", term: "Gaudí"
    )
    static let jalapeno = SystemDictionary.parse(
        raw: "jalapeño | haləˈpiːnəʊ, haləˈpeɪn(j)əʊ | noun", term: "jalapeno"
    )
    static let tikkaMasala = SystemDictionary.parse(
        raw: "tikka masala | ˌtiːkə məˈsɑːlə, ˌtɪkə məˈsɑːlə | noun", term: "tikka masala"
    )
    static let sangria = SystemDictionary.parse(
        raw: "sangria | BrE saŋˈɡriːə, AmE sæŋˈɡriə | noun", term: "sangria"
    )
    static let burritos = SystemDictionary.parse(
        raw: "burrito | BrE bʊˈriːtəʊ, AmE bəˈridoʊ | noun", term: "burritos"
    )
    static let morale = SystemDictionary.parse(
        raw: "morale | BrE məˈrɑːl, AmE məˈræl | noun", term: "Morales"
    )
    static let viz = SystemDictionary.parse(
        raw: "viz. | BrE vɪz, AmE vɪz | adverb", term: "viz."
    )
    static let danke = SystemDictionary.parse(
        raw: "danke 弹壳 dànké noun", term: "danke"
    )
}

final class EnglishLoanwordPolicyTests: XCTestCase {
    private static func classified(
        _ code: String, confident: Bool, kind: InputKind = .word
    ) -> ClassifiedInput {
        let source = Locale.Language(identifier: code)
        return ClassifiedInput(kind: kind, source: source, sourceCode: source.minimalIdentifier, confident: confident)
    }

    private static func evidence(
        _ entry: SystemDictionary.Entry? = nil, guessKnown: Bool?, reader: Bool = false
    ) -> EnglishLoanwordPolicy.Evidence {
        EnglishLoanwordPolicy.Evidence(entry: entry, guessKnown: guessKnown, readerLanguageKnown: reader)
    }

    func testExpectedBehaviourFixturesCarryTheirTranscriptions() throws {
        func isLabelled(_ entry: SystemDictionary.Entry) -> Bool {
            entry.pronunciations.contains { $0.variants.contains { $0.accent != nil } }
        }

        for fixture in [
            LoanwordFixtures.paella, LoanwordFixtures.croissant, LoanwordFixtures.cafe,
            LoanwordFixtures.crepe, LoanwordFixtures.sangria, LoanwordFixtures.burritos,
            LoanwordFixtures.morale, LoanwordFixtures.viz,
        ] {
            let entry = try XCTUnwrap(fixture)
            XCTAssertEqual(entry.pronunciations.count, 1, entry.headword)
            XCTAssertTrue(isLabelled(entry), entry.headword)
        }

        for fixture in [
            LoanwordFixtures.chorizo, LoanwordFixtures.biryani, LoanwordFixtures.bonjour,
            LoanwordFixtures.rioja, LoanwordFixtures.periPeri, LoanwordFixtures.fajitas,
            LoanwordFixtures.oder, LoanwordFixtures.uber, LoanwordFixtures.gaudi,
            LoanwordFixtures.jalapeno, LoanwordFixtures.tikkaMasala,
        ] {
            let entry = try XCTUnwrap(fixture)
            XCTAssertEqual(entry.pronunciations.count, 1, entry.headword)
            XCTAssertFalse(isLabelled(entry), entry.headword)
        }

        let danke = try XCTUnwrap(LoanwordFixtures.danke)
        XCTAssertEqual(danke.pronunciations.count, 0)
        XCTAssertEqual(try XCTUnwrap(LoanwordFixtures.cafe).headword, "cafe")
        XCTAssertEqual(try XCTUnwrap(LoanwordFixtures.crepe).headword, "crêpe, crepe")
    }

    func testExpectedBehaviourOnlyAThirdLanguageGuessOnALatinWordOrPhraseIsReviewed() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true), text: "Merriam", kind: .word,
                first: "en", second: "zh-Hans"
            ),
            "pt"
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true), text: "Merriam", kind: .word,
                first: "zh-Hans", second: "en"
            ),
            "pt"
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true, kind: .phrase), text: "pão de queijo", kind: .phrase,
                first: "en", second: "zh-Hans"
            ),
            "pt"
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("ca", confident: false), text: "açaí", kind: .word,
                first: "en", second: "zh-Hans"
            ),
            "ca"
        )
        // Uses the card's effective kind rather than `classified.kind`.
        XCTAssertEqual(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true, kind: .sentence), text: "Merriam Webster", kind: .phrase,
                first: "en", second: "zh-Hans"
            ),
            "pt"
        )

        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true, kind: .sentence), text: "Merriam is a dictionary.",
                kind: .sentence, first: "en", second: "zh-Hans"
            )
        )
        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("pt", confident: true), text: "Merriam", kind: .word,
                first: "fr", second: "zh-Hans"
            )
        )
        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("en", confident: false), text: "jalapeño", kind: .word,
                first: "en", second: "zh-Hans"
            )
        )
        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("nb", confident: true), text: "takk", kind: .word,
                first: "no", second: "en"
            )
        )
        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                ClassifiedInput(kind: .word, source: Locale.Language(identifier: "und"), sourceCode: "en", confident: false),
                text: "Merriam", kind: .word, first: "en", second: "zh-Hans"
            )
        )
        XCTAssertNil(
            EnglishLoanwordPolicy.guessToReview(
                Self.classified("ja", confident: true), text: "会議", kind: .word,
                first: "en", second: "zh-Hans"
            )
        )

        XCTAssertEqual(EnglishLoanwordPolicy.otherReaderLanguage(first: "en", second: "zh-Hans"), "zh")
        XCTAssertEqual(EnglishLoanwordPolicy.otherReaderLanguage(first: "es", second: "en"), "es")
        XCTAssertNil(EnglishLoanwordPolicy.otherReaderLanguage(first: "fr", second: "zh-Hans"))
        XCTAssertEqual(EnglishLoanwordPolicy.otherReaderLanguage(first: "no", second: "en"), "nb")
    }

    func testExpectedBehaviourAnEnglishTranscriptionOfTheSelectionMakesItEnglish() {
        let cases: [(String, ClassifiedInput, SystemDictionary.Entry?, Bool?)] = [
            ("paella", Self.classified("ca", confident: true), LoanwordFixtures.paella, nil),
            ("biryani", Self.classified("tr", confident: true), LoanwordFixtures.biryani, false),
            ("chorizo", Self.classified("pt", confident: false), LoanwordFixtures.chorizo, false),
            // An unconfident guess is not protected even when its checker knows the word (unlabelled fixture).
            ("chorizo", Self.classified("pt", confident: false), LoanwordFixtures.chorizo, true),
            ("tikka masala", Self.classified("tr", confident: false, kind: .phrase), LoanwordFixtures.tikkaMasala, false),
            ("jalapeno", Self.classified("fi", confident: false), LoanwordFixtures.jalapeno, nil),
            ("café", Self.classified("es", confident: false), LoanwordFixtures.cafe, true),
            ("crêpe", Self.classified("pt", confident: true), LoanwordFixtures.crepe, false),
        ]
        for (term, input, entry, known) in cases {
            XCTAssertEqual(
                EnglishLoanwordPolicy.outcome(for: input, term: term, evidence: Self.evidence(entry, guessKnown: known)),
                .englishByDictionary,
                term
            )
        }
    }

    func testExpectedBehaviourAConfirmedGuessStandsUnlessABilingualDictionaryListsItInEnglish() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("fr", confident: true), term: "croissant",
                evidence: Self.evidence(LoanwordFixtures.croissant, guessKnown: true)
            ),
            .englishByDictionary
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("fr", confident: true), term: "bonjour",
                evidence: Self.evidence(LoanwordFixtures.bonjour, guessKnown: true)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: true), term: "Rioja",
                evidence: Self.evidence(LoanwordFixtures.rioja, guessKnown: true)
            ),
            .keptGuess
        )
        // Control: the same unlabelled entry makes an unconfident guess English.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("fr", confident: false), term: "bonjour",
                evidence: Self.evidence(LoanwordFixtures.bonjour, guessKnown: true)
            ),
            .englishByDictionary
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("pt", confident: true), term: "Pereira",
                evidence: Self.evidence(nil, guessKnown: true)
            ),
            .keptGuess
        )
    }

    func testExpectedBehaviourAWordTheReadersOtherLanguageKnowsKeepsItsGuess() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("it", confident: false), term: "zapato",
                evidence: Self.evidence(nil, guessKnown: false, reader: true)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("it", confident: false), term: "croissant",
                evidence: Self.evidence(LoanwordFixtures.croissant, guessKnown: false, reader: true)
            ),
            .englishByDictionary
        )
        // The reader's other language wins over an unlabelled entry of the selection itself.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("ca", confident: false), term: "bonjour",
                evidence: Self.evidence(LoanwordFixtures.bonjour, guessKnown: false, reader: true)
            ),
            .keptGuess
        )
    }

    func testExpectedBehaviourRegularPluralsOfLabelledHeadwordsBecomeEnglish() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: true), term: "burritos",
                evidence: Self.evidence(LoanwordFixtures.burritos, guessKnown: true)
            ),
            .englishByDictionary
        )
        // Letters outside ASCII do not keep the guess of a labelled plural.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("fr", confident: true), term: "cafés",
                evidence: Self.evidence(LoanwordFixtures.cafe, guessKnown: true)
            ),
            .englishByDictionary
        )
        // A plural of one form of a variant list.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("pt", confident: true), term: "crêpes",
                evidence: Self.evidence(LoanwordFixtures.crepe, guessKnown: true)
            ),
            .englishByDictionary
        )
        // Control: an unlabelled singular does not override a confirmed guess.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: true), term: "chorizos",
                evidence: Self.evidence(LoanwordFixtures.chorizo, guessKnown: true)
            ),
            .keptGuess
        )
        // Control: a capitalised name is not treated as the plural of a lower-case headword.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: true), term: "Morales",
                evidence: Self.evidence(LoanwordFixtures.morale, guessKnown: true)
            ),
            .keptGuess
        )

        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("burritos", of: "burrito"))
        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("tortillas", of: "tortilla"))
        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("enchiladas", of: "enchilada"))
        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("goulashes", of: "goulash"))
        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("crêpes", of: "crêpe, crepe"))
        XCTAssertTrue(EnglishLoanwordPolicy.isRegularPlural("purees", of: "puree, purée"))
        XCTAssertFalse(EnglishLoanwordPolicy.isRegularPlural("Morales", of: "morale"))
        XCTAssertFalse(EnglishLoanwordPolicy.isRegularPlural("burritos", of: "Burrito"))
        XCTAssertFalse(EnglishLoanwordPolicy.isRegularPlural("tikka masalas", of: "tikka masala"))
    }

    func testEdgeCaseNearFormsPrefixesAndProperNames() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("ro", confident: false, kind: .phrase), term: "piri-piri",
                evidence: Self.evidence(LoanwordFixtures.periPeri, guessKnown: nil)
            ),
            .englishBySpelling
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("cs", confident: false), term: "fajita",
                evidence: Self.evidence(LoanwordFixtures.fajitas, guessKnown: nil)
            ),
            .englishBySpelling
        )

        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("de", confident: false), term: "oder",
                evidence: Self.evidence(LoanwordFixtures.oder, guessKnown: nil)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("de", confident: false), term: "über",
                evidence: Self.evidence(LoanwordFixtures.uber, guessKnown: nil)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("de", confident: false), term: "uber",
                evidence: Self.evidence(LoanwordFixtures.uber, guessKnown: nil)
            ),
            .keptGuess
        )
        // Its entry is a near form, but the term carries letters outside ASCII.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("ca", confident: true), term: "Gaudí",
                evidence: Self.evidence(LoanwordFixtures.gaudi, guessKnown: nil)
            ),
            .keptGuess
        )
        // Pipe-less entries carry no IPA transcription.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("de", confident: false), term: "danke",
                evidence: Self.evidence(LoanwordFixtures.danke, guessKnown: true)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("de", confident: false), term: "Oder",
                evidence: Self.evidence(LoanwordFixtures.oder, guessKnown: nil)
            ),
            .englishByDictionary
        )
    }

    func testExpectedBehaviourNamesBrandsAndAcronymsAreEnglishUnlessConfirmed() {
        let englishCases: [(String, ClassifiedInput, Bool?)] = [
            ("Merriam", Self.classified("pt", confident: true), false),
            ("Merriam", Self.classified("pt", confident: true), nil),
            ("Zara", Self.classified("hr", confident: false), nil),
            ("Salah", Self.classified("id", confident: true), nil),
            ("Nadhim Zahawi", Self.classified("id", confident: true, kind: .phrase), nil),
            ("Pochettino", Self.classified("it", confident: false), true),
            ("AI", Self.classified("ro", confident: false), nil),
            ("Virgil van Dijk", Self.classified("ro", confident: false, kind: .phrase), nil),
        ]
        for (term, input, known) in englishCases {
            XCTAssertEqual(
                EnglishLoanwordPolicy.outcome(for: input, term: term, evidence: Self.evidence(nil, guessKnown: known)),
                .englishBySpelling,
                term
            )
        }

        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: true), term: "Estrella",
                evidence: Self.evidence(nil, guessKnown: true)
            ),
            .keptGuess
        )
        // Known limit: a name whose lower-case form passes a checker's compounding or suffix rules keeps a
        // confident guess.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("nl", confident: true), term: "Meera",
                evidence: Self.evidence(nil, guessKnown: true)
            ),
            .keptGuess
        )
    }

    func testEdgeCaseLowerCaseTextNoCheckerCanJudgeKeepsItsGuess() {
        let keptCases: [(String, ClassifiedInput, Bool?)] = [
            ("terima kasih", Self.classified("id", confident: true, kind: .phrase), nil),
            ("talo", Self.classified("fi", confident: false), nil),
            ("perro", Self.classified("es", confident: false), true),
            ("kein Problem", Self.classified("de", confident: true, kind: .phrase), true),
        ]
        for (term, input, known) in keptCases {
            XCTAssertEqual(
                EnglishLoanwordPolicy.outcome(for: input, term: term, evidence: Self.evidence(nil, guessKnown: known)),
                .keptGuess,
                term
            )
        }

        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("nl", confident: true, kind: .phrase), term: "saag paneer",
                evidence: Self.evidence(nil, guessKnown: false)
            ),
            .englishBySpelling
        )
    }

    func testEdgeCaseLettersOutsideASCIIKeepTheirGuess() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("pt", confident: true), term: "Gonçalves",
                evidence: Self.evidence(nil, guessKnown: false)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("es", confident: false), term: "Rodríguez",
                evidence: Self.evidence(nil, guessKnown: false)
            ),
            .keptGuess
        )
    }

    func testEdgeCasePlainFormNormalisesFormattingAndAllowsNonLetterASCII() {
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("nb", confident: false, kind: .phrase), term: "M&S",
                evidence: Self.evidence(nil, guessKnown: nil)
            ),
            .englishBySpelling
        )
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "Nadhim\u{00A0}Zahawi"), "Nadhim Zahawi")
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "Nadhim\tZahawi"), "Nadhim Zahawi")
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "ｐａｅｌｌａ"), "paella")
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "pa\u{00AD}ella"), "paella")

        // Controls: letters outside ASCII still keep their guess, including decomposed forms composed by NFKC.
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("pt", confident: false),
                term: EnglishLoanwordPolicy.term(of: "Gonçalves"),
                evidence: Self.evidence(nil, guessKnown: nil)
            ),
            .keptGuess
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.outcome(
                for: Self.classified("pt", confident: false),
                term: EnglishLoanwordPolicy.term(of: "Beyonce\u{0301}"),
                evidence: Self.evidence(nil, guessKnown: nil)
            ),
            .keptGuess
        )
    }

    func testExpectedBehaviourHeadwordRelationTermAndWords() {
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("jalapeño", to: "jalapeno"), .same)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("cafe", to: "café"), .same)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("crêpe, crepe", to: "crepe"), .same)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("schadenfreude", to: "Schadenfreude"), .same)
        XCTAssertEqual(
            EnglishLoanwordPolicy.headwordRelation("tikka masala", to: EnglishLoanwordPolicy.term(of: " tikka  masala ")),
            .same
        )
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("Oder", to: "oder"), .unrelated)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("uber-", to: "über"), .unrelated)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("Gaudí, Antonio", to: "Gaudí"), .nearForm)
        XCTAssertEqual(EnglishLoanwordPolicy.headwordRelation("peri-peri", to: "piri-piri"), .nearForm)

        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "“paella.”"), "paella")
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "(Merriam)"), "Merriam")
        XCTAssertEqual(EnglishLoanwordPolicy.term(of: "Nando's"), "Nando's")

        XCTAssertTrue(EnglishLoanwordPolicy.isEveryWordCapitalised("Merriam-Webster"))
        XCTAssertTrue(EnglishLoanwordPolicy.isEveryWordCapitalised("AI"))
        XCTAssertTrue(EnglishLoanwordPolicy.isEveryWordCapitalised("Pret A Manger"))
        XCTAssertTrue(EnglishLoanwordPolicy.isEveryWordCapitalised("Virgil van Dijk"))
        XCTAssertTrue(EnglishLoanwordPolicy.isEveryWordCapitalised("Omar al-Bashir"))
        XCTAssertFalse(EnglishLoanwordPolicy.isEveryWordCapitalised("kein Problem"))
        XCTAssertFalse(EnglishLoanwordPolicy.isEveryWordCapitalised("van Gogh"))
        XCTAssertFalse(EnglishLoanwordPolicy.isEveryWordCapitalised("pain au chocolat"))
        XCTAssertFalse(EnglishLoanwordPolicy.isEveryWordCapitalised("iPhone"))
        XCTAssertFalse(EnglishLoanwordPolicy.isEveryWordCapitalised(""))

        XCTAssertEqual(EnglishLoanwordPolicy.words(in: "pão de queijo"), ["pão", "de", "queijo"])
        XCTAssertEqual(EnglishLoanwordPolicy.words(in: "piri-piri"), ["piri", "piri"])
        XCTAssertEqual(EnglishLoanwordPolicy.words(in: "Nando's"), ["Nando's"])
        XCTAssertEqual(EnglishLoanwordPolicy.words(in: "7-Eleven"), ["Eleven"])
        XCTAssertEqual(EnglishLoanwordPolicy.words(in: ""), [])

        let pt = Self.classified("pt", confident: false, kind: .phrase)
        XCTAssertEqual(EnglishLoanwordPolicy.reviewed(pt, outcome: .keptGuess), pt)
        let promoted = EnglishLoanwordPolicy.reviewed(pt, outcome: .englishBySpelling)
        XCTAssertEqual(promoted.sourceCode, "en")
        XCTAssertEqual(promoted.source, Locale.Language(identifier: "en"))
        XCTAssertTrue(promoted.confident)
        XCTAssertEqual(promoted.kind, .phrase)
        XCTAssertNil(promoted.unconfidentGuess)
    }

    @MainActor
    func testExpectedBehaviourReviewGathersEvidenceOnlyForReviewedSelections() throws {
        let entries: [String: SystemDictionary.Entry] = [
            "paella": try XCTUnwrap(LoanwordFixtures.paella),
            "croissant": try XCTUnwrap(LoanwordFixtures.croissant),
        ]
        let service = FakeSpellingService()
        let spelling = SpellingEvidence(service: service)
        var lookups: [String] = []
        let lookUp: (String) -> SystemDictionary.Entry? = { term in
            lookups.append(term)
            return entries[term]
        }

        let paella = Self.classified("ca", confident: true)
        let reviewedPaella = EnglishLoanwordPolicy.review(
            paella, selection: "paella.", kind: .word, first: "en", second: "zh-Hans",
            spelling: spelling, lookUp: lookUp
        )
        XCTAssertEqual(reviewedPaella.sourceCode, "en")
        XCTAssertTrue(reviewedPaella.confident)
        XCTAssertEqual(lookups, ["paella"])

        lookups.removeAll()
        let asksBeforeSentence = service.asks.count
        var evaluatedSpelling = false
        let sentence = Self.classified("ca", confident: true, kind: .sentence)
        let reviewedSentence = EnglishLoanwordPolicy.review(
            sentence, selection: "Paella is a rice dish.", kind: .sentence, first: "en", second: "zh-Hans",
            spelling: { evaluatedSpelling = true; return spelling }(), lookUp: lookUp
        )
        XCTAssertEqual(reviewedSentence, sentence)
        XCTAssertEqual(lookups, [])
        XCTAssertEqual(service.asks.count, asksBeforeSentence)
        XCTAssertFalse(evaluatedSpelling)

        lookups.removeAll()
        let zapato = Self.classified("it", confident: false)
        let reviewedZapato = EnglishLoanwordPolicy.review(
            zapato, selection: "zapato", kind: .word, first: "en", second: "es",
            spelling: spelling, lookUp: lookUp
        )
        XCTAssertEqual(reviewedZapato, zapato)

        lookups.removeAll()
        var merriamSpellingEvaluations = 0
        let merriam = Self.classified("pt", confident: true)
        let reviewedMerriam = EnglishLoanwordPolicy.review(
            merriam, selection: "Merriam", kind: .word, first: "en", second: "zh-Hans",
            spelling: { merriamSpellingEvaluations += 1; return spelling }(), lookUp: lookUp
        )
        XCTAssertEqual(reviewedMerriam.sourceCode, "en")
        XCTAssertTrue(reviewedMerriam.confident)
        XCTAssertEqual(lookups, ["Merriam"])
        XCTAssertEqual(merriamSpellingEvaluations, 1)

        lookups.removeAll()
        let asksBeforeFrenchReader = service.asks.count
        evaluatedSpelling = false
        let reviewedForFrenchReader = EnglishLoanwordPolicy.review(
            merriam, selection: "Merriam", kind: .word, first: "fr", second: "zh-Hans",
            spelling: { evaluatedSpelling = true; return spelling }(), lookUp: lookUp
        )
        XCTAssertEqual(reviewedForFrenchReader, merriam)
        XCTAssertEqual(lookups, [])
        XCTAssertEqual(service.asks.count, asksBeforeFrenchReader)
        XCTAssertFalse(evaluatedSpelling)
    }

    @MainActor
    func testExpectedBehaviourReviewWiresSpellingRulesAndFallbackLookup() throws {
        let spelling = SpellingEvidence(service: FakeSpellingService())

        // The guess checker accepts German nouns as written.
        let bahnhof = Self.classified("de", confident: true)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                bahnhof, selection: "Bahnhof", kind: .word, first: "en", second: "zh-Hans",
                spelling: spelling, lookUp: { _ in nil }
            ),
            bahnhof
        )

        // The reader's other language checks lower case only, so capitalised-only German entries do not block.
        let zhangWei = Self.classified("id", confident: true, kind: .phrase)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                zhangWei, selection: "Zhang Wei", kind: .phrase, first: "en", second: "de",
                spelling: spelling, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )
        let merriam = Self.classified("pt", confident: true)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                merriam, selection: "Merriam", kind: .word, first: "en", second: "de",
                spelling: spelling, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )

        // The reader's other language does not claim a word that an English checker also knows.
        let chorizoEntry = try XCTUnwrap(LoanwordFixtures.chorizo)
        let sharedChorizo = SpellingEvidence(service: FakeSpellingService(checkers: [
            "es": .knows(["chorizo"]),
            "en": .knows(["chorizo"]),
        ]))
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                Self.classified("pt", confident: false), selection: "chorizo", kind: .word,
                first: "en", second: "es", spelling: sharedChorizo,
                lookUp: { $0 == "chorizo" ? chorizoEntry : nil }
            ).sourceCode,
            "en"
        )
        let sharedHotel = SpellingEvidence(service: FakeSpellingService(checkers: [
            "it": .knows([]),
            "es": .knows(["hotel"]),
            "en": .knows(["hotel"]),
        ]))
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                Self.classified("it", confident: false), selection: "hotel", kind: .word,
                first: "en", second: "es", spelling: sharedHotel, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )

        // When the trimmed term misses, lookUp falls back to the punctuation-bearing trimmed selection.
        let vizEntry = try XCTUnwrap(LoanwordFixtures.viz)
        var vizLookups: [String] = []
        let reviewedViz = EnglishLoanwordPolicy.review(
            Self.classified("cs", confident: false), selection: "viz.", kind: .word,
            first: "en", second: "zh-Hans", spelling: spelling,
            lookUp: { term in
                vizLookups.append(term)
                return term == "viz." ? vizEntry : nil
            }
        )
        XCTAssertEqual(reviewedViz.sourceCode, "en")
        XCTAssertEqual(vizLookups, ["viz", "viz."])

        // Edge punctuation is stripped before judging a name.
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                merriam, selection: "(Merriam)", kind: .word, first: "en", second: "zh-Hans",
                spelling: spelling, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )

        // German compounds and dotted abbreviations confirm the guess; dotted names stay English.
        let germanSpecial = SpellingEvidence(service: FakeSpellingService(checkers: [
            "de": .knows(["Gulasch", "Suppe", "usw."]),
        ]))
        let gulasch = Self.classified("de", confident: true)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                gulasch, selection: "Gulaschsuppe", kind: .word, first: "en", second: "zh-Hans",
                spelling: germanSpecial, lookUp: { _ in nil }
            ),
            gulasch
        )
        let usw = Self.classified("de", confident: true)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                usw, selection: "usw.", kind: .word, first: "en", second: "zh-Hans",
                spelling: germanSpecial, lookUp: { _ in nil }
            ),
            usw
        )
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                merriam, selection: "Merriam.", kind: .word, first: "en", second: "zh-Hans",
                spelling: spelling, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )

        // Learned words give no evidence: a capitalised name still becomes English, while a lower-case word
        // with no entry keeps its guess.
        let learnedMerriam = SpellingEvidence(service: FakeSpellingService(learned: ["merriam"]))
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                merriam, selection: "Merriam", kind: .word, first: "en", second: "zh-Hans",
                spelling: learnedMerriam, lookUp: { _ in nil }
            ).sourceCode,
            "en"
        )
        let learnedChorizo = SpellingEvidence(service: FakeSpellingService(learned: ["chorizo"]))
        let chorizo = Self.classified("pt", confident: false)
        XCTAssertEqual(
            EnglishLoanwordPolicy.review(
                chorizo, selection: "chorizo", kind: .word, first: "en", second: "zh-Hans",
                spelling: learnedChorizo, lookUp: { _ in nil }
            ),
            chorizo
        )
    }
}
