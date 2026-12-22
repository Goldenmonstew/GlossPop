import Foundation

/// A link to the Cambridge Dictionary website for an English word or phrase. The app only builds the
/// address; the page opens in the user's browser and is never fetched or read by the app.
enum CambridgeDictionaryLink {
    /// A word or phrase card never needs a longer term.
    static let maxTermLength = 100
    /// The classifier's phrase length; longer selections are sentences.
    static let maxPhraseWords = 4

    /// Whether a selection can be an English headword: detected as English, or written only in the ASCII
    /// letters English words and phrases use (`HeadwordReadings.isLatinWord`) whatever other language the
    /// recogniser guessed, because it judges spelling alone ("Merriam" is detected as Portuguese). An ampersand
    /// between letters is part of a name ("AT&T", "B&B").
    static func looksEnglish(_ term: String, sourceLanguage: String) -> Bool {
        let letters = term.replacingOccurrences(of: #"(?<=[A-Za-z])&(?=[A-Za-z])"#, with: " ", options: .regularExpression)
        return HeadwordReadings.isEnglish(sourceLanguage) || HeadwordReadings.isLatinWord(letters)
    }

    /// Whether a selection the classifier made a sentence reads like a phrase: the classifier's phrase rule
    /// without its verb test, so phrasal verbs and idioms ("give up", "call it a day") qualify.
    static func isPhraseLike(_ selection: String) -> Bool {
        let trimmed = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: InputClassifier.sentencePunctuation) == nil else { return false }
        return (1...maxPhraseWords).contains(trimmed.split(whereSeparator: \.isWhitespace).count)
    }

    /// The language English words are translated into for a reader of `first` and `second`; the dictionary
    /// follows it whatever a card's own target is.
    static func readerLanguage(first: String, second: String) -> String {
        TargetLanguage.displayCode(
            TargetLanguage.resolve(source: Locale.Language(identifier: "en"), first: first, second: second)
        )
    }

    /// Cambridge's English–X dictionary for the reader's language, else the English dictionary.
    static func dataset(for readerLanguage: String) -> String {
        let language = Locale.Language(identifier: readerLanguage)
        if TargetLanguage.isChinese(language) {
            let script = Locale.Language(identifier: language.maximalIdentifier).script?.identifier
            return script == "Hant" ? "english-chinese-traditional" : "english-chinese-simplified"
        }
        switch language.languageCode?.identifier {
        case "ja": return "english-japanese"
        case "ko": return "english-korean"
        case "fr": return "english-french"
        case "de": return "english-german"
        case "es": return "english-spanish"
        case "ru": return "english-russian"
        case "pt": return "english-portuguese"
        case "it": return "english-italian"
        default: return "english"
        }
    }

    /// The site's search page for `term` in the reader's dictionary, which goes straight to the entry when
    /// there is one; nil for an empty or overlong term.
    static func url(term: String, readerLanguage: String) -> URL? {
        guard let term = self.term(term),
              let query = term.addingPercentEncoding(withAllowedCharacters: unreserved) else { return nil }
        let dataset = dataset(for: readerLanguage)
        return URL(string: "https://dictionary.cambridge.org/search/direct/?datasetsearch=\(dataset)&q=\(query)")
    }

    /// The search term: single quotation marks around the whole selection removed, curly apostrophes
    /// straightened, surrounding white space and punctuation other than apostrophes and hyphens removed,
    /// inner white space collapsed; nil when empty or overlong.
    static func term(_ text: String) -> String? {
        // Single quotation marks stay at the edges at first, so that a pair around the whole selection,
        // which quotes it (‘give up’, (‘give up’), 'give up',), can be told from an apostrophe at one edge
        // only, which belongs to the word (students’, ’tis) and stays.
        let outer = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'-\u{2018}\u{2019}")))
        var text = text.trimmingCharacters(in: outer)
        while text.count >= 2,
              text.hasPrefix("\u{2018}") && text.hasSuffix("\u{2019}") || text.hasPrefix("'") && text.hasSuffix("'") {
            text = String(text.dropFirst().dropLast()).trimmingCharacters(in: outer)
        }
        let edges = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'-")))
        var straight = text.replacingOccurrences(of: "\u{2019}", with: "'").trimmingCharacters(in: edges)
        // Mixed marks ('give up’) only form a pair once straightened; removing it as well means a term comes
        // out unchanged when normalised again.
        while straight.count >= 2, straight.hasPrefix("'") && straight.hasSuffix("'") {
            straight = String(straight.dropFirst().dropLast()).trimmingCharacters(in: edges)
        }
        let term = straight.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !term.isEmpty, term.count <= maxTermLength else { return nil }
        return term
    }

    /// RFC 3986 unreserved characters, ASCII only, so "+", "&" and spaces are encoded and the query value
    /// cannot be misread.
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
}
