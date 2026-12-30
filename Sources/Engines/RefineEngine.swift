import Foundation

// Translation engines yield cumulative snapshots for the result card and can run off the main actor.
// An empty draft requests a direct translation. A non-empty draft requests a revision.
protocol RefineEngine: Sendable {
    var label: String { get }                       // Engine name shown in the result card.
    var provenance: String { get }                  // Indicates where the text is processed.
    func isAvailable() async -> Bool
    func refine(source: String, draft: String, targetCode: String) -> AsyncThrowingStream<String, Error>
}

// Shared prompts for plain-text translation and draft revision.
enum RefinePrompt {
    static let maxSourceChars = 4000 // cap so a whole-page selection can't blow context / cost / privacy

    /// True when the prompts send only the first `maxSourceChars` characters of `source`.
    static func exceedsSourceLimit(_ source: String) -> Bool { source.count > maxSourceChars }

    // The last sentence is for texts that mention bold, a link or a table: without it some models set those words
    // in Markdown, notice, and go on to argue with themselves and translate again, all of it on the card.
    private static let translationSystem = """
    You are a professional translator. Translate the source text accurately, naturally, and idiomatically \
    into the target language. Output ONLY the translation — no notes, no quotes, no labels. The source is \
    plain text, and so is your reply: add no Markdown or other formatting that the source does not have.
    """

    private static let revisionSystem = """
    You are a professional translator. Improve the draft translation so it is accurate, natural, and \
    idiomatic in the target language. Output ONLY the improved translation — no notes, no quotes, no labels.
    """

    static func system(draft: String) -> String {
        draft.isEmpty ? translationSystem : revisionSystem
    }

    static func user(source rawSource: String, draft rawDraft: String, targetCode: String) -> String {
        let source = String(rawSource.prefix(maxSourceChars))
        let draft = String(rawDraft.prefix(maxSourceChars))
        // Empty draft → translate directly (the normal path); non-empty draft → improve it.
        if draft.isEmpty {
            return """
            Translate the following text into \(targetCode). Output ONLY the translation.

            \(source)
            """
        }
        return """
        Target language: \(targetCode)

        Source:
        \(source)

        Draft translation:
        \(draft)

        Improved translation:
        """
    }

    /// Chat messages: a user-supplied custom prompt (with $text / $target substituted) if provided,
    /// else the built-in translation prompt.
    static func messages(source: String, draft: String, targetCode: String,
                         customSystem: String, customUser: String) -> [[String: String]] {
        // Blank-aware: a whitespace-only custom prompt must fall back to the built-in one.
        let ws = CharacterSet.whitespacesAndNewlines
        let sysBlank = customSystem.trimmingCharacters(in: ws).isEmpty
        let usrBlank = customUser.trimmingCharacters(in: ws).isEmpty
        guard !sysBlank || !usrBlank else {
            return [["role": "system", "content": system(draft: draft)],
                    ["role": "user", "content": user(source: source, draft: draft, targetCode: targetCode)]]
        }
        let cappedSource = String(source.prefix(maxSourceChars))
        func sub(_ t: String) -> String {
            // $target BEFORE $text so a literal "$target" inside the source isn't rewritten.
            let expanded = String(t.prefix(8000))
                .replacingOccurrences(of: "$target", with: targetCode)
                .replacingOccurrences(of: "$text", with: cappedSource)
            return String(expanded.prefix(maxSourceChars + 4000)) // cap the EXPANDED result, not just the template
        }
        var msgs: [[String: String]] = []
        if !sysBlank { msgs.append(["role": "system", "content": sub(customSystem)]) }
        msgs.append(["role": "user", "content": usrBlank ? cappedSource : sub(customUser)])
        return msgs
    }
}
