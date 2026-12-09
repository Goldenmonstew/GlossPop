import Foundation

/// Reviews the language of a word or short phrase in Latin letters that the recogniser gave to a third
/// language, neither of the reader's two, when English is one of them. Loanwords, dishes, drinks, places,
/// brands and personal names met in English text are spelled like words of the language they come from, and
/// the recogniser judges spelling alone: "paella" went to Catalan, "biryani" to Turkish, "Merriam" to
/// Portuguese and "Salah" to Indonesian, so the card translated them into the reader's first language and
/// read them with that language's voice, or with none. The card never sees the text around a selection, so
/// the guess is checked against what the Mac knows about the selection itself: the system dictionary's
/// English transcriptions and the spelling checkers.
///
/// On the 1,308 labelled words, phrases and sentences behind `InputClassifier.userLanguagePrior` (macOS 27.2,
/// a reader of English and Chinese) this raised correct detections from 1,200 to 1,213: 21 fixed, and 8 now
/// English that the labels give to another language, 7 of them headwords of English dictionaries as well
/// ("travail", "Zimmer", "piccolo"). On 147 loanwords and foreign names that accept either reading, 132 → 138.
enum EnglishLoanwordPolicy {
    enum Outcome: Equatable, Sendable {
        /// The recogniser's guess stands.
        case keptGuess
        /// The system dictionary lists the selection itself with an English transcription, or, for a regular
        /// plural, its singular as a labelled English headword ("burritos", "crêpes").
        case englishByDictionary
        /// No entry for the selection itself, and nothing confirms the guess: every word is capitalised (a
        /// name, brand or acronym), the guessed language's spelling checker rejects it, or the dictionary
        /// lists it in English under a near form ("fajitas" for "fajita").
        case englishBySpelling
    }

    /// What the Mac knows about one selection, gathered by `review` and injected in tests.
    struct Evidence: Sendable {
        /// The system dictionary entry for the selection's `term`; nil when there is none.
        var entry: SystemDictionary.Entry?
        /// Whether the working spelling checkers of the guessed language know every word
        /// (`SpellingEvidence.knowsEveryWord(of:in:nounsAsWritten:)`); nil when that language has none.
        var guessKnown: Bool?
        /// Whether the reader's other language, the one besides English, has a working spelling checker that
        /// knows every word in lower case while no English checker does.
        var readerLanguageKnown: Bool = false
    }

    /// How a dictionary headword stands to a selection.
    enum HeadwordRelation: Equatable, Sendable {
        /// The selection itself: equal under `SystemDictionary.phraseNorm`, or one entry of a variant list
        /// ("crêpe, crepe").
        case same
        /// Another form the lookup returns for it ("fajitas" for "fajita", "peri-peri" for "piri-piri").
        case nearForm
        /// Not the selection's word: a prefix ("uber-" for "über") or, for a selection in lower case, a
        /// proper name ("Oder" for "oder").
        case unrelated
    }

    /// The classification the card uses: English, confidently, when the review finds the selection English,
    /// else `classified` itself. Evaluates `spelling` and gathers evidence only for a selection
    /// `guessToReview` picks; `lookUp` is `SystemDictionary.lookup` outside tests.
    @MainActor
    static func review(
        _ classified: ClassifiedInput, selection: String, kind: InputKind, first: String, second: String,
        spelling makeSpelling: @autoclosure () -> SpellingEvidence, lookUp: (String) -> SystemDictionary.Entry?
    ) -> ClassifiedInput {
        guard let guess = guessToReview(classified, text: selection, kind: kind, first: first, second: second) else {
            return classified
        }
        let spelling = makeSpelling()
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let term = term(of: trimmed)
        let readerLanguageKnown = otherReaderLanguage(first: first, second: second).map { other in
            spelling.knowsEveryWord(of: term, in: other, nounsAsWritten: false) == true
                && spelling.knowsEveryWord(of: term, in: "en", nounsAsWritten: false) != true
        } ?? false
        let evidence = Evidence(
            entry: lookUp(term) ?? (term == trimmed ? nil : lookUp(trimmed)),
            guessKnown: guessKnown(term: term, trimmed: trimmed, guess: guess, spelling: spelling),
            readerLanguageKnown: readerLanguageKnown
        )
        return reviewed(classified, outcome: outcome(for: classified, term: term, evidence: evidence))
    }

    /// `SpellingEvidence.knowsEveryWord` for the guess; an abbreviation whose dot was trimmed ("usw.") is asked
    /// again with it.
    @MainActor
    static func guessKnown(term: String, trimmed: String, guess: String, spelling: SpellingEvidence) -> Bool? {
        let known = spelling.knowsEveryWord(of: term, in: guess, nounsAsWritten: true)
        guard known == false, trimmed.hasSuffix("."), !term.contains(" "), trimmed.hasPrefix(term) else { return known }
        // Lower case, as for every word: a capitalised name is accepted as written, dot or not ("Merriam.").
        return spelling.acceptsAsGiven(term.lowercased() + ".", in: guess) == true ? true : known
    }

    /// The recogniser's code of the language to review ("pt", "ca"), or nil when the selection is not
    /// reviewed: the card is a sentence, the selection has a letter outside the Latin script, English is not
    /// one of the reader's languages, or the recogniser found no language or one of the reader's. Confident
    /// and unconfident guesses are both reviewed.
    static func guessToReview(
        _ classified: ClassifiedInput, text: String, kind: InputKind, first: String, second: String
    ) -> String? {
        guard kind == .word || kind == .phrase,
              InputClassifier.isLatinScript(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        let readers = readerLanguages(first: first, second: second)
        guard readers.contains("en"),
              let guess = classified.source.languageCode?.identifier.lowercased(),
              guess != "und", !readers.contains(guess) else { return nil }
        return guess
    }

    /// The outcome for a reviewed selection, from its `term` and the evidence gathered for it.
    ///
    /// A confident guess whose language's spelling checker knows every word stands, and so does a selection
    /// the reader's other language claims: "bonjour", "gracias" and "Rioja" are in English dictionaries too,
    /// and without the text around it the selection may be French or Spanish. Neither stands against a
    /// bilingual dictionary that lists the selection, or its singular for a lower-case regular plural
    /// ("burritos" for "burrito"), as one of its English headwords (its transcription carries a BrE or AmE
    /// label): "croissant", "cappuccino", "résumé". Otherwise an English transcription of the selection
    /// itself makes it English. Without one, a selection with no letters outside ASCII is English when
    /// nothing confirms the guess and it is a name, brand or acronym (every word capitalised, allowing
    /// lower-case particles such as "van" or "al" inside a name), when the guessed language's working checker
    /// rejects it, or when the dictionary lists a near form of it in English. A selection in lower case that
    /// no working checker can judge keeps its guess ("terima kasih", "talo"), as does any selection with
    /// letters outside ASCII ("Hernández", "Côte").
    static func outcome(for classified: ClassifiedInput, term: String, evidence: Evidence) -> Outcome {
        let relation = evidence.entry.flatMap { entry -> HeadwordRelation? in
            entry.pronunciations.isEmpty ? nil : headwordRelation(entry.headword, to: term)
        }
        let isEnglishHeadword = (relation == .same
            || (relation == .nearForm && isRegularPlural(term, of: evidence.entry?.headword ?? "")))
            && evidence.entry?.pronunciations.contains { $0.variants.contains { $0.accent != nil } } == true
        if classified.confident, evidence.guessKnown == true, !isEnglishHeadword { return .keptGuess }
        if evidence.readerLanguageKnown, !isEnglishHeadword { return .keptGuess }
        if relation == .same || isEnglishHeadword { return .englishByDictionary }
        guard !term.unicodeScalars.contains(where: { $0.properties.isAlphabetic && !$0.isASCII }) else { return .keptGuess }
        if isEveryWordCapitalised(term) || evidence.guessKnown == false || relation == .nearForm {
            return .englishBySpelling
        }
        return .keptGuess
    }

    /// `classified` after `outcome`: English for both English outcomes, confidently, so the card reads and
    /// translates it as English and the instant translator assumes English rather than detecting the guess
    /// again.
    static func reviewed(_ classified: ClassifiedInput, outcome: Outcome) -> ClassifiedInput {
        guard outcome != .keptGuess else { return classified }
        // "en" exactly, never a regional code: `sourceCode` is part of the vocabulary entry key.
        return ClassifiedInput(
            kind: classified.kind, source: Locale.Language(identifier: "en"), sourceCode: "en", confident: true
        )
    }

    /// Default-ignorable format characters removed before matching or spell-checking (soft hyphen, zero-width
    /// spaces/joiners, word joiner and byte-order mark).
    private static let ignorableFormatScalars: Set<UInt32> = [0x00AD, 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF]

    /// A selection as the review judges it: compatibility-normalised (NFKC, folding full-width letters and
    /// composing combining marks), stripped of default-ignorable format characters, with white-space runs
    /// collapsed to single spaces and edge white space and punctuation trimmed, so "paella.", "(Merriam)",
    /// "ｐａｅｌｌａ" and soft-hyphenated "paella" become "paella" and "Merriam".
    static func term(of selection: String) -> String {
        let scalars = String.UnicodeScalarView(
            selection.precomposedStringWithCompatibilityMapping.unicodeScalars.lazy.filter {
                !ignorableFormatScalars.contains($0.value)
            }
        )
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    /// A lower-case term that is a one-word lower-case headword, or one form of a variant list ("crêpe,
    /// crepe"), plus a regular English plural ending ("burritos" for "burrito", "crêpes" for "crêpe").
    /// Capitalised terms are left out: "Morales" is not the plural of "morale".
    static func isRegularPlural(_ term: String, of headword: String) -> Bool {
        let head = headword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term == term.lowercased(), head == head.lowercased() else { return false }
        let t = SystemDictionary.phraseNorm(term)
        return head.components(separatedBy: ", ").contains { form in
            let h = SystemDictionary.phraseNorm(form)
            return !h.isEmpty && !h.contains(" ") && (t == h + "s" || t == h + "es")
        }
    }

    /// How `headword` stands to the selection `term`.
    static func headwordRelation(_ headword: String, to term: String) -> HeadwordRelation {
        let head = headword.trimmingCharacters(in: .whitespacesAndNewlines)
        if head.hasPrefix("-") || head.hasSuffix("-") { return .unrelated }
        if term == term.lowercased(), head.first?.isUppercase == true { return .unrelated }
        let wanted = SystemDictionary.phraseNorm(term)
        // A variant list is written in lower case; a capitalised "Gaudí, Antonio" is a name with a forename.
        let forms = head == head.lowercased() ? [head] + head.components(separatedBy: ", ") : [head]
        return forms.contains { SystemDictionary.phraseNorm($0) == wanted } ? .same : .nearForm
    }

    /// Whether the text looks like a name, a brand or an acronym in English text: the first and last words
    /// start with a capital letter, and every word between them either starts with a capital letter or is a
    /// lower-case name particle ("Virgil van Dijk", "Omar al-Bashir", "AI").
    static func isEveryWordCapitalised(_ text: String) -> Bool {
        let words = Self.words(in: text)
        guard let first = words.first, let last = words.last,
              first.first?.isUppercase == true, last.first?.isUppercase == true else { return false }
        return words.allSatisfy { $0.first?.isUppercase == true || nameParticles.contains($0) }
    }

    /// Lower-case particles inside names ("van", "al", "de"); the first and last word must still be capitalised.
    static let nameParticles: Set<String> = ["al", "bin", "binti", "da", "das", "de", "del", "della", "den", "der",
        "di", "do", "dos", "du", "el", "ibn", "la", "le", "ten", "ter", "van", "von"]

    /// The words of `text`: runs of letters, with the apostrophes inside them.
    static func words(in text: String) -> [String] {
        let separators = CharacterSet.letters.union(CharacterSet(charactersIn: "'\u{2019}")).inverted
        return text.components(separatedBy: separators).filter { $0.contains(where: \.isLetter) }
    }

    /// The reader's language codes as the recogniser reports them ("nb" for "no").
    static func readerLanguages(first: String, second: String) -> Set<String> {
        Set(InputClassifier.recognizerLanguages(for: [first, second]).compactMap {
            Locale.Language(identifier: $0.rawValue).languageCode?.identifier.lowercased()
        })
    }

    /// The reader's language besides English, when one of the two is English and the other is not.
    static func otherReaderLanguage(first: String, second: String) -> String? {
        let languages = readerLanguages(first: first, second: second)
        guard languages.contains("en") else { return nil }
        return languages.subtracting(["en"]).sorted().first
    }
}
