import Foundation

/// The two English accents GlossPop distinguishes for pronunciation.
enum EnglishAccent: String, CaseIterable, Sendable {
    case british
    case american

    /// BCP 47 tag of the matching system voice language.
    var voiceLanguage: String {
        switch self {
        case .british: return "en-GB"
        case .american: return "en-US"
        }
    }
}

/// Which English accents word cards show. A single accent is also the accent English is read in.
enum AccentDisplay: String, CaseIterable, Sendable {
    case both
    case british
    case american

    /// The accents whose tags, transcriptions and buttons a word card shows.
    var shownAccents: Set<EnglishAccent> {
        switch self {
        case .both: return Set(EnglishAccent.allCases)
        case .british: return [.british]
        case .american: return [.american]
        }
    }

    /// The only accent shown, or nil when both are.
    var single: EnglishAccent? {
        switch self {
        case .both: return nil
        case .british: return .british
        case .american: return .american
        }
    }
}
