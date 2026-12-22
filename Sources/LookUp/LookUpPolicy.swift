import Foundation

/// Decides how typed text is looked up, kept free of UI state so it can be tested directly.
enum LookUpPolicy {
    struct Route: Equatable {
        let kind: InputKind
        /// Ask for several ways to say the sentence instead of analysing its grammar: the reader wrote it
        /// in their own language, so they need the other language rather than an explanation of theirs.
        let asksForWordings: Bool
    }

    /// The text to look up (`SelectionText.prepared`), or nil when there is nothing to look up.
    static func query(_ text: String) -> String? {
        let prepared = SelectionText.prepared(text)
        return prepared.isEmpty ? nil : prepared
    }

    /// Whether `source` is the reader's own language, given here as `first`, so that the answer is in the
    /// other one (`TargetLanguage.ownAndOther`).
    static func isOwnLanguage(_ source: Locale.Language, first: String, second: String) -> Bool {
        let firstLanguage = Locale.Language(identifier: first)
        let secondLanguage = Locale.Language(identifier: second)
        guard !TargetLanguage.sameLanguage(firstLanguage, secondLanguage) else { return false }
        return TargetLanguage.sameLanguage(
            TargetLanguage.resolve(source: source, first: first, second: second), secondLanguage
        ) && !TargetLanguage.sameLanguage(source, secondLanguage)
    }

    /// A short phrase in the reader's own language that the system dictionary does not have ("请勿停车")
    /// is something to express, not a dictionary entry. Several sentences are translated as a passage.
    static func route(
        kind: InputKind, text: String, isOwnLanguage: Bool, isInSystemDictionary: () -> Bool
    ) -> Route {
        guard isOwnLanguage, kind != .word else { return Route(kind: kind, asksForWordings: false) }
        if kind == .phrase, isInSystemDictionary() { return Route(kind: .phrase, asksForWordings: false) }
        return Route(kind: .sentence, asksForWordings: !InputClassifier.isMultiSentence(text))
    }

    /// The model's wordings without blanks, repeats or the translation already shown above them.
    static func wordings(_ wordings: [Wording], besides translation: String) -> [Wording] {
        func key(_ text: String) -> String {
            text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        }
        var seen: Set<String> = ["", key(translation)]
        return wordings.filter { seen.insert(key($0.text)).inserted }
    }
}
