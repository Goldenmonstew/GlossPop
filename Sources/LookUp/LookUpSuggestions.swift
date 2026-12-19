import AppKit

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
}

/// The system's spelling checkers and dictionaries, all offline. Like `SystemSpellingService`, it never
/// changes the checker's language or learned words.
@MainActor
final class SystemSuggestionSource: LookUpSuggestionSource {
    private let checker = NSSpellChecker.shared
    private let documentTag = NSSpellChecker.uniqueSpellDocumentTag()

    func completions(of prefix: String, language: String) -> [String] {
        guard hasChecker(for: language) else { return [] }
        return checker.completions(forPartialWordRange: NSRange(location: 0, length: prefix.utf16.count), in: prefix,
                                   language: language, inSpellDocumentWithTag: documentTag) ?? []
    }

    func corrections(of word: String, language: String) -> [String]? {
        guard hasChecker(for: language) else { return [] }
        let misspelt = checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false,
                                             inSpellDocumentWithTag: documentTag, wordCount: nil)
        guard misspelt.location != NSNotFound else { return nil }
        return checker.guesses(forWordRange: NSRange(location: 0, length: word.utf16.count), in: word,
                               language: language, inSpellDocumentWithTag: documentTag) ?? []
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
            completions = languages.flatMap { source.completions(of: query, language: $0) }
                .filter { !$0.contains("'") && !$0.contains("\u{2019}") }   // possessives are not entries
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
        guard isLatin, isSingleWord else { return [] }
        var corrections: [String] = []
        for language in languages {
            // Right in one of the languages is right, whatever the other checker says.
            guard let found = source.corrections(of: query, language: language) else { return [] }
            corrections += found
        }
        return unique(corrections, besides: query).prefix(limit)
            .map { LookUpSuggestion(text: $0, kind: .correction) }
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
