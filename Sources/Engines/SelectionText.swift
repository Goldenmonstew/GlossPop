import Foundation
import NaturalLanguage

/// Selected, typed, copied or recognised text made ready to look up. Text copied from web pages and PDFs carries
/// characters nobody sees, look-alikes of plain ones and marks around the word wanted: "“hedge”", "hedge," and
/// "(hedge)" missed the dictionary and were shown as typed, and so did "don`t" and "𝛼"; "hel\u{200B}lo" became a
/// sentence; "exam-⏎ple" was translated as "exam".
enum SelectionText {
    /// `text` in composed form (NFC), without invisible format characters, with plain letters, hyphens and
    /// apostrophes for their look-alikes and a word broken over a line put back together, and, when it is a single
    /// word or a short phrase, without the quotation marks, brackets, punctuation or dashes around it.
    /// `isTerm` says whether the system dictionary knows a text as one term (`SystemDictionary.isTerm`), and
    /// `headword` names the entry it has for a text.
    static func prepared(
        _ text: String, isTerm: (String) -> Bool = SystemDictionary.isTerm,
        headword: (String) -> String? = { SystemDictionary.lookup($0)?.headword }
    ) -> String {
        var result = String(String.UnicodeScalarView(text.unicodeScalars.lazy.filter { !isInvisible($0) }))
        // Composed before, for the letters next to a joiner to be seen as such, and after, as mathematical letters have accents.
        result = foldingFullWidthLatin(result.precomposedStringWithCanonicalMapping)
        result = foldingLookAlikes(in: result).precomposedStringWithCanonicalMapping
        result = foldingApostrophes(in: result)
        result = joiningLineBreakHyphens(in: result, isTerm: isTerm)
        result = hyphenatingCompounds(in: result, isTerm: isTerm)
        result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        // Each pass removes one layer: "(“hedge.”)" takes three.
        for _ in 0..<4 {
            let bare = withoutLeadIn(withoutWrapper(result, isTerm: isTerm))
            let next = withoutTrailingPunctuation(bare, isTerm: isTerm)
            if next == result { break }
            result = next
        }
        return abbreviationAsFiled(result, headword: headword)
    }

    /// Soft hyphens, zero-width spaces, the word joiner, byte-order marks and bidirectional controls. Zero-width
    /// joiners and non-joiners are not among them: emoji sequences and Persian or Indic spelling need them
    /// (`foldingLookAlikes` drops those inside a Latin word).
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00AD, 0x200B, 0x2060, 0xFEFF, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    /// Mathematical letters, as copied from a PDF ("𝛼", "𝒙"), and the long s ("Congreſs") as plain ones, the typographic
    /// and the non-breaking hyphen as "-", and no joiners between Latin letters. Other compatibility characters say
    /// something of their own ("x²", "½") and stay.
    static func foldingLookAlikes(in text: String) -> String {
        var result = text
        if text.unicodeScalars.contains(where: { mathematicalLetters.contains($0.value) }) {
            // The italic h among them is encoded elsewhere, as the Planck constant: "𝑤𝑒𝑖𝑔ℎ𝑡".
            result = replacing(#"ℎ(?=[\x{1D400}-\x{1D7FF}])|(?<=[\x{1D400}-\x{1D7FF}])ℎ"#, in: result) { _ in "h" }
            result = replacing(#"[\x{1D400}-\x{1D7FF}]+"#, in: result, with: \.precomposedStringWithCompatibilityMapping)
        }
        result = String(String.UnicodeScalarView(result.unicodeScalars.lazy.map { scalar in
            switch scalar.value {
            case 0x2010, 0x2011: "-"
            case 0x017F: "s"
            default: scalar
            }
        }))
        guard result.unicodeScalars.contains(where: { $0.value == 0x200C || $0.value == 0x200D }) else { return result }
        return replacing(#"(?<=\p{Latin})[\x{200C}\x{200D}]+(?=\p{Latin})"#, in: result) { _ in "" }
    }

    private static let mathematicalLetters: ClosedRange<UInt32> = 0x1D400...0x1D7FF

    /// An apostrophe for the characters used in its place between two Latin letters ("don`t", "don´t", "donʼt").
    /// Backticks around code stay, and so does a quotation that touches the words beside it ("said‘hello’to").
    static func foldingApostrophes(in text: String) -> String {
        guard text.contains(where: { "ʼ´`‘′＇".contains($0) }) else { return text }
        let ending = #"(?:t|s|d|m|re|ve|ll|em|clock)(?!\p{L})"#
        // Told from the start of code or a quotation by what follows ("don`t") or comes before it ("O`Brien").
        let contraction = #"(?<=\p{Latin})[`‘](?=\#(ending))"#
        let name = #"(?<=(?<![\p{L}\p{N}])[ODLCJMTSNodlcjmtsn])[`‘](?=\p{Latin}+(?![\p{L}`]))"#
        let kept = #"`[^`]+`|‘[^‘’]*’(?!\#(ending))"#
        let other = #"(?<=\p{Latin})[ʼ´`‘′＇](?=\p{Latin})"#
        return replacing([contraction, name, kept, other].joined(separator: "|"), in: text) { $0.count == 1 ? "'" : $0 }
    }

    /// A word split at a line end is put back together: "Exam-⏎ple" is "Example" and "well-⏎being" is
    /// "well-being". A hyphen the dictionary does not know stays only between two words it does know
    /// ("state-of-⏎the-art").
    static func joiningLineBreakHyphens(in text: String, isTerm: (String) -> Bool) -> String {
        guard text.contains("-"),
              let pattern = try? NSRegularExpression(pattern: #"(?<!\p{L})(\p{Lu}?\p{Ll}+)-[ \t]*\r?\n[ \t]*(\p{Ll}+)"#)
        else { return text }
        func isKnown(_ word: String) -> Bool { isTerm(word) || isTerm(word.lowercased()) }
        let source = text as NSString
        var result = ""
        var location = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let left = source.substring(with: match.range(at: 1))
            let right = source.substring(with: match.range(at: 2))
            let joined = left + right
            let hyphenated = left + "-" + right
            result += source.substring(with: NSRange(location: location, length: match.range.location - location))
            let keepsHyphen = isKnown(hyphenated) || (!isKnown(joined) && isKnown(left) && isKnown(right))
            result += keepsHyphen ? hyphenated : joined
            location = match.range.location + match.range.length
        }
        return result + source.substring(from: location)
    }

    /// A hyphen for the en dash in a compound the dictionary has with a hyphen ("pre–war"). The dash of a range or a
    /// pair stays ("10–20", "London–Paris").
    static func hyphenatingCompounds(in text: String, isTerm: (String) -> Bool) -> String {
        guard text.contains("–") else { return text }
        let word = #"\p{Latin}[\p{Latin}\p{M}'’]*"#
        return replacing(#"(?<![\p{L}\p{M}\p{N}–-])\#(word)(?:[–-]\#(word))+(?![\p{L}\p{M}\p{N}–-])"#, in: text) { compound in
            let hyphenated = compound.replacingOccurrences(of: "–", with: "-")
            return hyphenated != compound && (isTerm(hyphenated) || isTerm(hyphenated.lowercased())) ? hyphenated : compound
        }
    }

    /// Full-width Latin ("ｈｅｌｌｏ") as plain Latin, when every letter is full-width Latin.
    static func foldingFullWidthLatin(_ text: String) -> String {
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        guard !letters.isEmpty,
              letters.allSatisfy({ (0xFF21...0xFF3A).contains($0.value) || (0xFF41...0xFF5A).contains($0.value) })
        else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
            switch scalar.value {
            case 0xFF01...0xFF5E: Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
            case 0x3000: " "
            default: scalar
            }
        }))
    }

    private static let wrappers: [(Character, Character)] = [
        ("“", "”"), ("‘", "’"), ("\"", "\""), ("'", "'"), ("«", "»"), ("‹", "›"), ("„", "“"), ("(", ")"),
        ("[", "]"), ("{", "}"), ("「", "」"), ("『", "』"), ("（", "）"), ("【", "】"), ("《", "》"), ("〈", "〉"),
    ]

    /// The text inside quotation marks or brackets that enclose all of it, when what they enclose is not a
    /// sentence of its own ("“hedge”", "“hedge.”", "(give up)"; not "“I'm fine.”") and holds no other marks
    /// ("“foo” and “bar”" and "(a + b) * (c + d)" stay). A mark with no partner is dropped too
    /// from a single word the dictionary does not know with it ("“hedge", "hedge)"; not "'tis" or "'cause"), but a
    /// bracket closed inside the word stays ("book(s)").
    static func withoutWrapper(_ text: String, isTerm: (String) -> Bool) -> String {
        guard let first = text.first, let last = text.last else { return text }
        if text.count > 2, wrappers.contains(where: { $0.0 == first && $0.1 == last }) {
            let inner = String(text.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            if isEnclosed(text), !inner.isEmpty, hasLetterOrDigit(inner), isSingleWord(inner)
                || (inner.rangeOfCharacter(from: InputClassifier.sentencePunctuation) == nil && (isEnclosed(inner) || !hasMarks(inner))) {
                return inner
            }
            return text
        }
        guard isSingleWord(text), !isTerm(text) else { return text }
        if let pair = wrappers.first(where: { $0.0 == first }), !text.dropFirst().contains(pair.1) || pair.0 == pair.1 {
            let inner = String(text.dropFirst())
            let isApostrophe = isClippedWord(text)
            if isApostrophe, first == "‘" { return "’" + inner }   // word processors turn it the wrong way round
            if !isApostrophe, hasLetterOrDigit(inner) { return inner }
        }
        if let pair = wrappers.first(where: { $0.1 == last }), !text.dropLast().contains(pair.0) || pair.0 == pair.1 {
            let inner = String(text.dropLast())
            if hasLetterOrDigit(inner) { return inner }
        }
        return text
    }

    /// Words written with an apostrophe for a first syllable left out. Without it several are other words: "em" is a
    /// unit in printing, "TIL" an abbreviation. `isTerm` cannot tell, as the dictionary's search for terms never
    /// begins at an apostrophe.
    private static let clippedWords: Set<String> = [
        "bout", "cause", "cept", "cos", "coz", "cuz", "em", "fraid", "gainst", "mongst", "nother", "nuff", "pon", "round",
        "til", "tis", "twas", "tween", "twere", "twill", "twixt", "twould",
    ]

    /// Whether `text` is one of those words with its apostrophe, whatever punctuation follows it.
    static func isClippedWord(_ text: String) -> Bool {
        guard let first = text.first, "'’‘".contains(first) else { return false }
        let rest = text.dropFirst()
        let word = rest.prefix(while: \.isLetter)
        return clippedWords.contains(word.lowercased()) && !rest[word.endIndex...].contains(where: \.isLetter)
    }

    /// A single word without the ellipsis or dash that leads up to it, nor the one after it ("…word", "...word",
    /// "—word—", "– word"). A number ("–5"), an option ("--verbose"), a suffix ("-ness") and longer text stay.
    static func withoutLeadIn(_ text: String) -> String {
        let marks = #"(?:…+|\.{3,}|[—–]+)"#
        guard let lead = text.range(of: #"^\#(marks)\s*(?=["“‘'’(\[]?\p{L})"#, options: .regularExpression) else { return text }
        var word = String(text[lead.upperBound...])
        if let end = word.range(of: #"\s*\#(marks)$"#, options: .regularExpression) { word.removeSubrange(end) }
        return isSingleWord(word) || isHyphenated(word) ? word : text
    }

    private static func isHyphenated(_ text: String) -> Bool {
        text.range(of: #"^\p{Latin}+(?:-\p{Latin}+)+$"#, options: .regularExpression) != nil
    }

    /// A single word without the punctuation after it ("hedge," → "hedge") or an inverted mark before it
    /// ("¿Dónde"). A final full stop stays on an abbreviation the dictionary knows ("etc.", "a.m.") or one with
    /// another full stop inside ("U.S."), but not after a closing mark, where it ends the sentence ("(etc.).").
    static func withoutTrailingPunctuation(_ text: String, isTerm: (String) -> Bool) -> String {
        guard isSingleWord(text), let last = text.last else { return text }
        if text.first == "¿" || text.first == "¡" {
            let inner = String(text.dropFirst())
            return hasLetterOrDigit(inner) ? inner : text
        }
        guard ",;:!?…。，；：！？、.".contains(last) else { return text }
        let inner = String(text.dropLast())
        guard hasLetterOrDigit(inner) else { return text }
        if last == "." {
            if let mark = inner.last, wrappers.contains(where: { $0.1 == mark }) { return inner }
            if inner.contains(".") || isTerm(text) { return text }
        }
        return inner
    }

    /// Abbreviations of Latin words, whose capitals are not those of a name: "A.M." is a kind of radio in the dictionary.
    private static let lowerCaseAbbreviations: Set<String> = ["a.m.", "p.m.", "e.g.", "i.e."]

    /// A dotted abbreviation as the dictionary files it: "PhD" for "Ph.D.", "UK" for "U.K.", "a.m." for "A.M.". One with
    /// an entry of its own ("P.S.") stays, and so does one whose letters also spell another word ("U.S." and "us", "A.D."
    /// and "ad").
    static func abbreviationAsFiled(_ text: String, headword: (String) -> String?) -> String {
        guard isDottedAbbreviation(text) else { return text }
        let dotted = (text.hasSuffix(".") ? text : text + ".").lowercased()
        if lowerCaseAbbreviations.contains(dotted) { return dotted }
        let letters = text.filter { $0 != "." }
        // A double-click selects "e.g." without its last stop.
        for spelling in text.hasSuffix(".") ? [text] : [text, text + "."] {
            if let entry = headword(spelling) { return entry == letters ? letters : spelling }
        }
        let lowercased = letters.lowercased()
        return letters != lowercased && headword(letters) == letters && headword(lowercased) != lowercased ? letters : text
    }

    /// Letters with a full stop after each ("e.g.", "U.S.A", with or without the last stop), or short capitalised
    /// parts of which one is a lone letter ("Ph.D.", "B.Sc.", "LL.B.").
    private static func isDottedAbbreviation(_ text: String) -> Bool {
        let part = #"\p{Lu}{1,2}\p{Ll}{0,4}"#
        return text.range(
            of: #"^(?:\p{L}\.)+\p{L}\.?$|^(?=(?:\p{L}+\.)*\p{Lu}(?:\.|$))(?:\#(part)\.)+\#(part)\.?$"#,
            options: .regularExpression
        ) != nil
    }

    /// Whether the first and last characters are the two halves of one pair: "“a” and “b”" and "(a) (b)" are not.
    private static func isEnclosed(_ text: String) -> Bool {
        guard text.count > 2, let first = text.first, let last = text.last,
              let pair = wrappers.first(where: { $0.0 == first && $0.1 == last }) else { return false }
        let inner = text.dropFirst().dropLast()
        guard pair.0 != pair.1 else { return !inner.contains(pair.0) }
        var depth = 0
        for character in inner {
            if character == pair.0 { depth += 1 } else if character == pair.1 { depth -= 1 }
            if depth < 0 { return false }
        }
        return depth == 0
    }

    /// Quotation marks or brackets; the apostrophes and single quotation marks of words do not count.
    private static func hasMarks(_ text: String) -> Bool {
        text.contains { "“”\"«»‹›„()[]{}「」『』（）【】《》〈〉".contains($0) }
    }

    private static func hasLetterOrDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }

    /// One word to the tokeniser and no white space: Chinese text has no spaces but is more than one word. A
    /// dotted abbreviation ("e.g.", "Ph.D.") is one word too, though the tokeniser splits it at its full stops.
    private static func isSingleWord(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        if isDottedAbbreviation(text.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)) { return true }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        var count = 0
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in
            count += 1
            return count < 2
        }
        return count <= 1
    }

    /// `text` with what `replacement` makes of each match of `pattern` in its place.
    private static func replacing(_ pattern: String, in text: String, with replacement: (String) -> String) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        var result = ""
        var location = 0
        for match in expression.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: location, length: match.range.location - location))
            result += replacement(source.substring(with: match.range))
            location = NSMaxRange(match.range)
        }
        return result + source.substring(from: location)
    }
}
