import Foundation

/// The transcription of a regular inflection the dictionary files under its base form ("hedging" under
/// "hedge"), worked out from the base form's. Only unambiguous cases give one; it is printed, never spoken.
enum InflectedPronunciation {
    enum Ending: CaseIterable { case s, ed, ing, er, est }

    /// Spelt regularly but pronounced otherwise, or also the inflection of another word.
    private static let exceptions: Set<String> = [
        "says", "does", "houses", "mouths", "baths", "paths", "youths", "truths", "oaths", "sheaths", "wreaths",
        "moths", "cloths", "booths", "axes", "bases", "putting", "putted",
        "aged", "beloved", "blessed", "crooked", "cursed", "dogged", "jagged", "learned", "legged", "naked",
        "ragged", "rugged", "wicked", "wretched",
    ]

    /// `groups` are the base form's, in the dictionary's notation; the result is in learner's notation.
    static func variants(of term: String, base: String, groups: [PronunciationGroup]) -> [PronunciationVariant]? {
        let term = term.lowercased(), base = base.lowercased()
        guard !exceptions.contains(term), let ending = ending(of: term, base: base) else { return nil }
        let wanted: [String] = switch ending {
        case .s: []
        case .ed, .ing: ["verb"]
        case .er, .est: ["adjective", "adverb"]
        }
        let readings = groups.filter { group in
            let words = group.label.split(whereSeparator: { !$0.isLetter }).map(String.init)
            if let first = words.first, ["past", "present", "plural", "comparative", "superlative"].contains(first) {
                return false   // another inflection's own transcription
            }
            return words.isEmpty || wanted.isEmpty || !Set(words).isDisjoint(with: wanted)
        }
        var found: [[PronunciationVariant]] = []
        for group in readings {
            let inflected = LearnerIPA.variants(group.variants).compactMap { variant in
                inflect(variant.ipa, ending, base: base).map {
                    PronunciationVariant(accent: variant.accent, ipa: ending == .er && variant.accent == .american ? $0 + "r" : $0)
                }
            }
            if !inflected.isEmpty, !found.contains(inflected) { found.append(inflected) }
        }
        return found.count == 1 ? found[0] : nil   // "tears" and "winding" have two
    }

    static func ending(of term: String, base: String) -> Ending? {
        guard base.count >= 2, base.allSatisfy({ $0.isASCII && $0.isLetter }), let last = base.last else { return nil }
        return Ending.allCases.first { spellings(of: base, last: last, $0).contains(term) }
    }

    private static func spellings(of base: String, last: Character, _ ending: Ending) -> Set<String> {
        let stem = String(base.dropLast())
        let endsInConsonantY = last == "y" && !(stem.last.map { "aeiou".contains($0) } ?? true)
        if ending == .s { return endsInConsonantY ? [stem + "ies"] : [base + "s", base + "es"] }
        let suffix = switch ending {
        case .ing: "ing"
        case .er: "er"
        case .est: "est"
        default: "ed"
        }
        if endsInConsonantY, ending != .ing { return [stem + "i" + suffix] }
        var forms: Set = [base + suffix]
        if last == "e" { forms.insert(stem + suffix) }
        if base.hasSuffix("ie"), ending == .ing { forms.insert(String(base.dropLast(2)) + "ying") }
        if !"aeiouwxy".contains(last) { forms.insert(base + String(last) + suffix) }
        if last == "c" { forms.insert(base + "k" + suffix) }
        return forms
    }

    /// `ipa` and the result are in learner's notation.
    private static func inflect(_ ipa: String, _ ending: Ending, base: String) -> String? {
        guard let last = ipa.last, last.isLetter || last == "ː" else { return nil }
        let sibilant = "szʃʒ".contains(last), voiceless = "ptkfθsʃ".contains(last)
        let suffix: String
        switch ending {
        case .s: suffix = sibilant ? "ɪz" : voiceless ? "s" : "z"
        case .ed: suffix = "td".contains(last) ? "ɪd" : voiceless ? "t" : "d"
        case .ing: suffix = "ɪŋ"
        case .er, .est:
            if last == "ŋ" { return nil }   // "longer" has a /ɡ/ that "long" does not
            suffix = ending == .est ? "ɪst" : "ə"
        }
        guard suffix.first == "ɪ" || suffix == "ə" else { return ipa + suffix }
        var stem = ipa
        if !stem.contains("ˈ") { stem = "ˈ" + stem.replacingOccurrences(of: "ˌ", with: "") }
        // British English drops a final r but says it before the ending: "care", "caring".
        let vowelEnding = ending == .ing || ending == .er || ending == .est
        if vowelEnding, base.hasSuffix("r") || base.hasSuffix("re"), last != "r" { stem += "r" }
        return stem + suffix
    }
}
