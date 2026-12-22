import AppKit
import NaturalLanguage

struct LookUpSuggestion: Equatable, Identifiable {
    enum Kind: Equatable { case completion, correction, recent }
    let text: String
    let kind: Kind
    var id: String { text }
}

/// Where completions come from; injected so tests use neither this Mac's dictionaries nor its spelling checkers.
@MainActor
protocol LookUpSuggestionSource: AnyObject {
    /// Words starting with `prefix`, the commonest first.
    func completions(of prefix: String, language: String) -> [String]
    /// Likely spellings of `word`; nil when it is spelt correctly, empty without a checker or an idea.
    func corrections(of word: String, language: String) -> [String]?
    /// Dictionary headwords and phrases starting with `prefix`, in any script.
    func headwords(startingWith prefix: String) -> [String]
    /// The word `form` is a regular inflection of ("helps", "helping" → "help"); nil for any other word.
    func baseForm(of form: String, language: String) -> String?
}

extension LookUpSuggestionSource {
    func baseForm(of form: String, language: String) -> String? { nil }
}

/// The system's spelling checkers and dictionaries, all offline. Like `SystemSpellingService`, it never
/// changes the checker's language or learned words.
@MainActor
final class SystemSuggestionSource: LookUpSuggestionSource {
    private let checker = NSSpellChecker.shared
    private let documentTag = NSSpellChecker.uniqueSpellDocumentTag()
    private let tagger = NLTagger(tagSchemes: [.lemma])

    func completions(of prefix: String, language: String) -> [String] {
        guard hasChecker(for: language) else { return [] }
        return checker.completions(forPartialWordRange: NSRange(location: 0, length: prefix.utf16.count), in: prefix,
                                   language: language, inSpellDocumentWithTag: documentTag) ?? []
    }

    func corrections(of word: String, language: String) -> [String]? {
        guard hasChecker(for: language) else { return [] }
        var guesses: [String] = []
        for variant in variants(of: language) {
            let misspelt = checker.checkSpelling(of: word, startingAt: 0, language: variant, wrap: false,
                                                 inSpellDocumentWithTag: documentTag, wordCount: nil)
            guard misspelt.location != NSNotFound else { return nil }
            guesses += checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word,
                                       language: variant, inSpellDocumentWithTag: documentTag) ?? []
        }
        return guesses
    }

    /// "en" is the American checker. The British one comes first, so that "jewllery" is "jewellery" before it is
    /// "jewelry"; a word that is right in either is right.
    private func variants(of language: String) -> [String] {
        language == "en" && checker.availableLanguages.contains("en_GB") ? ["en_GB", language] : [language]
    }

    func baseForm(of form: String, language: String) -> String? {
        guard language == "en" else { return nil }
        tagger.string = form
        tagger.setLanguage(.english, range: form.startIndex..<form.endIndex)
        guard let base = tagger.tag(at: form.startIndex, unit: .word, scheme: .lemma).0?.rawValue,
              LookUpSuggestions.isRegularInflection(form, of: base) else { return nil }
        // "Goods" and "sometimes" look like a plural, but have an entry of their own.
        if form.lowercased().hasSuffix("s") {
            guard let entry = SystemDictionary.lookup(form), entry.headword.caseInsensitiveCompare(form) != .orderedSame else { return nil }
        }
        return base
    }

    func headwords(startingWith prefix: String) -> [String] {
        DictionaryRecords.shared?.headwords(startingWith: prefix, limit: 40) ?? []
    }

    private func hasChecker(for language: String) -> Bool {
        !SpellingEvidence.checkerLanguages(for: language, in: checker.availableLanguages).isEmpty
    }
}

@MainActor
enum LookUpSuggestions {
    static let limit = 8
    /// Longer text is a sentence being written, where completions would only get in the way.
    private static let maxQueryLength = 30
    private static let maxRecentLength = 80

    /// Completions for a word being typed, and its likely spellings when nothing completes it.
    static func suggestions(
        for text: String, languages: [String], source: any LookUpSuggestionSource
    ) -> [LookUpSuggestion] {
        guard let query = LookUpPolicy.query(text), query.count <= maxQueryLength,
              !query.contains(where: \.isNewline) else { return [] }
        let isLatin = InputClassifier.isLatinScript(query)
        guard !isLatin || query.count >= 2 else { return [] }   // one letter completes to half the dictionary
        let isSingleWord = !query.contains(where: \.isWhitespace)

        var completions: [String] = []
        if isLatin, isSingleWord {
            completions = languages.flatMap { language in
                foldingInflections(
                    source.completions(of: query, language: language)
                        .filter { !$0.contains("'") && !$0.contains("\u{2019}") },   // possessives are not entries
                    of: query, baseForm: { source.baseForm(of: $0, language: language) }
                )
            }
        }
        var headwords = source.headwords(startingWith: query)
        // The dictionary files Chinese by pronunciation; short compounds are the likelier ones.
        if !isLatin { headwords = headwords.enumerated().sorted { ($0.element.count, $0.offset) < ($1.element.count, $1.offset) }.map(\.element) }
        // Keep room for phrases ("give up"), which the spelling checkers do not know.
        let completed = unique(Array(completions.prefix(limit - 2)) + headwords + completions, besides: query)
            .filter { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil }
        if !completed.isEmpty {
            return completed.prefix(limit).map { LookUpSuggestion(text: $0, kind: .completion) }
        }
        return corrections(of: query, languages: languages, source: source)
            .map { LookUpSuggestion(text: $0, kind: .correction) }
    }

    /// `words` with each regular inflection given up for its base form, so that "helps", "helping" and "helped" leave
    /// room for other words beside "help". The base form has to be listed itself, or missing beside its plural
    /// ("hells" → "hell"). The forms of the word typed so far stay ("give" → "gives").
    static func foldingInflections(_ words: [String], of query: String, baseForm: (String) -> String?) -> [String] {
        let listed = Set(words.map { $0.lowercased() })
        return unique(words.map { word in
            guard let base = baseForm(word), base.count > query.count, base.lowercased().hasPrefix(query.lowercased()),
                  listed.contains(base.lowercased()) || word.lowercased().hasSuffix("s") else { return word }
            return base
        }, besides: "")
    }

    /// Whether `form` is `base` with a regular -s, -es, -ed or -ing: "carries", "baking" and "stopped", not "gave".
    nonisolated static func isRegularInflection(_ form: String, of base: String) -> Bool {
        let form = form.lowercased(), base = base.lowercased()
        guard let last = base.last else { return false }
        let stem = String(base.dropLast())
        var forms = ["s", "es", "ed", "ing"].map { base + $0 } + ["es", "ed", "ing"].map { base + String(last) + $0 }
        if last == "e" { forms += [stem + "ed", stem + "ing"] }
        if last == "y" { forms += [stem + "ies", stem + "ied"] }
        return forms.contains(form)
    }

    /// Likely spellings of a single Latin word that the spelling checker of every language calls misspelt;
    /// none when one of them accepts it.
    static func corrections(
        of word: String, languages: [String], source: any LookUpSuggestionSource, limit: Int = limit
    ) -> [String] {
        guard InputClassifier.isLatinScript(word), !word.contains(where: \.isWhitespace) else { return [] }
        var corrections: [String] = []
        for language in languages {
            // Right in one of the languages is right, whatever the other checker says.
            guard let found = source.corrections(of: word, language: language) else { return [] }
            corrections += found
        }
        return Array(unique(corrections, besides: word).prefix(limit))
    }

    /// Whether `word` is certainly a word of `language`, whose readers need no other spelling for it. The
    /// recogniser must have next to no doubt ("accomodate" is Italian too, but more often a slip in English), and
    /// the language's checker must accept the word and be one that rejects a wrong one, as some accept anything.
    static func isCertainly(
        _ word: String, in language: String, source: any LookUpSuggestionSource,
        confidence: (String, String) -> Double = recogniserConfidence
    ) -> Bool {
        confidence(word, language) >= 0.95
            && source.corrections(of: word, language: language) == nil
            && source.corrections(of: "qzxvqj", language: language) != nil
    }

    nonisolated static func recogniserConfidence(of word: String, in language: String) -> Double {
        let recogniser = NLLanguageRecognizer()
        recogniser.processString(word)
        return recogniser.languageHypotheses(withMaximum: 5)[NLLanguage(rawValue: language)] ?? 0
    }

    /// What was typed since launch, then the saved history (kept only when the user turned it on).
    static func recents(typed: [String], history: [String]) -> [LookUpSuggestion] {
        unique(typed + history, besides: "")
            .filter { $0.count <= maxRecentLength && !$0.contains(where: \.isNewline) }
            .prefix(limit).map { LookUpSuggestion(text: $0, kind: .recent) }
    }

    /// The same for the window's sidebar, which has room for more and for passages, one line each.
    static func sidebarRecents(typed: [String], history: [String]) -> [LookUpSuggestion] {
        unique(typed + history, besides: "").map { LookUpSuggestion(text: $0, kind: .recent) }
    }

    /// The reader's languages that have words to complete letter by letter.
    static func spellingLanguages(first: String, second: String) -> [String] {
        var languages: [String] = []
        for code in [second, first] {
            guard let language = Locale.Language(identifier: code).languageCode?.identifier,
                  !["zh", "ja", "yue"].contains(language), !languages.contains(language) else { continue }
            languages.append(language)
        }
        return languages
    }

    private static func unique(_ texts: [String], besides query: String) -> [String] {
        var seen: Set<String> = ["", query.lowercased()]
        return texts.filter { seen.insert($0.lowercased()).inserted }
    }
}
