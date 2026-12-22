import XCTest
@testable import GlossPop

private func v(_ accent: EnglishAccent?, _ ipa: String) -> PronunciationVariant {
    PronunciationVariant(accent: accent, ipa: ipa)
}

/// Group shapes as the system dictionary returns them (layout and transcriptions only).
private enum Groups {
    static let record = [
        PronunciationGroup(label: "noun", variants: [v(.british, "ˈrɛkɔːd"), v(.american, "ˈrɛkərd")]),
        PronunciationGroup(label: "verb", variants: [v(.british, "rɪˈkɔːd"), v(.american, "rəˈkɔrd")]),
    ]
    static let lead = [
        PronunciationGroup(label: "verb, noun, adjective", variants: [v(.british, "liːd"), v(.american, "lid")]),
        PronunciationGroup(label: "noun", variants: [v(.british, "lɛd"), v(.american, "lɛd")]),
    ]
    static let read = [
        PronunciationGroup(label: "verb, noun", variants: [v(.british, "riːd"), v(.american, "rid")]),
        PronunciationGroup(label: "past tense, past participle read", variants: [v(nil, "red")]),
    ]
    static let tomato = [
        PronunciationGroup(label: "", variants: [v(.british, "təˈmɑːtəʊ"), v(.american, "təˈmeɪˌdoʊ")]),
    ]
    static let present = [
        PronunciationGroup(label: "adjective, noun", variants: [v(.american, "ˈprɛznt")]),
        PronunciationGroup(label: "verb", variants: [v(.british, "prɪˈzɛnt"), v(.american, "priˈzɛnt")]),
    ]
}

final class SentenceSpeechTests: XCTestCase {
    private let card = UUID()

    private func side(_ text: String, _ language: String = "en", _ side: PassageSide = .source) throws -> TokenisedSide {
        let runs = try XCTUnwrap(SentenceTokens.runs(of: text, language: language))
        return TokenisedSide(side: side, language: language, text: text, runs: runs)
    }

    private func run(_ word: String, in side: TokenisedSide, occurrence: Int = 0) throws -> Int {
        let matches = side.runs.indices.filter { side.runs[$0].kind == .word && side.runs[$0].text == word }
        return try XCTUnwrap(matches.dropFirst(occurrence).first)
    }

    // MARK: Which side

    private func tokenised(
        kind: InputKind? = .sentence, isWordCard: Bool = false,
        choice: PassageSpeechPolicy.Choice? = .init(side: .source, language: "en"),
        underWay: Bool = false, finished: String? = "完成", hasVoice: Bool = true
    ) -> (side: PassageSide, language: String, text: String)? {
        SentenceSpeech.tokenisedText(
            kind: kind, isWordCard: isWordCard, choice: choice, source: "Call it a day.",
            translationUnderWay: underWay, finishedTranslation: finished, hasVoice: hasVoice
        )
    }

    func testExpectedBehaviourForeignSourceIsTokenisedWhileAndAfterTranslating() {
        XCTAssertEqual(tokenised()?.text, "Call it a day.")
        XCTAssertEqual(tokenised()?.side, .source)
        XCTAssertEqual(tokenised(underWay: true, finished: nil)?.text, "Call it a day.")
        XCTAssertNil(tokenised(underWay: false, finished: nil), "a failed card shows no source line")
    }

    func testExpectedBehaviourForeignTranslationIsTokenisedOnlyOnceFinished() {
        let choice = PassageSpeechPolicy.Choice(side: .translation, language: "en")
        XCTAssertNil(tokenised(choice: choice, underWay: true, finished: nil))
        let done = tokenised(choice: choice, finished: "It was a long meeting.")
        XCTAssertEqual(done?.side, .translation)
        XCTAssertEqual(done?.text, "It was a long meeting.")
        XCTAssertEqual(done?.language, "en")
    }

    func testEdgeCaseNoTokensWithoutAVoiceOnWordCardsOrWithoutASide() {
        XCTAssertNil(tokenised(hasVoice: false))
        XCTAssertNil(tokenised(isWordCard: true))
        XCTAssertNil(tokenised(kind: .word))
        XCTAssertNil(tokenised(kind: nil))
        XCTAssertNil(tokenised(choice: nil))
    }

    func testEdgeCaseTextOverTheWordBoundStaysPlain() {
        let long = Array(repeating: "word", count: SentenceTokens.maxWords + 1).joined(separator: " ")
        XCTAssertNil(SentenceTokens.runs(of: long, language: "en"))
    }

    // MARK: Layout pieces

    func testExpectedBehaviourPunctuationStaysWithItsWords() throws {
        let side = try side("He said “stop,” then left.")
        let pieces = SentenceSpeech.pieces(of: side.runs)
        let summary = pieces.map { piece -> String in
            switch piece.kind {
            case .word: return (piece.breaksBefore ? "|" : "") + "W:" + piece.text
            case .text: return (piece.breaksBefore ? "|" : "") + "T:" + piece.text
            case .space: return "_"
            case .lineBreak: return "/"
            }
        }
        XCTAssertEqual(summary, ["|W:He", "_", "|W:said", "_", "|T:“", "W:stop", "T:,”", "_", "|W:then", "_", "|W:left", "T:."])
    }

    func testExpectedBehaviourLineBreaksSurviveAndCJKWordsCanBreak() throws {
        let side = try side("First line.\nSecond line.")
        let kinds = SentenceSpeech.pieces(of: side.runs).map(\.kind)
        XCTAssertTrue(kinds.contains(.lineBreak))
        let chinese = try self.side("我们明天开会。", "zh-Hans")
        let words = SentenceSpeech.pieces(of: chinese.runs).filter {
            if case .word = $0.kind { return true } else { return false }
        }
        XCTAssertGreaterThan(words.count, 1)
        XCTAssertTrue(words.allSatisfy(\.breaksBefore))
    }

    // MARK: Requests

    func testExpectedBehaviourTokenRequestSpeaksTheWordAsWritten() throws {
        let side = try side("Please Record it.")
        let index = try run("Record", in: side)
        let reading = TokenReading(word: "Record", label: "verb", transcription: "rɪˈkɔːd", printed: "/rɪˈkɔːd/")
        let request = SentenceSpeech.tokenRequest(cardID: card, side: side, run: index, accent: .british, reading: reading)
        XCTAssertEqual(request, CardSpeechRequest(
            id: .token(card: card, word: index), text: "Record", language: "en", accent: .british, transcription: "rɪˈkɔːd"
        ))
    }

    func testExpectedBehaviourOtherLanguagesSpeakPlainInTheirLanguage() throws {
        let side = try side("我们明天开会。", "zh-Hans", .translation)
        let index = try XCTUnwrap(side.runs.firstIndex { $0.kind == .word })
        let request = try XCTUnwrap(
            SentenceSpeech.tokenRequest(cardID: card, side: side, run: index, accent: .american, reading: nil)
        )
        XCTAssertEqual(request.language, "zh-Hans")
        XCTAssertNil(request.accent)
        XCTAssertNil(request.transcription)
        XCTAssertEqual(request.id, .token(card: card, word: index))
    }

    func testEdgeCaseSeparatorsAndMissingRunsMakeNoRequest() throws {
        let side = try side("Hello, world.")
        let separator = try XCTUnwrap(side.runs.firstIndex { $0.kind == .separator })
        XCTAssertNil(SentenceSpeech.tokenRequest(cardID: card, side: side, run: separator, accent: .british, reading: nil))
        XCTAssertNil(SentenceSpeech.tokenRequest(cardID: card, side: side, run: 99, accent: .british, reading: nil))
    }

    // MARK: Reading in context

    func testExpectedBehaviourRecordReadsByItsPartOfSpeech() {
        let verb = SentenceSpeech.reading(
            word: "record", context: TokenContext(partOfSpeech: "verb", headword: "record", groups: Groups.record),
            accent: .british
        )
        XCTAssertEqual(verb, TokenReading(word: "record", label: "verb", transcription: "rɪˈkɔːd", printed: "/rɪˈkɔːd/"))
        let noun = SentenceSpeech.reading(
            word: "Record", context: TokenContext(partOfSpeech: "noun", headword: "record", groups: Groups.record),
            accent: .american
        )
        XCTAssertEqual(noun.label, "noun")
        XCTAssertEqual(noun.transcription, HeadwordReadings.transcription(groups: Groups.record, group: 0, accent: .american))
        XCTAssertEqual(noun.printed, "/ˈrekərd/")
    }

    func testExpectedBehaviourImperativeReadingOverridesTheTaggedNoun() {
        let cues = ReadingInContext.Cues(
            words: [.init(text: "Record", partOfSpeech: "noun"), .init(text: "it", partOfSpeech: "pronoun")],
            targetIndex: 0, gapFromPreviousWord: "", gapToNextWord: " ", characterAfterNextWord: ".", followsPluralNoun: false
        )
        let context = TokenContext(partOfSpeech: "noun", headword: "record", groups: Groups.record, cues: cues)

        XCTAssertEqual(
            SentenceSpeech.reading(word: "Record", context: context, accent: .british),
            TokenReading(word: "Record", label: "verb", transcription: "rɪˈkɔːd", printed: "/rɪˈkɔːd/")
        )
    }

    func testExpectedBehaviourCollocationChoosesAReadingWhenTheTaggerAbstains() {
        let cues = ReadingInContext.Cues(
            words: [.init(text: "lead", partOfSpeech: "noun"), .init(text: "pipes", partOfSpeech: "noun")],
            targetIndex: 0, gapFromPreviousWord: "", gapToNextWord: " ", characterAfterNextWord: ".", followsPluralNoun: false
        )
        let context = TokenContext(partOfSpeech: nil, headword: "lead", groups: Groups.lead, cues: cues)

        XCTAssertEqual(
            SentenceSpeech.reading(word: "lead", context: context, accent: .british),
            TokenReading(word: "lead", label: "noun", transcription: "lɛd", printed: "/led/")
        )
    }

    func testExpectedBehaviourWoundDownUsesTheUnlabelledTranscriptionOnAbstention() {
        let groups = [
            PronunciationGroup(label: "noun, verb", variants: [v(.british, "ˈwuːnd")]),
            PronunciationGroup(label: "", variants: [v(.british, "waʊnd")]),
        ]
        let cues = ReadingInContext.Cues(
            words: [
                .init(text: "Services", partOfSpeech: "noun"), .init(text: "wound", partOfSpeech: "verb"),
                .init(text: "down", partOfSpeech: "adverb"),
            ],
            targetIndex: 1, gapFromPreviousWord: " ", gapToNextWord: " ", characterAfterNextWord: ".", followsPluralNoun: true
        )
        let context = TokenContext(partOfSpeech: nil, headword: "wound", groups: groups, cues: cues)

        XCTAssertEqual(
            SentenceSpeech.reading(word: "wound", context: context, accent: .british),
            TokenReading(word: "wound", label: nil, transcription: "waʊnd", printed: "/waʊnd/")
        )
    }

    func testExpectedBehaviourCloseToCorrectsTheTranscriptionOnlyWithAnOrdinaryReading() {
        let groups = [
            PronunciationGroup(label: "adjective, adverb", variants: [v(.american, "kloʊs")]),
            PronunciationGroup(label: "verb", variants: [v(.american, "kloʊz")]),
        ]
        let cues = ReadingInContext.Cues(
            words: [
                .init(text: "Stay", partOfSpeech: "verb"), .init(text: "close", partOfSpeech: "verb"),
                .init(text: "to", partOfSpeech: "preposition"), .init(text: "me", partOfSpeech: "pronoun"),
            ],
            targetIndex: 1, gapFromPreviousWord: " ", gapToNextWord: " ", characterAfterNextWord: " ", followsPluralNoun: false
        )
        var context = TokenContext(partOfSpeech: "verb", headword: "close", groups: groups, cues: cues)

        XCTAssertEqual(
            SentenceSpeech.reading(word: "close", context: context, accent: .american),
            TokenReading(word: "close", label: "adjective, adverb", transcription: "kloʊs", printed: "/kloʊs/")
        )
        context.partOfSpeech = nil
        XCTAssertEqual(
            SentenceSpeech.reading(word: "close", context: context, accent: .american),
            TokenReading(word: "close", label: nil, transcription: nil, printed: nil)
        )
    }

    func testEdgeCaseAmbiguousLeadIsReadPlain() {
        let reading = SentenceSpeech.reading(
            word: "lead", context: TokenContext(partOfSpeech: "noun", headword: "lead", groups: Groups.lead),
            accent: .british
        )
        XCTAssertEqual(reading, TokenReading(word: "lead", label: nil, transcription: nil, printed: nil))
        XCTAssertNil(SentenceSpeech.caption(reading))
    }

    func testEdgeCaseReadAsAVerbCannotTellPresentFromPast() {
        let reading = SentenceSpeech.reading(
            word: "read", context: TokenContext(partOfSpeech: "verb", headword: "read", groups: Groups.read),
            accent: .british
        )
        XCTAssertNil(reading.transcription)
        XCTAssertNil(reading.printed)
    }

    func testEdgeCaseInflectedFormIsReadPlain() {
        let reading = SentenceSpeech.reading(
            word: "records", context: TokenContext(partOfSpeech: "noun", headword: "record", groups: Groups.record),
            accent: .british
        )
        XCTAssertEqual(reading, TokenReading(word: "records", label: nil, transcription: nil, printed: nil))
    }

    func testExpectedBehaviourSingleReadingIsCaptionedButSpokenPlain() {
        let reading = SentenceSpeech.reading(
            word: "Tomato", context: TokenContext(partOfSpeech: "noun", headword: "tomato", groups: Groups.tomato),
            accent: .american
        )
        XCTAssertEqual(reading, TokenReading(word: "Tomato", label: nil, transcription: nil, printed: "/təˈmeɪˌtoʊ/"))
        XCTAssertEqual(SentenceSpeech.caption(reading), "Tomato · /təˈmeɪˌtoʊ/")
        let plural = SentenceSpeech.reading(
            word: "tomatoes", context: TokenContext(partOfSpeech: "noun", headword: "tomato", groups: Groups.tomato),
            accent: .american
        )
        XCTAssertNil(plural.printed)
    }

    func testExpectedBehaviourAGreekLetterIsReadByItsDictionaryName() {
        let mu = [PronunciationGroup(label: "", variants: [v(nil, "mjuː")])]
        for letter in ["μ", "µ"] {   // the Greek letter and the micro sign
            let reading = SentenceSpeech.reading(
                word: letter, context: TokenContext(partOfSpeech: "noun", headword: "mu", groups: mu), accent: .british
            )
            XCTAssertEqual(reading.transcription, "mjuː", letter)
            XCTAssertEqual(reading.printed, "/mjuː/", letter)
        }
        let pi = [PronunciationGroup(label: "", variants: [v(.british, "pʌɪ"), v(.american, "paɪ")])]
        let reading = SentenceSpeech.reading(
            word: "π", context: TokenContext(partOfSpeech: nil, headword: "pi", groups: pi), accent: .american
        )
        XCTAssertEqual(reading.transcription, "paɪ")
    }

    func testEdgeCaseOnlyALoneGreekLetterIsReadByItsName() {
        let one = [PronunciationGroup(label: "", variants: [v(nil, "ˈdɛltə")])]
        let two = Groups.record
        // Words, numbers, symbols and Chinese keep their own spelling; so does a letter with several readings.
        for (word, headword, groups) in [
            ("ΔΔ", "delta", one), ("Δt", "delta", one), ("5", "five", one), ("€", "euro", one), ("%", "per cent", one),
            ("行", "hang", one), ("ж", "zhe", one), ("Δ", "Δ", one), ("Δ", "delta", two), ("Δ", "delta wing", one),
        ] {
            let reading = SentenceSpeech.reading(
                word: word, context: TokenContext(partOfSpeech: nil, headword: headword, groups: groups), accent: .british
            )
            XCTAssertNil(reading.transcription, "\(word) under \(headword)")
        }
    }

    func testEveryLoneGreekLetterIsReadByItsEnglishName() throws {
        // The dictionaries file only some letters under their names, and "ω" under "ohm".
        let letters: [(letter: String, name: String, british: String, american: String)] = [
            ("β", "beta", "ˈbiːtə", "ˈbeɪdə"), ("η", "eta", "ˈiːtə", "ˈeɪdə"), ("ζ", "zeta", "ˈziːtə", "ˈzeɪdə"),
            ("ω", "omega", "ˈəʊmɪɡə", "oʊˈmeɪɡə"), ("Σ", "sigma", "ˈsɪɡmə", "ˈsɪɡmə"), ("ς", "sigma", "ˈsɪɡmə", "ˈsɪɡmə"),
            ("μ", "mu", "mjuː", "mju"), ("\u{B5}", "mu", "mjuː", "mju"), ("ϕ", "phi", "fʌɪ", "faɪ"),
            ("Ω", "ohm", "əʊm", "oʊm"), ("\u{2126}", "ohm", "əʊm", "oʊm"),
        ]
        for (letter, name, british, american) in letters {
            let entry = try XCTUnwrap(GreekLetterName.reading(of: letter), letter)
            XCTAssertEqual(entry.name, name, letter)
            let context = TokenContext(partOfSpeech: nil, headword: entry.name, groups: [entry.group])
            for (accent, ipa) in [(EnglishAccent.british, british), (.american, american)] {
                XCTAssertEqual(SentenceSpeech.reading(word: letter, context: context, accent: accent).transcription, ipa, letter)
            }
        }
        for text in ["ΔT", "μm", "αβ", "ά", "a", "5", "ж", "", "  "] {
            XCTAssertNil(GreekLetterName.reading(of: text), text)
        }
    }

    func testGreekLettersInASentenceAreReadByNameWithoutAnEntry() throws {
        let text = "Measure it in θ, not in η or ζ, and ω is not Ω."
        let runs = try XCTUnwrap(SentenceTokens.runs(of: text, language: "en"))
        var readings: [String: String] = [:]
        for run in runs where run.kind == .word && run.text.unicodeScalars.count == 1 {
            let context = TokenContext.lookUp(run: run, in: text, language: "en")
            readings[run.text] = SentenceSpeech.reading(word: run.text, context: context, accent: .british).transcription
        }
        XCTAssertEqual(readings, ["θ": "ˈθiːtə", "η": "ˈiːtə", "ζ": "ˈziːtə", "ω": "ˈəʊmɪɡə", "Ω": "əʊm"])
    }

    /// The British transcription a tap on the first `word` of `text` speaks, from the dictionary of this Mac; nil
    /// when the spelling is read.
    private func spoken(_ word: String, in text: String, accent: EnglishAccent = .british) throws -> String? {
        let side = try side(text)
        let run = side.runs[try run(word, in: side)]
        let context = TokenContext.lookUp(run: run, in: text, language: "en")
        return SentenceSpeech.reading(word: word, context: context, accent: accent).transcription
    }

    func testAPlaceIsReadByItsOwnName() throws {
        for (text, word, british, american) in [
            ("Trains to Reading are delayed.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"), ("He has lived in Reading for years.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"),
            ("The 8.15 to London, calling at Reading.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"), ("Reading station is closed.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"),
            ("She studies at Reading University.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"), ("She studies at the University of Reading.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"),
            ("Reading FC won.", "Reading", "ˈrɛdɪŋ", "ˈrɛdɪŋ"), ("We found a hotel in Nice.", "Nice", "niːs", "nis"),
            ("We flew from Nice to Rome.", "Nice", "niːs", "nis"), ("In Nice, we ate well.", "Nice", "niːs", "nis"),
            ("He is from Mobile, Alabama.", "Mobile", "məʊˈbiːl", "moʊˈbil"),
        ] {
            XCTAssertEqual(try spoken(word, in: text), british, text)
            XCTAssertEqual(try spoken(word, in: text, accent: .american), american, text)
        }
        let side = try side("Trains to Reading are delayed.")
        let run = side.runs[try run("Reading", in: side)]
        let context = TokenContext.lookUp(run: run, in: side.text, language: "en")
        XCTAssertEqual(SentenceSpeech.caption(SentenceSpeech.reading(word: "Reading", context: context, accent: .british)), "Reading · noun · /ˈredɪŋ/")
    }

    func testTheEverydayWordIsNotReadAsAPlace() throws {
        for (text, word) in [
            ("Reading is fun.", "Reading"), ("We went in. Reading helped.", "Reading"), ("She got good marks in Reading.", "Reading"),
            ("Pupils improved in Reading and Writing.", "Reading"), ("He is better at Reading.", "Reading"),
            ("An Introduction to Reading", "Reading"), ("A Guide to Reading Music", "Reading"), ("Getting Boys into Reading", "Reading"),
            ("The Joy of Reading", "Reading"), ("Nice weather today.", "Nice"), ("Have a Nice Day.", "Nice"),
            // The gerund opens the sentence; the next word is only the first half of its object.
            ("Reading university textbooks can be difficult.", "Reading"), ("Reading station signs in Tokyo is tricky.", "Reading"),
            ("Reading festival reviews before buying tickets is smart.", "Reading"), ("Reading Station Eleven was great.", "Reading"),
            ("He was seen in Nice company.", "Nice"), ("How to Be in Nice Weather", "Nice"), ("Mobile phones are banned.", "Mobile"),
            ("Mobile, tablet and desktop.", "Mobile"), ("He works for Mobile in Alabama.", "Mobile"),
        ] {
            XCTAssertNil(try spoken(word, in: text), text)
        }
        XCTAssertNil(PlaceNameReading.groups(for: SentenceRun(kind: .word, text: "Nice", range: "Nice".startIndex..<"Nice".endIndex), in: "Nice", language: "fr"))
    }

    func testAFormOfAnotherWordIsReadByItsPartOfSpeech() throws {
        try XCTSkipUnless(SystemDictionary.lookup("axis") != nil, "No English dictionary on this Mac.")
        XCTAssertEqual(try spoken("axes", in: "Label the x and y axes."), "ˈæksiːz")
        XCTAssertNil(try spoken("axes", in: "They sharpened two axes for chopping."))
        XCTAssertEqual(try spoken("export", in: "Tea is the main export."), "ˈɛkspɔːt")
        XCTAssertEqual(try spoken("export", in: "The arms export ban was lifted."), "ˈɛkspɔːt")
        XCTAssertNil(try spoken("export", in: "They export tea."))
        XCTAssertNil(try spoken("export", in: "These export water."), "the tagger takes the verb for a noun")
        XCTAssertEqual(try spoken("confines", in: "He confines himself to facts."), "kənˈfʌɪnz")
        XCTAssertEqual(try spoken("confines", in: "He never left the confines of the town."), "ˈkɒnfʌɪnz")
        XCTAssertEqual(try spoken("proceeds", in: "The proceeds go to charity."), "ˈprəʊsiːdz")
        XCTAssertNil(try spoken("proceeds", in: "The work proceeds slowly."))
        XCTAssertNil(try spoken("leads", in: "The dog leads are new."), "nor the metal nor the front")
    }

    private func groups(_ groups: (label: String, ipa: String)...) -> [PronunciationGroup] {
        groups.map { PronunciationGroup(label: $0.label, variants: [v(.british, $0.ipa)]) }
    }

    func testAFormInSTakesTheEndingOfItsLastSound() {
        for (ipa, form) in [("kənˈfʌɪn", "kənˈfʌɪnz"), ("rɪˈdʒɛkt", "rɪˈdʒɛkts"), ("əˈbjuːs", "əˈbjuːsɪz"), ("ˈʌpɡreɪd", "ˈʌpɡreɪdz"),
                            ("kənˈtræk(t)", "kənˈtræk(t)s"), ("ˈɪntətʃeɪn(d)ʒ", "ˈɪntətʃeɪn(d)ʒɪz"), ("səˈveɪ", "səˈveɪz"), ("ˈriːduː", "ˈriːduːz")] {
            XCTAssertEqual(WrittenForm.withEnding(v(.british, ipa)), v(.british, form))
        }
    }

    func testAWrittenFormHasTheReadingsOfItsOwnSpelling() {
        let confine = groups(("verb", "kənˈfʌɪn"), ("noun", "ˈkɒnfʌɪn"))
        XCTAssertEqual(
            WrittenForm.make(word: "Confines", headword: "confine", groups: confine) { _ in [] },
            WrittenForm(headword: "Confines", groups: groups(("verb", "kənˈfʌɪnz"), ("noun", "ˈkɒnfʌɪnz")), isFormInS: true)
        )
        let ally = groups(("noun", "ˈalʌɪ"), ("verb", "əˈlʌɪ"))
        XCTAssertEqual(WrittenForm.make(word: "allies", headword: "ally", groups: ally) { _ in [] }.groups, groups(("noun", "ˈalʌɪz"), ("verb", "əˈlʌɪz")))
        // The noun may be the front or the metal; only the verb is certain.
        let lead = groups(("verb, noun, adjective", "liːd"), ("noun", "lɛd"))
        XCTAssertEqual(WrittenForm.make(word: "leads", headword: "lead", groups: lead) { _ in [] }.groups, groups(("verb", "liːdz"), ("", "lɛdz")))
        XCTAssertEqual(
            WrittenForm.make(word: "proceeds", headword: "proceeds", groups: groups(("", "ˈprəʊsiːdz"))) { self.groups(("", $0 == "proceed" ? "prəˈsiːd" : "")) },
            WrittenForm(headword: "proceeds", groups: groups(("noun", "ˈprəʊsiːdz"), ("verb", "prəˈsiːdz")), isFormInS: true)
        )
        // Other forms, single readings and plurals that change their last sound stay as they were looked up.
        for (word, headword, readings) in [
            ("confined", "confine", confine), ("confine", "confine", confine), ("mouths", "mouth", groups(("noun", "maʊθ"), ("verb", "maʊð"))),
            ("houses", "house", groups(("noun", "haʊs"), ("verb", "haʊz"))), ("basses", "bass", groups(("noun", "beɪs"), ("noun", "bas"))),
            ("days", "day", groups(("", "deɪ"))), ("does", "do", groups(("verb, noun", "duː"), ("noun", "dəʊ"))),
            ("redoes", "redo", groups(("verb", "ˌriːˈduː"), ("noun", "ˈriːduː"))), ("says", "say", groups(("verb", "seɪ"), ("noun", "seɪ"))),
            ("minutes", "minute", groups(("noun, verb", "ˈmɪnɪt"), ("adjective", "mʌɪˈnjuːt"))),
            ("reads", "read", groups(("verb, noun", "riːd"), ("past tense, past participle read", "red"))),
        ] {
            XCTAssertEqual(
                WrittenForm.make(word: word, headword: headword, groups: readings) { _ in [] },
                WrittenForm(headword: headword, groups: readings), word
            )
        }
    }

    func testEdgeCaseNoDictionaryDataGivesNoCaption() {
        let reading = SentenceSpeech.reading(word: "GlossPop", context: .empty, accent: .british)
        XCTAssertNil(SentenceSpeech.caption(reading))
        XCTAssertNil(SentenceSpeech.caption(nil))
    }

    func testExpectedBehaviourCaptionNamesWordLabelAndTranscription() {
        let reading = TokenReading(word: "record", label: "verb", transcription: "rɪˈkɔːd", printed: "/rɪˈkɔːd/")
        XCTAssertEqual(SentenceSpeech.caption(reading), "record · verb · /rɪˈkɔːd/")
    }

    func testEdgeCasePrintedFallsBackWhenTheAccentIsMissing() {
        XCTAssertEqual(SentenceSpeech.printed(Groups.present[0], accent: .british), "/ˈpreznt/")
        XCTAssertEqual(SentenceSpeech.printed(Groups.read[1], accent: .american), "/red/")
    }

    // MARK: Highlight

    func testExpectedBehaviourPassageRangeHighlightsTheSpokenWord() throws {
        let text = "Please record the meeting."
        let side = try side(text)
        let range = try XCTUnwrap(text.range(of: "meeting"))
        let state = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .source), range: range)
        XCTAssertEqual(SentenceSpeech.highlightedRun(state: state, cardID: card, side: side, passageText: side.text), try run("meeting", in: side))

        let noRange = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .source), range: nil)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: noRange, cardID: card, side: side, passageText: side.text))
        let otherSide = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .translation), range: range)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: otherSide, cardID: card, side: side, passageText: side.text))
        let otherCard = SpeechState<CardSpeechID>.speaking(id: .passage(card: UUID(), side: .source), range: range)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: otherCard, cardID: card, side: side, passageText: side.text))
        XCTAssertNil(SentenceSpeech.highlightedRun(state: .idle, cardID: card, side: side, passageText: side.text))
    }

    func testExpectedBehaviourATappedWordIsHighlightedWhileItSpeaks() throws {
        let side = try side("Please record the meeting.")
        let index = try run("record", in: side)
        let state = SpeechState<CardSpeechID>.speaking(id: .token(card: card, word: index), range: nil)
        XCTAssertEqual(SentenceSpeech.highlightedRun(state: state, cardID: card, side: side, passageText: side.text), index)
        let reading = SpeechState<CardSpeechID>.speaking(id: .reading(card: card, group: 0, accent: nil), range: nil)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: reading, cardID: card, side: side, passageText: side.text))
    }

    // MARK: Staleness

    func testEdgeCaseTapResultsForAnotherCardOrTextAreDropped() throws {
        let side = try side("Please record the meeting.")
        XCTAssertTrue(SentenceSpeech.acceptsTap(cardID: card, text: side.text, currentCardID: card, current: side))
        XCTAssertFalse(SentenceSpeech.acceptsTap(cardID: card, text: side.text, currentCardID: UUID(), current: side))
        XCTAssertFalse(SentenceSpeech.acceptsTap(cardID: card, text: side.text, currentCardID: nil, current: side))
        XCTAssertFalse(SentenceSpeech.acceptsTap(cardID: card, text: "Other text.", currentCardID: card, current: side))
        XCTAssertFalse(SentenceSpeech.acceptsTap(cardID: card, text: side.text, currentCardID: card, current: nil))
    }

    // MARK: Card model

    @MainActor
    func testExpectedBehaviourPanelModelTokenisesTheForeignSideWithAVoice() async {
        let speech = CardSpeechTestSupport.controller()
        let model = CardSpeechTestSupport.model()
        model.speech = speech
        model.beginCard(context: PanelRequestContext(
            cardID: card, source: "Call it a day.", kind: .sentence, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        model.finishedTranslation = "今天到此为止。"
        XCTAssertNil(model.tokenisedSide, "no voice known yet")
        await speech.loadVoices().value
        XCTAssertEqual(model.tokenisedSide?.text, "Call it a day.")
        XCTAssertEqual(model.tokenisedSide?.text, model.passageRequest?.text, "ranges of the passage index the runs")

        model.wordCaption = "day · /deɪ/"
        model.beginCard(context: nil)
        XCTAssertNil(model.wordCaption)
        XCTAssertNil(model.tokenisedSide)
    }

    // MARK: Representation

    func testEdgeCaseCanonicallyEqualStringsDoNotShareRuns() throws {
        let composed = "Caf\u{E9} au lait, please."
        let decomposed = "Cafe\u{301} au lait, please."
        XCTAssertEqual(composed, decomposed, "Swift calls them equal")
        XCTAssertFalse(SentenceSpeech.sameRepresentation(composed, decomposed))

        var cache = SentenceRunsCache()
        var computed = 0
        let compute: (String, String) -> [SentenceRun]? = { text, language in
            computed += 1
            return SentenceTokens.runs(of: text, language: language)
        }
        _ = try XCTUnwrap(cache.runs(of: composed, language: "en", compute: compute))
        _ = cache.runs(of: composed, language: "en", compute: compute)
        XCTAssertEqual(computed, 1, "the same representation is a hit")
        let second = try XCTUnwrap(cache.runs(of: decomposed, language: "en", compute: compute))
        XCTAssertEqual(computed, 2, "another representation is tokenised again")
        // The new runs index the decomposed string itself.
        for run in second { XCTAssertTrue(SentenceSpeech.sameRepresentation(String(decomposed[run.range]), run.text)) }

        cache.clear()
        _ = cache.runs(of: composed, language: "en", compute: compute)
        XCTAssertEqual(computed, 3, "a cleared cache tokenises again")
    }

    func testEdgeCaseRangesFromAnotherRepresentationAreNotUsed() throws {
        let composed = "Caf\u{E9} au lait, please."
        let decomposed = "Cafe\u{301} au lait, please."
        let side = try side(composed)
        let range = try XCTUnwrap(decomposed.range(of: "lait"))
        let state = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .source), range: range)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: state, cardID: card, side: side, passageText: decomposed))
        XCTAssertNil(SentenceSpeech.highlightedRun(state: state, cardID: card, side: side, passageText: nil))
        XCTAssertFalse(SentenceSpeech.acceptsTap(cardID: card, text: decomposed, currentCardID: card, current: side))
        XCTAssertTrue(SentenceSpeech.acceptsTap(cardID: card, text: composed, currentCardID: card, current: side))
    }

    // MARK: Right to left

    func testEdgeCaseRightToLeftTextStaysPlain() {
        XCTAssertTrue(SentenceSpeech.isRightToLeft("ar"))
        XCTAssertTrue(SentenceSpeech.isRightToLeft("he"))
        XCTAssertFalse(SentenceSpeech.isRightToLeft("en"))
        XCTAssertFalse(SentenceSpeech.isRightToLeft("zh-Hans"))
        for language in ["ar", "he", "fa"] {
            XCTAssertNil(tokenised(choice: .init(side: .source, language: language)), language)
            XCTAssertNil(tokenised(choice: .init(side: .translation, language: language), finished: "نص"), language)
        }
        // The footer speaker still reads such a side.
        let request = PassageSpeechPolicy.request(
            cardID: card, choice: .init(side: .source, language: "ar"), source: "مرحبا بالعالم", finishedTranslation: nil
        )
        XCTAssertEqual(request?.language, "ar")
    }

    // MARK: Started passage snapshot

    func testExpectedBehaviourTheStartedPassageTextIsKept() {
        let passage = CardSpeechRequest(id: .passage(card: card, side: .translation), text: "Old text.", language: "en")
        XCTAssertEqual(SentenceSpeech.startedPassageText(after: passage, isSpeaking: true, previous: nil), "Old text.")
        // Stopping keeps the snapshot; nothing speaks, so it highlights nothing.
        XCTAssertEqual(SentenceSpeech.startedPassageText(after: passage, isSpeaking: false, previous: "Old text."), "Old text.")
        let reading = CardSpeechRequest(id: .reading(card: card, group: 0, accent: .british), text: "old", language: "en")
        XCTAssertNil(SentenceSpeech.startedPassageText(after: reading, isSpeaking: true, previous: "Old text."))
    }

    func testEdgeCaseAReplacedTranslationIsNotHighlightedWithTheOldUtterance() throws {
        let old = "The plain translation, read first."
        let new = "The analysed translation, which replaced it."
        let side = try side(new, "en", .translation)
        // A range the old utterance reports, which also happens to be valid in the new text.
        let range = try XCTUnwrap(old.range(of: "translation"))
        let state = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .translation), range: range)
        XCTAssertNil(SentenceSpeech.highlightedRun(state: state, cardID: card, side: side, passageText: old))
        let current = try XCTUnwrap(new.range(of: "translation"))
        let fresh = SpeechState<CardSpeechID>.speaking(id: .passage(card: card, side: .translation), range: current)
        XCTAssertEqual(SentenceSpeech.highlightedRun(state: fresh, cardID: card, side: side, passageText: new),
                       try run("translation", in: side))
    }
}
