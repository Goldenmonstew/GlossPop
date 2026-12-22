import Foundation

/// The readings of a word as it is written, where the dictionary look-up answers with another form of it.
///
/// - A form in -s of a word whose noun and verb differ ("confines", filed under "confine") gets the endings.
/// - "proceeds", a noun of its own, is also the form of "proceed".
/// - "axes" is looked up as "axis", whose entry prints the plural's transcription; the look-up answers with "axe".
struct WrittenForm: Equatable, Sendable {
    let headword: String
    let groups: [PronunciationGroup]
    /// Whether the groups read a form in -s, which is a plural noun or a verb.
    var isFormInS = false

    /// Blocking dictionary work; nil without an entry.
    static func lookUp(_ word: String) -> WrittenForm? {
        let term = word.lowercased() == "axes" ? "axis" : word
        guard let entry = SystemDictionary.lookup(term) else { return nil }
        return make(word: word, headword: entry.headword, groups: SystemDictionary.pronunciationGroups(for: term)) {
            SystemDictionary.pronunciationGroups(for: $0)
        }
    }

    /// `groups` are the entry's; `readings` gives those of another headword.
    static func make(
        word: String, headword: String, groups: [PronunciationGroup], readings: (String) -> [PronunciationGroup]
    ) -> WrittenForm {
        let base = headword.lowercased(), written = word.lowercased()
        if written == "proceeds", base == written, groups.count == 1, let verb = readings("proceed").first {
            return WrittenForm(headword: word, groups: [
                PronunciationGroup(label: "noun", variants: groups[0].variants),
                PronunciationGroup(label: "verb", variants: verb.variants.map(withEnding)),
            ], isFormInS: true)
        }
        if forms(of: base).contains(written), let inflected = inflected(groups) {
            return WrittenForm(headword: word, groups: inflected, isFormInS: true)
        }
        return WrittenForm(headword: headword, groups: groups)
    }

    private static func forms(of base: String) -> Set<String> {
        // "mouths" and "houses" change their last sound as plurals, "does", "redoes" and "says" their vowel.
        guard base != "mouth", !["house", "do", "say"].contains(where: base.hasSuffix), let last = base.last else { return [] }
        let stem = base.dropLast()
        let endsInConsonantY = last == "y" && !(stem.last.map { "aeiou".contains($0) } ?? true)
        return endsInConsonantY ? [stem + "ies"] : [base + "s", base + "es"]
    }

    /// The nouns and verbs with the ending, each labelled with the parts of speech that no other group reads; nil
    /// when the ending leaves nothing to tell apart ("the minutes").
    private static func inflected(_ groups: [PronunciationGroup]) -> [PronunciationGroup]? {
        func reads(_ core: String, _ group: PronunciationGroup) -> Bool { ReadingInContext.cores(of: group.label).contains(core) }
        let cores = ["noun", "verb"], readings = groups.filter { group in cores.contains { reads($0, group) } }
        let result = readings.map { group in
            let own = cores.filter { core in reads(core, group) && readings.filter { reads(core, $0) }.count == 1 }
            return PronunciationGroup(label: own.joined(separator: ", "), variants: group.variants.map(withEnding))
        }
        return result.count > 1 && result.contains { !$0.label.isEmpty } ? result : nil
    }

    /// "kənˈfʌɪnz" from "kənˈfʌɪn".
    static func withEnding(_ variant: PronunciationVariant) -> PronunciationVariant {
        let last = variant.ipa.last { !"()ː".contains($0) }
        let ending = last.map { "szʃʒ".contains($0) ? "ɪz" : "ptkfθ".contains($0) ? "s" : "z" } ?? ""
        return PronunciationVariant(accent: variant.accent, ipa: variant.ipa + ending)
    }
}
