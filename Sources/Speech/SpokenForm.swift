import Foundation

/// The text a voice is given to read: whatever voices drop or misread is written out as words, and each of those
/// words knows the characters it stands for. Left to itself, an English voice reads "x ≠ 5" as "x equals 5",
/// "2 µg" as "2 grams" and "5'11"" as five minutes and eleven seconds, and a Chinese voice skips most signs and
/// nearly every Greek letter ("σ值" as "值"). `SpokenRule.table` lists what is replaced, when, and by what. Other
/// languages are read as they are.
struct SpokenForm: Equatable, Sendable {
    let text: String
    private let edits: [Edit]

    private struct Edit: Equatable {
        /// UTF-16 ranges: the characters replaced in the source, and the words in `text`.
        let source: NSRange
        let spoken: NSRange
        /// A letter's name may still carry the transcription of its own word; other words are read as spelt.
        let isLetterName: Bool
    }

    init(of source: String, language: String) {
        guard let language = SpokenLanguage(language) else {
            text = source
            edits = []
            return
        }
        let original = source as NSString
        let result = NSMutableString()
        var made: [Edit] = []
        var location = 0
        for replacement in SpokenRule.replacements(in: source, for: language) {
            result.append(original.substring(with: NSRange(location: location, length: replacement.range.location - location)))
            location = NSMaxRange(replacement.range)
            let start = result.length
            result.append(language.spaced(replacement.words, after: result.suffix(1), before: original.prefix(2, from: location)))
            made.append(Edit(
                source: replacement.range, spoken: NSRange(location: start, length: result.length - start),
                isLetterName: SpokenRule.table[replacement.rule].isLetterName
            ))
        }
        text = result as String + original.substring(from: location)
        edits = made
    }

    /// Whether `text` is one unit written with a symbol ("µm", "kΩ").
    static func isUnit(_ text: String) -> Bool {
        SpokenUnit.isSymbolic(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Where a transcribed part of the source ends up in `text`; nil when it cannot keep its transcription
    /// (words other than a letter's name, or a part that only overlaps what was replaced).
    func spokenRange(ofSource range: NSRange) -> NSRange? {
        var shift = 0
        for edit in edits {
            if NSMaxRange(range) <= edit.source.location { break }
            if edit.source == range { return edit.isLetterName ? edit.spoken : nil }
            if NSIntersectionRange(edit.source, range).length > 0 { return nil }
            shift = NSMaxRange(edit.spoken) - NSMaxRange(edit.source)
        }
        return NSRange(location: range.location + shift, length: range.length)
    }

    /// The source range behind a range the voice reported in `text`: all of what was replaced for any part of
    /// its words.
    func sourceRange(ofSpoken range: NSRange) -> NSRange {
        guard range.location != NSNotFound, range.length > 0, !edits.isEmpty else { return range }
        let start = sourceOffset(range.location, roundingUp: false)
        let end = max(start, sourceOffset(NSMaxRange(range), roundingUp: true))
        return NSRange(location: start, length: end - start)
    }

    private func sourceOffset(_ offset: Int, roundingUp: Bool) -> Int {
        var shift = 0
        for edit in edits {
            // A range that ends where the words begin has not reached them.
            if offset < edit.spoken.location || (offset == edit.spoken.location && roundingUp) { break }
            if offset < NSMaxRange(edit.spoken) || (offset == NSMaxRange(edit.spoken) && roundingUp) {
                return roundingUp ? NSMaxRange(edit.source) : edit.source.location
            }
            shift = NSMaxRange(edit.source) - NSMaxRange(edit.spoken)
        }
        return offset + shift
    }
}

/// The languages whose voices are given words for signs.
enum SpokenLanguage: Sendable {
    case english, chinese

    init?(_ identifier: String) {
        switch Locale.Language(identifier: identifier).languageCode?.identifier.lowercased() {
        case "en": self = .english
        case "zh", "yue": self = .chinese
        default: return nil
        }
    }

    /// English words are kept apart from what they would run into ("ΔT" is "delta T", "x²=4" is "x squared =4"), but
    /// not from the brackets and punctuation around them; a number only from letters and digits ("£12,000.50"). `left`
    /// and `right` are the characters next to them.
    func spaced(_ words: String, after left: String, before right: String) -> String {
        guard case .english = self, let first = words.first, let last = words.last else { return words }
        func needsSpace(_ neighbour: Character?, _ end: Character, besides marks: String) -> Bool {
            guard let neighbour, !neighbour.isWhitespace else { return false }
            return neighbour.isLetter || neighbour.isNumber || (!end.isNumber && !marks.contains(neighbour))
        }
        // "≥.5", and "√-1", whose sign would be a hyphen right behind a word; not the dash in "5 m²-10 m²".
        let isBeforeDigit = right.dropFirst().first?.isNumber == true, isOperator = [" to", " of", " by", " than", "times", "minus", "root"].contains { words.hasSuffix($0) }
        let startsNumber = isBeforeDigit && !last.isNumber && (right.first == "." || (isOperator && "-−".contains(right.prefix(1))))
        return (needsSpace(left.last, first, besides: "([{“‘-‐‑–—/") ? " " : "") + words
            + (needsSpace(right.first, last, besides: ".,;:!?…)]}”’\"'-‐‑–—/·⋅") || startsNumber ? " " : "")
    }
}

private extension NSString {
    /// The last `length` UTF-16 units, without half of a character.
    func suffix(_ length: Int) -> String {
        guard self.length > 0 else { return "" }
        return substring(from: rangeOfComposedCharacterSequence(at: max(0, self.length - length)).location)
    }

    /// Up to `length` UTF-16 units from `location` on, without half of a character.
    func prefix(_ length: Int, from location: Int) -> String {
        guard location < self.length else { return "" }
        let range = NSRange(location: location, length: min(length, self.length - location))
        return substring(with: rangeOfComposedCharacterSequences(for: range))
    }
}
