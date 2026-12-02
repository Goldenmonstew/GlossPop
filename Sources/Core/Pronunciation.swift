import Foundation

/// One printed transcription of a reading.
struct PronunciationVariant: Equatable, Sendable {
    /// nil when the dictionary does not label the accent.
    let accent: EnglishAccent?
    /// As printed, without delimiters, trimmed.
    let ipa: String
}

/// The transcriptions of one reading of a headword.
struct PronunciationGroup: Equatable, Sendable {
    /// "" when the headword has a single reading; otherwise "noun", "verb", "past tense …".
    let label: String
    let variants: [PronunciationVariant]
}

enum IPATranscription {
    /// True when `text` reads as an IPA transcription: lower-case Latin letters, IPA symbols, stress
    /// and length marks, combining diacritics, spaces, hyphens, dots and optional-sound parentheses.
    /// Pinyin tone marks and accented vowels from respellings are excluded, as are capital letters.
    static func isValid(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 64 else { return false }
        var letters = 0
        var hasNonASCII = false
        for scalar in t.unicodeScalars {
            switch scalar.value {
            case 0x61...0x7A:
                letters += 1
            case 0x250...0x2AF,                                // IPA Extensions
                 0xE6, 0xE7, 0xF0, 0xF8, 0x14B, 0x153,         // æ ç ð ø ŋ œ
                 0x3B2, 0x3B8, 0x3C7,                          // β θ χ
                 0x1D7B, 0x1D7F:                               // ᵻ ᵿ
                letters += 1
                hasNonASCII = true
            case 0x300, 0x301, 0x304, 0x30C:                   // grave, acute, macron, caron
                return false
            case 0x2B0...0x2FF, 0x300...0x36F, 0x203F:         // modifier letters (ˈ ˌ ː ʰ), diacritics, ‿
                hasNonASCII = true
            case 0x20, 0x28, 0x29, 0x2D, 0x2E:                 // space ( ) - .
                break
            default:
                return false
            }
        }
        guard letters > 0 else { return false }
        // Plain lower-case words separated by spaces are example text, not a transcription.
        if !hasNonASCII, t.contains(" ") { return false }
        return true
    }
}
