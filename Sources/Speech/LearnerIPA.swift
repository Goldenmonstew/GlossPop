import Foundation

/// Prints the system dictionary's transcriptions the way learner's dictionaries do ("hedʒ", "bɜːrd",
/// "ˈwɔːtər" for "hɛdʒ", "bərd", "ˈwɔdər"). For display only: speech keeps the dictionary's own notation,
/// which `IPANormaliser` expects.
enum LearnerIPA {
    private static let vowels = "iɪeɛæaʌɑɒɔoʊuɜə"

    /// A group's variants in learner's notation, without those that come out the same.
    static func variants(_ variants: [PronunciationVariant]) -> [PronunciationVariant] {
        let british = variants.filter { $0.accent == .british }.map { british($0.ipa) }
        var result: [PronunciationVariant] = []
        for variant in variants {
            let ipa = switch variant.accent {
            case .british: self.british(variant.ipa)
            case .american: unflapped(american(variant.ipa), british: british)
            case nil: looksAmerican(variant.ipa) ? american(variant.ipa) : self.british(variant.ipa)
            }
            let styled = PronunciationVariant(accent: variant.accent, ipa: ipa)
            if !result.contains(styled) { result.append(styled) }
        }
        return result
    }

    /// The pronunciation field of a system dictionary entry ("BrE hɛdʒ, AmE hɛdʒ"), keeping its accent
    /// labels. Text that names no accent may not be English and stays as it is.
    static func labelled(_ field: String) -> String {
        guard field.contains("BrE ") || field.contains("AmE "),
              let parsed = SystemDictionary.pronunciationVariants(inField: field) else { return field }
        var previous: EnglishAccent?
        return variants(parsed).map { variant in
            defer { previous = variant.accent }
            guard let accent = variant.accent, accent != previous else { return variant.ipa }
            return (accent == .british ? "BrE " : "AmE ") + variant.ipa
        }.joined(separator: ", ")
    }

    /// An English transcription without an accent label, with or without slashes; other text is unchanged.
    static func unlabelled(_ text: String) -> String {
        let inner = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let parsed = SystemDictionary.pronunciationVariants(inField: inner),
              parsed.allSatisfy({ $0.accent == nil }) else { return labelled(text) }
        let styled = variants(parsed).map(\.ipa).joined(separator: ", ")
        return text.hasPrefix("/") ? "/\(styled)/" : styled
    }

    static func british(_ ipa: String) -> String {
        var s = ipa
        for (from, to) in [("ɛː", "eə"), ("əː", "ɜː"), ("ʌɪ", "aɪ"), ("ɛ", "e")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        s = replace(s, "a(?![ɪʊː])", "æ")
        // "ˈvɪdɪəʊ", "rɪˈækt": the vowel of "happy" before another vowel. "ɪə" may be NEAR and stays.
        return replace(s, "(?<![aeɔ])ɪ(?=[ˈˌ]?(?:əʊ|[eæaɒʌɔɑiu]))", "i")
    }

    static func american(_ ipa: String) -> String {
        var s = ipa.replacingOccurrences(of: "ɛ", with: "e").replacingOccurrences(of: "ː", with: "")
        // A schwa that carries the stress is NURSE before r and STRUT elsewhere.
        let hasStress = s.contains("ˈ") || s.contains("ˌ")
        let isOneSyllable = matches(s, "^[^\(vowels)]*[\(vowels)]+[^\(vowels)]*$")
        if hasStress || (isOneSyllable && !weakForms.contains(s.filter { !"()".contains($0) })) {
            let onset = hasStress ? "([ˈˌ][^\(vowels)ˈˌ]*)" : "^([^\(vowels)]*)"
            s = replace(s, onset + "ər", "$1ɜːr")
            s = replace(s, onset + "ə", "$1ʌ")
            s = replace(s, onset + "i", "$1iː")
        }
        s = replace(s, "u(?![ˈˌ]?[\(vowels)])", "uː")
        s = s.replacingOccurrences(of: "ɑ", with: "ɑː")
        return replace(s, "ɔ(?!ɪ)", "ɔː")
    }

    /// Unstressed forms of function words, whose schwa is a schwa.
    private static let weakForms: Set<String> = [
        "ə", "ən", "ənd", "əv", "əm", "ər", "əz", "ət", "ðə", "ðən", "ðət", "ðəm", "tə", "fər", "kən", "səm", "wəz",
    ]

    /// Only American notation writes these without length marks.
    private static func looksAmerican(_ ipa: String) -> Bool {
        !ipa.contains("ː") && matches(ipa, "oʊ|ɑ|[əɪɛeʊɔ]r(?![\(vowels)])")
    }

    /// Restores the t of "water", printed as the flap it sounds like ("ˈwɔdər"), where a British variant has t.
    private static func unflapped(_ ipa: String, british: [String]) -> String {
        func consonants(_ s: String) -> [(index: String.Index, character: Character)] {
            s.indices.filter { !"\(vowels)rˈˌː.()".contains(s[$0]) }.map { ($0, s[$0]) }
        }
        let own = consonants(ipa)
        for candidate in british {
            let other = consonants(candidate)
            guard own.count == other.count,
                  zip(own, other).allSatisfy({ $0.character == $1.character || ($0.character == "d" && $1.character == "t") })
            else { continue }
            var characters = Array(ipa)
            for (a, b) in zip(own, other) where a.character != b.character {
                characters[ipa.distance(from: ipa.startIndex, to: a.index)] = "t"
            }
            return String(characters)
        }
        return ipa
    }

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }
}
