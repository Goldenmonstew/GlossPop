import Foundation

/// Which Chinese script a piece of text is written in, judged from its characters rather than from
/// `NLLanguageRecognizer`'s zh-Hans/zh-Hant guess. The recogniser picks a script even for text whose
/// characters are identical in both (你好, 人工智能), and often picks the wrong one.
enum ChineseScriptEvidence: Sendable, Equatable {
    case simplified
    case traditional
    /// No characters differ between the scripts, or the evidence is evenly split.
    case neutral

    /// The BCP-47 script subtag the evidence points to, or nil when it is not decisive.
    var scriptCode: String? {
        switch self {
        case .simplified: return "Hans"
        case .traditional: return "Hant"
        case .neutral: return nil
        }
    }

    /// Classifies by counting ideographs that only one script uses. A character counts as simplified
    /// when the ICU "Hans-Hant" transform rewrites it, and as traditional when "Hant-Hans" rewrites it;
    /// characters both transforms leave alone (你, 好, 我, 人) carry no evidence.
    static func classify(_ text: String) -> ChineseScriptEvidence {
        var simplified = 0
        var traditional = 0
        var examined = 0
        var seen: [Character: Int] = [:]   // +1 simplified, -1 traditional, 0 neither
        for character in text {
            guard character.unicodeScalars.count == 1,
                  let scalar = character.unicodeScalars.first,
                  scalar.properties.isIdeographic else { continue }
            examined += 1
            if examined > maxExaminedIdeographs { break }
            let vote: Int
            if let cached = seen[character] {
                vote = cached
            } else {
                vote = Self.vote(for: character)
                seen[character] = vote
            }
            if vote > 0 { simplified += 1 } else if vote < 0 { traditional += 1 }
        }
        if simplified > traditional { return .simplified }
        if traditional > simplified { return .traditional }
        return .neutral
    }

    // A long selection is settled well before this; the cap bounds the per-character transform cost.
    static let maxExaminedIdeographs = 400

    // ICU also rewrites characters that are standard in BOTH scripts, because each is additionally the
    // simplified (or traditional) form of a different character: 后 (queen) vs 後, 舍 (house) vs 捨,
    // 干 (shield) vs 乾/幹, 著 (author) vs 着. Such a character says nothing about the script, so a
    // rewritten character only counts when it is absent from the other script's frequently used set:
    // level 1 of Big5 (Taiwan's frequently used characters) for simplified evidence, and level 1 of
    // GB 2312 (mainland frequently used characters) for traditional evidence. Level 2 of either set is
    // deliberately ignored: it carries the other script's forms (Big5 has 万 体 机 气, GB 2312 has 後 於),
    // so whole-set encodability would discard genuine evidence. Characters outside both sets keep the
    // transform's verdict.
    static func isFrequentTraditional(_ character: Character) -> Bool {
        isInLevelOne(character, encoding: big5, range: 0xA440...0xC67E)
    }

    static func isFrequentSimplified(_ character: Character) -> Bool {
        character == restoredSimplifiedForm || isInLevelOne(character, encoding: gb2312, range: 0xB0A1...0xD7F9)
    }

    // 瞭 was restored to the mainland standard (for 瞭望) after GB 2312 was fixed, so the character
    // set cannot tell that it is now standard in both scripts.
    static let restoredSimplifiedForm: Character = "瞭"

    private static let big5 = foundationEncoding(.big5)
    // EUC-CN is the byte form of GB 2312 that Foundation actually converts to; the bare
    // GB_2312_80 encoding reports every character as unconvertible.
    private static let gb2312 = foundationEncoding(.EUC_CN)

    private static func foundationEncoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    // Both sets encode an ideograph as two bytes, lead byte first, and order level 1 before level 2.
    private static func isInLevelOne(
        _ character: Character, encoding: String.Encoding, range: ClosedRange<UInt16>
    ) -> Bool {
        guard let bytes = String(character).data(using: encoding, allowLossyConversion: false),
              bytes.count == 2 else { return false }
        return range.contains(UInt16(bytes[bytes.startIndex]) << 8 | UInt16(bytes[bytes.startIndex + 1]))
    }

    private static func vote(for character: Character) -> Int {
        let string = String(character)
        let toTraditional = string.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? string
        let toSimplified = string.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? string
        if toTraditional != string, toSimplified == string, !isFrequentTraditional(character) { return 1 }
        if toSimplified != string, toTraditional == string, !isFrequentSimplified(character) { return -1 }
        return 0
    }
}
