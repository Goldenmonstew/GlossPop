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
