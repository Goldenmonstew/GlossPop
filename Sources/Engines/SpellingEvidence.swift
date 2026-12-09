import AppKit

/// The spelling checkers `SpellingEvidence` asks; injected so tests use none of this Mac's.
@MainActor
protocol SpellingService: AnyObject {
    /// The installed checkers, as `NSSpellChecker.availableLanguages` names them ("en_GB", "pt_BR", "nb").
    var availableLanguages: [String] { get }
    /// Whether the checker of `language` finds nothing misspelt in `word`.
    func accepts(_ word: String, language: String) -> Bool
    /// Whether the user taught the checkers `word`, which every language then accepts.
    func hasLearned(_ word: String) -> Bool
}

/// `NSSpellChecker`, asked without changing it: it never sets the checker's language and never learns or
/// ignores a word, so neither the user's spelling settings nor their learned words change.
@MainActor
final class SystemSpellingService: SpellingService {
    private let checker = NSSpellChecker.shared
    private let documentTag = NSSpellChecker.uniqueSpellDocumentTag()

    var availableLanguages: [String] { checker.availableLanguages }

    func accepts(_ word: String, language: String) -> Bool {
        checker.checkSpelling(
            of: word, startingAt: 0, language: language, wrap: false,
            inSpellDocumentWithTag: documentTag, wordCount: nil
        ).location == NSNotFound
    }

    func hasLearned(_ word: String) -> Bool { checker.hasLearnedWord(word) }
}

/// Whether the spelling checkers of a language know a selection: evidence that a selection the recogniser
/// gave to that language is written in it. Several installed checkers accept any string (on macOS 27.2: cs,
/// fi, hu, id, nb, pl, ro and others), so a checker counts only once it has rejected letter strings that are
/// words in no language.
@MainActor
final class SpellingEvidence {
    /// Letter strings that no working checker accepts.
    static let controlWords = ["qzxvbnmwk", "blorptastic"]

    private let service: any SpellingService
    private var working: [String: Bool] = [:]

    init(service: any SpellingService) {
        self.service = service
    }

    /// Whether a working checker of `language` (a recogniser code: "pt" asks pt_BR and pt_PT, "en" every
    /// English checker) knows every word of `text`; nil when the language has no working checker, `text`
    /// has no word, or every unlearned word is accepted while at least one word was taught to the checkers.
    ///
    /// A word is known when its lower-case form (or its checker-locale lower-case form, such as Turkish
    /// "Izgara" → "ızgara") is accepted: most names on the shared list are accepted only as written
    /// ("Merriam"), so checking lower case keeps them from confirming the guess. As a known limit, a few
    /// names pass in lower case through a checker's compounding or suffix rules (Dutch "meera", Danish
    /// "superdrug", Turkish "diya"), and with `nounsAsWritten` the German checker also accepts shared-list
    /// names as written ("Deshpande", "Itzel"), so such names keep a confident Dutch, Danish, Turkish or
    /// German guess. German capitalises its nouns ("Zimmer"; "zimmer" is misspelt) and omits open compounds
    /// ("Gulaschsuppe"), so with `nounsAsWritten` a German checker also counts a capitalised word it accepts
    /// as written or splits into accepted compound parts. A word the user taught the checkers gives no
    /// evidence: every checker accepts it, and it shows that the user writes it, not which language it
    /// belongs to.
    func knowsEveryWord(of text: String, in language: String, nounsAsWritten: Bool) -> Bool? {
        let words = EnglishLoanwordPolicy.words(in: text)
        guard !words.isEmpty else { return nil }
        let checkers = Self.checkerLanguages(for: language, in: service.availableLanguages).filter(isWorking)
        guard !checkers.isEmpty else { return nil }
        let unlearned = words.filter { !service.hasLearned($0) && !service.hasLearned($0.lowercased()) }
        let asWritten = nounsAsWritten && language.lowercased() == "de"
        if !unlearned.isEmpty {
            let known = checkers.contains { checker in
                let locale = Locale(identifier: checker)
                return unlearned.allSatisfy { word in
                    acceptsLowerCased(word, checker: checker, locale: locale)
                        || (asWritten && word.first?.isUppercase == true
                            && (service.accepts(word, language: checker) || isCompound(word, checker: checker)))
                }
            }
            if !known { return false }
        }
        return unlearned.count == words.count ? true : nil
    }

    /// Whether a working checker of `language` accepts `word` exactly as given ("usw."); nil when the
    /// language has none.
    func acceptsAsGiven(_ word: String, in language: String) -> Bool? {
        let checkers = Self.checkerLanguages(for: language, in: service.availableLanguages).filter(isWorking)
        guard !checkers.isEmpty else { return nil }
        return checkers.contains { service.accepts(word, language: $0) }
    }

    /// The installed checkers for a recogniser code: those with the same language code ("pt" → "pt_BR",
    /// "pt_PT"; "nb" → "nb").
    nonisolated static func checkerLanguages(for language: String, in available: [String]) -> [String] {
        let code = language.lowercased()
        return available.filter { checker in
            checker.split(whereSeparator: { $0 == "_" || $0 == "-" }).first.map { $0.lowercased() } == code
        }
    }

    /// Whether `checker` accepts `word` in default lower case or, when it differs, in `locale`'s lower case
    /// (Turkish "Izgara" → "ızgara", while keeping "Iskender" → "iskender").
    private func acceptsLowerCased(_ word: String, checker: String, locale: Locale) -> Bool {
        let lower = word.lowercased()
        if service.accepts(lower, language: checker) { return true }
        let localised = word.lowercased(with: locale)
        return localised != lower && service.accepts(localised, language: checker)
    }

    /// A German compound the checker does not list: two parts of at least three letters it accepts, the
    /// second as a capitalised noun, with an optional linking element ("Gulasch|suppe", "Wagenstand|s|anzeiger").
    private func isCompound(_ word: String, checker: String) -> Bool {
        let letters = Array(word)
        // German writes a compound with one initial capital ("CodeBase" is a brand); the length cap keeps the
        // split, one checker call per position, short on the hotkey path.
        guard (6...48).contains(letters.count), letters.dropFirst().allSatisfy(\.isLowercase) else { return false }
        for split in 3...(letters.count - 3) {
            let head = String(letters[..<split]), tail = String(letters[split...])
            let noun = tail.prefix(1).uppercased() + tail.dropFirst()
            guard service.accepts(noun, language: checker) else { continue }
            for link in ["", "s", "es", "n", "en", "e", "er"] where head.count - link.count >= 3 && head.hasSuffix(link) {
                let stem = String(head.dropLast(link.count))
                if service.accepts(stem, language: checker) || service.accepts(stem.lowercased(), language: checker) { return true }
            }
        }
        return false
    }

    /// Whether the checker of `language` rejects the control words; asked once per checker.
    private func isWorking(_ language: String) -> Bool {
        if let known = working[language] { return known }
        let result = !Self.controlWords.contains { service.accepts($0, language: language) }
        working[language] = result
        return result
    }
}
