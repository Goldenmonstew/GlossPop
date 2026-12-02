import Foundation

/// Rewrites dictionary transcriptions into the IPA dialect the system English voices render like their
/// own lexicon, and converts between the British and American notations of the bundled Oxford
/// dictionaries.
///
/// Measured behaviour of the default-quality en-GB and en-US voices on macOS 27 (deterministic
/// synthesis, so identical input gives identical samples):
/// - "." is the only syllable boundary the voices honour. Without it a polysyllable is drawn out and
///   stressed wrongly; with it the rendering matches the spelled word sample for sample. A stress mark
///   does not separate syllables.
/// - An unstressed monosyllable is rendered flat; the voices expect a primary stress.
/// - "ˌ", ASCII ":", "ˑ", parentheses and spaces are ignored; "ː" is honoured and over-lengthens vowels
///   that are already long in the voices' phone set.
/// - "a" is the PALM vowel, "e" is the NURSE vowel, "ɚ" is a plain schwa and "ɝ" equals "ər".
/// - ɨ ʉ ɵ ø ʔ x ç ʍ and other symbols outside the inventory are dropped without a trace, so a
///   transcription containing one is refused instead of being spoken incomplete.
/// - The en-GB voice drops "r" after a vowel and drops "ɾ"; the en-US voice drops "ɒ".
/// - The en-US voice renders "ˈjus" and "ˈjuz" identically, as /juːz/; the noun "use" is written
///   "ˈjuss" for it instead, the only form found that ends in a clear /s/ while keeping the vowel.
///
/// With these rules about 95% of dictionary transcriptions render exactly like the voice's own
/// pronunciation of the word; most of the rest are variants where the dictionary and the voice
/// disagree. Syllables are split by maximal English onsets, which is wrong across a compound boundary
/// ("checklist" becomes ˈtʃɛ.klɪst instead of ˈtʃɛk.lɪst).
enum IPANormaliser {
    // MARK: Public API

    /// The transcription rewritten for a voice of `accent`, or nil when it cannot be spoken faithfully
    /// (a symbol outside the voices' inventory, or a form the voice renders like another reading).
    /// `ipa` must be written in `accent`'s notation; `convert(_:from:to:)` produces that.
    static func normalise(_ ipa: String, for accent: EnglishAccent) -> String? {
        guard var s = cleaned(ipa) else { return nil }
        if !s.contains("ˈ") && !s.contains("ˌ") { s = "ˈ" + s }
        // Optional sounds are kept: that matches the voices more often than dropping them. Removing the
        // parentheses first lets "prə(ʊ)" become a diphthong the rules below see.
        s = s.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        // First the rules that read a length mark, then the marks go, then the rules that read
        // neighbouring sounds, so a length mark can neither hide a neighbour nor survive to a second pass.
        if accent == .british {
            s = s.replacingOccurrences(of: "ɛː", with: "ɛə")
            s = s.replacingOccurrences(of: "əː", with: "ɜ")
        }
        s = s.replacingOccurrences(of: "ː", with: "")
        // DRESS is printed "e" in the bilingual dictionary's inflection notes; the voices read "e" as NURSE.
        s = replace(s, "e(?![ɪə])", "ɛ")
        switch accent {
        case .british:
            guard !s.contains("ɾ") else { return nil }
            s = s.replacingOccurrences(of: "eə", with: "ɛə")
            // The Oxford BrE notation writes TRAP as "a", which the voice reads as PALM.
            s = replace(s, "a(?![ɪʊ])", "æ")
            s = s.replacingOccurrences(of: "ʌɪ", with: "aɪ")
            s = s.replacingOccurrences(of: "əʊ", with: "oʊ")
        case .american:
            guard !s.contains("ɒ") else { return nil }
            // STRUT is printed as a stressed schwa, which the voice reduces.
            s = strut(s)
            // NEAR is "ir" in the voice's lexicon; "ɪr" renders a shorter, different vowel.
            s = replace(s, "ɪr(?![.ˈˌ]*[\(vowels)])", "ir")
        }
        // Syllabic consonants printed without a vowel ("ˈbʌtn", "ˈlɪtl") need an explicit schwa.
        s = replace(s, "(?<=[pbtdkɡgfvθðszʃʒ])([nlm])(?=[^\(vowels)]|$)", "ə$1")
        s = syllabify(s)
        // Inserted dots and schwas lengthen the string; a result over the bound would be refused when
        // normalised again, so it is refused now.
        guard s.unicodeScalars.count <= maxScalars,
              s.unicodeScalars.contains(where: { !marks.contains($0) }) else { return nil }
        if accent == .american {
            if let replacement = americanReplacements[s] { return replacement }
            if americanCollisions.contains(s) { return nil }
        }
        return s
    }

    /// Rewrites a transcription printed in `source` notation (nil: the accent-less British-style notation
    /// of the monolingual dictionary and of inflection notes) into `target` notation. nil when the
    /// target's vowels cannot be told from the source: British ɑː and ɔː may or may not carry an
    /// American r (father/car, thought/door), a final British schwa may be "ər" (sofa/butter), and
    /// American ɑ is either LOT or PALM while æ before f, s, θ or n plus a consonant may be BATH, and an
    /// American d between a vowel and an unstressed vowel may be a flapped British t (butter, water).
    static func convert(_ ipa: String, from source: EnglishAccent?, to target: EnglishAccent) -> String? {
        guard let s = cleaned(ipa) else { return nil }
        switch (source ?? .british, target) {
        case (.british, .british), (.american, .american):
            return s
        case (.american, .british):
            // Judged on the sounds that will be spoken, so syllable, length and optional-sound marks do
            // not hide a case. ɑ is START only before an r that ends the syllable (car); before a vowel
            // it is LOT (sorry). A syllabic consonant after d becomes an unstressed "əl", "ən" or "əm".
            let sounds = Self.sounds(of: s, keepingLength: false)
            guard !matches(sounds, "ɑ(?!r(?![\(vowels)]))|æ(?=[fsθ]|n[tsdʃ])"),
                  !matches(sounds, "[\(vowels)]d(?:[əɪi]|[nlm](?![\(vowels)]))") else { return nil }
            return americanToBritish(s)
        case (.british, .american):
            let sounds = Self.sounds(of: s, keepingLength: true)
            guard !sounds.contains("ɑː"), !sounds.contains("ɔː"), !sounds.hasSuffix("ə") else { return nil }
            return britishToAmerican(s)
        }
    }

    // MARK: Inventory

    private static let vowels = "iɪeɛæaʌɑɒɔoʊuɜə"
    /// Everything that is not a sound of its own: stress, syllable and length marks, optional-sound
    /// parentheses and the syllabic mark.
    private static let marks: Set<Unicode.Scalar> = ["ˈ", "ˌ", ".", "ː", "(", ")", "\u{0329}"]

    /// The sounds alone, optionally with their length marks.
    private static func sounds(of s: String, keepingLength: Bool) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { !marks.contains($0) || (keepingLength && $0 == "ː") }))
    }
    /// Dictionary transcriptions are far shorter; anything longer is not one.
    static let maxScalars = 64
    /// Normalised forms the en-US voice renders identically although they spell different readings.
    private static let americanCollisions: Set<String> = ["ˈjuz"]
    /// Forms the en-US voice reads as another word, with a spelling it reads as intended. "ˈjus" comes
    /// out as /juːz/ (identical to its "use" and "yews"); "ˈjuss" ends in a fricative of 0.24 s, against
    /// at most 0.10 s for its final /z/ and 0.10–0.13 s for its other final /s/ sounds, and its onset and
    /// vowel lie as close to its own /juːz/ as the /s/ and /z/ forms of abuse, excuse, house or loose lie
    /// to each other. Every alternative tried either kept a /z/-length fricative or changed the vowel.
    private static let americanReplacements: [String: String] = ["ˈjus": "ˈjuss"]

    /// Symbols the voices render as written, plus spellings they render identically to one of them.
    private static let inventory: Set<Unicode.Scalar> = Set(
        "iɪeɛæaʌɑɒɔoʊuɜəpbtdkɡgfvθðszʃʒhmnŋlrjwɾˈˌː.()".unicodeScalars
    ).union(["\u{0329}"])
    private static let equivalents: [(String, String)] = [
        ("\u{0361}", ""), ("ʧ", "tʃ"), ("ʤ", "dʒ"), ("ɹ", "r"), ("ɻ", "r"), ("ɫ", "l"), ("g", "ɡ"),
        (":", "ː"), ("ɚ", "ər"), ("ɝ", "ər"), ("'", "ˈ"),
    ]

    /// Trimmed, with equivalent spellings folded; nil when empty or when any symbol would be dropped.
    private static func cleaned(_ ipa: String) -> String? {
        guard ipa.unicodeScalars.count <= maxScalars else { return nil }
        var s = ipa.trimmingCharacters(in: .whitespacesAndNewlines)
        for (from, to) in equivalents { s = s.replacingOccurrences(of: from, with: to) }
        guard !s.isEmpty, s.unicodeScalars.count <= maxScalars,
              s.unicodeScalars.allSatisfy(inventory.contains),
              s.unicodeScalars.contains(where: { !marks.contains($0) }) else { return nil }
        return s
    }

    // MARK: Accent conversion

    private static func americanToBritish(_ ipa: String) -> String {
        var s = ipa
        // In the stressed syllable "ər" is NURSE and a schwa is STRUT.
        if s.contains("ˈ") {
            s = replace(s, "(ˈ[^\(vowels)]*)ər", "$1ɜ")
            s = replace(s, "(ˈ[^\(vowels)]*)ə(?!r)", "$1ʌ")
        } else {
            s = replace(s, "^([^\(vowels)]*)ər", "$1ɜ")
            s = replace(s, "^([^\(vowels)]*)ə(?!r)", "$1ʌ")
        }
        for (from, to) in [("ɪr", "ɪə"), ("ɛr", "ɛə"), ("ʊr", "ʊə")] {
            s = replace(s, "\(from)(?![\(vowels)])", to)
        }
        return s
    }

    private static func britishToAmerican(_ ipa: String) -> String {
        var s = replace(ipa, "e(?![ɪə])", "ɛ")
        for (from, to) in [("eə", "ɛr"), ("ɛː", "ɛr"), ("ɪə", "ir"), ("ʊə", "ʊr"), ("ɜː", "ər"), ("əː", "ər"),
                           ("ɑː", "ɑ"), ("ɔː", "ɔ"), ("ɒ", "ɑ"), ("əʊ", "oʊ"), ("ʌɪ", "aɪ"), ("iː", "i"), ("uː", "u")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        s = replace(s, "a(?![ɪʊ])", "æ")
        return s.replacingOccurrences(of: "ː", with: "")
    }

    // MARK: Rules

    private static func replace(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    private static func matches(_ s: String, _ pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return false }
        return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }

    private static func strut(_ s: String) -> String {
        // "Not before r" looks through syllable marks, so a second pass over normalised output changes nothing.
        if s.contains("ˈ") { return replace(s, "(?<=ˈ)([^\(vowels)]*)ə(?![.ˌ]*r)", "$1ʌ") }
        guard let re = try? NSRegularExpression(pattern: "ə(?![.ˈˌ]*r)"),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return s }
        return s.replacingCharacters(in: r, with: "ʌ")
    }

    // MARK: Syllabification (maximal onset over English onsets)

    private enum Kind { case vowel, consonant, mark }
    private struct Token { let kind: Kind; let text: String }

    private static let vowelScalars: Set<Unicode.Scalar> = Set(vowels.unicodeScalars)
    private static let diphthongs: Set<String> = ["eɪ", "aɪ", "ɔɪ", "oʊ", "əʊ", "aʊ", "ɪə", "ɛə", "eə", "ʊə", "ʌɪ"]
    private static let affricates: Set<String> = ["tʃ", "dʒ"]
    private static let maxOnsetLength = 3
    private static let onsets: Set<String> = Set("""
        p b t d k ɡ f v θ ð s z ʃ ʒ h tʃ dʒ m n l r j w ɾ
        pl bl kl ɡl fl sl pr br tr dr kr ɡr fr θr ʃr tw dw kw ɡw sw θw
        pj bj tj dj kj ɡj fj vj θj sj zj mj nj lj hj
        sp st sk sm sn spl spr str skr skw spj stj skj
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    private static func tokens(_ s: String) -> [Token] {
        let u = Array(s.unicodeScalars)
        var out: [Token] = []
        var i = 0
        func str(_ a: Int, _ b: Int) -> String { String(String.UnicodeScalarView(u[a..<b])) }
        while i < u.count {
            let c = u[i]
            if c == "ˈ" || c == "ˌ" || c == "." { out.append(Token(kind: .mark, text: String(c))); i += 1; continue }
            if i + 1 < u.count, diphthongs.contains(str(i, i + 2)) {
                out.append(Token(kind: .vowel, text: str(i, i + 2))); i += 2; continue
            }
            if vowelScalars.contains(c) { out.append(Token(kind: .vowel, text: String(c))); i += 1; continue }
            if i + 1 < u.count, affricates.contains(str(i, i + 2)) {
                out.append(Token(kind: .consonant, text: str(i, i + 2))); i += 2; continue
            }
            if i + 1 < u.count, u[i + 1] == "\u{0329}" {
                out.append(Token(kind: .vowel, text: str(i, i + 2))); i += 2; continue
            }
            out.append(Token(kind: .consonant, text: String(c))); i += 1
        }
        return out
    }

    /// Inserts "." between syllables that are not already separated by one; a boundary next to a
    /// stress mark goes before the mark.
    static func syllabify(_ s: String) -> String {
        let t = tokens(s)
        let nuclei = t.indices.filter { t[$0].kind == .vowel }
        guard nuclei.count >= 2 else { return s }
        var breakBefore = Set<Int>()
        for (a, b) in zip(nuclei, nuclei.dropFirst()) {
            let between = (a + 1)..<b
            let marks = between.filter { t[$0].kind == .mark }
            if marks.contains(where: { t[$0].text == "." }) { continue }
            if let first = marks.first { breakBefore.insert(first); continue }
            let cons = between.filter { t[$0].kind == .consonant }
            var split = cons.count
            // No legal onset is longer than three consonants, so shorter suffixes are all that can match.
            for k in max(0, cons.count - maxOnsetLength)...cons.count {
                let onset = cons[k...].map { t[$0].text }.joined()
                if onset.isEmpty || onsets.contains(onset) { split = k; break }
            }
            breakBefore.insert(split < cons.count ? cons[split] : b)
        }
        var out = ""
        for (k, tok) in t.enumerated() {
            if breakBefore.contains(k) { out += "." }
            out += tok.text
        }
        return out
    }
}
