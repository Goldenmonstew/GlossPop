import Foundation

/// Which side of a translation card is read aloud.
enum PassageSide: Hashable, Sendable {
    case source
    case translation
}

/// Identity of everything a result card can read aloud. Every case carries the card it belongs to, so
/// a control on a card that has since been replaced cannot start speech on the current one.
enum CardSpeechID: Hashable, Sendable {
    /// A headword reading. `group` indexes the card's pronunciation groups (0 when there are none);
    /// `accent` is the button's accent, nil for a language without accent buttons.
    case reading(card: UUID, group: Int, accent: EnglishAccent?)
    /// The whole source text or the whole translation.
    case passage(card: UUID, side: PassageSide)
    /// One word of a sentence, by its index among the sentence's words.
    case token(card: UUID, word: Int)

    var cardID: UUID {
        switch self {
        case .reading(let card, _, _), .passage(let card, _), .token(let card, _):
            return card
        }
    }
}

typealias CardSpeechRequest = SpeechRequest<CardSpeechID>

/// Orders speech actions on the card. Every action that starts or stops speech takes a new
/// generation; work that finishes later (a word lookup) may speak only if its generation is still
/// the latest, so it cannot interrupt or restart speech the user has since replaced or stopped.
///
/// A manual action (a button or a word the user pressed) also marks its card, so an auto-play still
/// waiting for that card, for example for the voice list, never fires over it.
struct SpeechActionGeneration: Sendable {
    private(set) var current: UInt64 = 0
    private var manualCardID: UUID?

    /// Starts an action and returns its generation.
    mutating func begin() -> UInt64 {
        current &+= 1
        return current
    }

    /// Starts an action the user took on `card`.
    mutating func beginManual(on card: UUID) -> UInt64 {
        manualCardID = card
        return begin()
    }

    /// Whether the user has started or stopped speech on `card`.
    func hadManualAction(on card: UUID) -> Bool { manualCardID == card }

    /// Supersedes every pending action without starting a new one (stop, dismiss, a new card).
    mutating func invalidate() {
        current &+= 1
    }

    func isCurrent(_ generation: UInt64) -> Bool { generation == current }
}

enum CardSpeechGate {
    /// Whether a request may start speech while `currentCardID` is the card on screen.
    static func allows(_ id: CardSpeechID, currentCardID: UUID?) -> Bool {
        guard let currentCardID else { return false }
        return id.cardID == currentCardID
    }
}

/// What the footer speaker button of a translation card reads.
enum PassageSpeechPolicy {
    struct Choice: Equatable, Sendable {
        let side: PassageSide
        /// Language code of the text on that side.
        let language: String
    }

    /// The foreign side: the source when it is not in the user's first language, otherwise the
    /// translation. nil when the side to read is unknown (an undetected source whose translation is
    /// in the first language, a history card with no languages recorded). "Same language" is the
    /// app's own rule, which keeps Chinese scripts apart: for a Simplified reader a Traditional source
    /// is the foreign side.
    static func choice(sourceLanguage: String, targetLanguage: String, firstLanguage: String) -> Choice? {
        let source = language(sourceLanguage)
        let target = language(targetLanguage)
        guard let first = language(firstLanguage) else { return nil }
        if let source {
            if !TargetLanguage.sameLanguage(source, first) { return Choice(side: .source, language: sourceLanguage) }
            guard target != nil else { return nil }
            return Choice(side: .translation, language: targetLanguage)
        }
        // Undetected source: the translation target says which side the user reads natively.
        guard let target, !TargetLanguage.sameLanguage(target, first) else { return nil }
        return Choice(side: .translation, language: targetLanguage)
    }

    /// The request for the footer button, or nil when the chosen side has nothing to read yet.
    /// `finishedTranslation` is nil while the translation is still streaming.
    static func request(
        cardID: UUID,
        choice: Choice,
        source: String,
        finishedTranslation: String?
    ) -> CardSpeechRequest? {
        let text: String?
        switch choice.side {
        case .source: text = source
        case .translation: text = finishedTranslation
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return CardSpeechRequest(
            id: .passage(card: cardID, side: choice.side),
            text: text,
            language: choice.language
        )
    }

    /// The language with its likely script filled in ("zh" → Hans, "zh-TW" → Hant), nil for "auto"
    /// and other undetermined values.
    private static func language(_ code: String) -> Locale.Language? {
        guard code != "auto", !code.isEmpty else { return nil }
        let language = Locale.Language(identifier: code)
        guard let value = language.languageCode?.identifier.lowercased(), value != "und" else { return nil }
        return Locale.Language(identifier: language.maximalIdentifier)
    }
}
