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

/// What the footer speaker button of a translation card reads: the source text in its own language.
/// It is on the card from the first frame, whatever language the translation is in.
enum PassageSpeechPolicy {
    struct Choice: Equatable, Sendable {
        let side: PassageSide
        /// Language code of the text on that side.
        let language: String
    }

    /// The source side, in the detected source language or, for an undetected source ("auto"), in
    /// `likelyLanguage`; nil when neither names a language.
    static func choice(sourceLanguage: String, likelyLanguage: String?) -> Choice? {
        if isDetermined(sourceLanguage) { return Choice(side: .source, language: sourceLanguage) }
        guard let likelyLanguage, isDetermined(likelyLanguage) else { return nil }
        return Choice(side: .source, language: likelyLanguage)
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

    /// Whether `code` names a language: not "auto", empty or undetermined.
    private static func isDetermined(_ code: String) -> Bool {
        guard code != "auto", !code.isEmpty,
              let value = Locale.Language(identifier: code).languageCode?.identifier.lowercased()
        else { return false }
        return value != "und"
    }
}
