import Foundation

// Pronunciation extraction from flattened DictionaryServices entries. Pure string work so tests can
// feed fixtures; the live lookup that gathers every homograph is in SystemDictionaryRecords.swift.
//
// Layouts handled (heads only):
//   bilingual Oxford  "record A. noun | BrE …, AmE … | ① … B. transitive verb | BrE …, AmE … | …"
//                     "lead 1 | BrE liːd, AmE lid | A. transitive verb …"
//                     "read | BrE riːd, AmE rid | A. transitive verb past tense, past participle read | red | …"
//   monolingual Oxford "record noun | ˈrɛkɔːd | 1 … verb [with object] | rɪˈkɔːd | …"
//                     "read verb (past and past participle read | rɛd |) [with object] | riːd | 1 …"
extension SystemDictionary {
    /// One transcription field of a single entry, tied to what it pronounces.
    struct PronunciationReading: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// Parts of speech the transcription covers, in printed order ([] when none were found).
            case sections([String])
            /// An inflection note such as "past tense, past participle read".
            case form(String)
        }
        let kind: Kind
        let variants: [PronunciationVariant]
    }

    static let posQualifiers = "transitive|intransitive|reflexive|auxiliary|modal"

    /// Splits one " | "-delimited transcription field into its variants. nil when the field is not a
    /// transcription (an example sentence, a bare accent label, pinyin, a respelling).
    static func pronunciationVariants(inField field: String) -> [PronunciationVariant]? {
        let trimmed = field.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 160 else { return nil }
        var accent: EnglishAccent?
        var variants: [PronunciationVariant] = []
        for rawPiece in trimmed.components(separatedBy: ",") {
            var piece = rawPiece.trimmingCharacters(in: .whitespaces)
            for (prefix, value) in [("BrE ", EnglishAccent.british), ("AmE ", .american)]
            where piece.hasPrefix(prefix) {
                accent = value
                piece = String(piece.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
            // Partial respellings ("-ˈmeɪt-") only make sense next to the full form; skip them.
            if piece.hasPrefix("-") || piece.hasSuffix("-") { continue }
            guard IPATranscription.isValid(piece) else { return nil }
            variants.append(PronunciationVariant(accent: accent, ipa: piece))
        }
        return variants.isEmpty ? nil : variants
    }

    /// Every transcription of one flattened entry with what it applies to. Phrases, phrasal verbs and
    /// derivatives carry their own transcriptions, so scanning stops at those section headers.
    static func pronunciationReadings(inEntry raw: String) -> [PronunciationReading] {
        pronunciationReadings(inEntry: raw, term: "")
    }

    static func pronunciationReadings(inEntry raw: String, term: String) -> [PronunciationReading] {
        var text = raw as NSString
        if let cut = firstMatch(#"\s(PHRASES|PHRASAL VERBS?|DERIVATIVES|ORIGIN|USAGE)\b"#, in: text) {
            text = text.substring(to: cut.range.location) as NSString
        }
        let all = NSRange(location: 0, length: text.length)
        let pipes = matches(#"\|"#, in: text, range: all).map { $0.range.location }
        guard pipes.count >= 2 else { return [] }
        let head = NSRange(location: 0, length: pipes[0])
        let bodyStart = pipes[1] + 1
        var sections = sectionStarts(in: text, head: head, bodyStart: bodyStart, term: term)

        var readings: [PronunciationReading] = []
        var headReading: Int?
        var sectionReadings: [Int: Int] = [:]
        var nextOpening = 0
        var previousForm: (nextOpening: Int, section: SectionStart?)?
        for index in 0..<(pipes.count - 1) where index >= nextOpening {
            let opening = pipes[index]
            let contextStart = index == 0 ? 0 : pipes[index - 1] + 1
            let section = sections.last {
                $0.range.location >= contextStart && NSMaxRange($0.range) <= opening
            }
            let tailStart = section.map { NSMaxRange($0.range) } ?? contextStart
            let tail = text.substring(with: NSRange(location: tailStart, length: opening - tailStart))
            let ownsField = section != nil && tail.range(of: "^\(sectionFieldMatter)$",
                                                        options: .regularExpression) != nil
            let closesForm = previousForm?.nextOpening == index && tail.range(
                of: #"^\s*\)(?:\s*\[[^\]]*\])*\s*$"#, options: .regularExpression) != nil
            let note = section != nil || contextStart == bodyStart ? formNote(endingContext: tail) : nil
            var inferredSection: (start: SectionStart, hasBoundary: Bool)?
            if index != 0, !ownsField, !closesForm, note == nil {
                let context = NSRange(location: contextStart, length: opening - contextStart)
                inferredSection = sectionBeforeField(in: text, context: context, bodyStart: bodyStart,
                                                     followsOwnedField: index == nextOpening)
                guard inferredSection != nil else { continue }
            }
            let field = NSRange(location: opening + 1, length: pipes[index + 1] - opening - 1)
            let variants = pronunciationVariants(inField: text.substring(with: field))
            if let inferredSection {
                // A valid ASCII transcription can also be an example word.
                guard let variants,
                      inferredSection.hasBoundary || hasDistinctiveTranscription(variants) else { continue }
                sections.append(inferredSection.start)
            }
            nextOpening = index + 2
            if let note {
                previousForm = (nextOpening, section)
                if let variants { readings.append(PronunciationReading(kind: .form(note), variants: variants)) }
                continue
            }
            guard let variants else { continue }
            let owner = closesForm ? previousForm?.section : inferredSection?.start ?? section
            if let owner {
                sectionReadings[owner.range.location] = readings.count
            } else if index == 0 {
                headReading = readings.count
            } else {
                continue
            }
            readings.append(PronunciationReading(kind: .sections([]), variants: variants))
        }

        // Inflection fields have their own readings and leave the current section reading in place.
        var current = headReading
        var coresByReading: [Int: [String]] = [:]
        for section in sections.sorted(by: { $0.range.location < $1.range.location }) {
            current = sectionReadings[section.range.location] ?? current
            guard let current else { continue }
            for core in section.cores where !(coresByReading[current]?.contains(core) ?? false) {
                coresByReading[current, default: []].append(core)
            }
        }
        return readings.enumerated().map { index, reading in
            guard let cores = coresByReading[index] else { return reading }
            return PronunciationReading(kind: .sections(cores), variants: reading.variants)
        }
    }

    /// Groups the readings of one or more homograph entries: identical transcriptions merge, labelled
    /// with the parts of speech they cover; inflection notes keep their own groups after the readings.
    static func pronunciationGroups(fromEntries entries: [[PronunciationReading]]) -> [PronunciationGroup] {
        var sectionGroups: [(cores: [String], variants: [PronunciationVariant])] = []
        var formGroups: [PronunciationGroup] = []
        for reading in entries.joined() {
            switch reading.kind {
            case .sections(let cores):
                if let i = sectionGroups.firstIndex(where: { $0.variants == reading.variants }) {
                    for c in cores where !sectionGroups[i].cores.contains(c) { sectionGroups[i].cores.append(c) }
                } else {
                    sectionGroups.append((cores, reading.variants))
                }
            case .form(let note):
                let group = PronunciationGroup(label: note, variants: reading.variants)
                if !formGroups.contains(group) { formGroups.append(group) }
            }
        }
        let all = sectionGroups.map { PronunciationGroup(label: $0.cores.joined(separator: ", "), variants: $0.variants) }
            + formGroups
        if all.count == 1 { return [PronunciationGroup(label: "", variants: all[0].variants)] }
        return all
    }

    /// Groups of a single flattened entry (what `parse` stores on `Entry`).
    static func pronunciationGroups(inEntry raw: String) -> [PronunciationGroup] {
        pronunciationGroups(fromEntries: [pronunciationReadings(inEntry: raw)])
    }

    // MARK: - Scanning helpers

    private struct SectionStart {
        let range: NSRange
        let cores: [String]
    }

    private static let sectionQualifiers = "(?:(?:\(posQualifiers))\\s+)*"

    private static let sectionFieldMatter: String = {
        let form = #"[\p{L}\p{M}]+(?:[-’'][\p{L}\p{M}]+)*"#
        let inflections = #"(?:\s+\(\#(form)(?:(?:\s*,\s*(?:or\s+)?|\s+or\s+)\#(form))*\))?"#
        return #"\#(inflections)(?:\s+(?:un)?countable(?:\s+and\s+(?:un)?countable)?)?(?:\s+\d+)?(?:\s*\[[^\[\]|]*\])*\s*"#
    }()

    private static func hasDistinctiveTranscription(_ variants: [PronunciationVariant]) -> Bool {
        variants.contains { variant in
            variant.ipa.unicodeScalars.contains { scalar in
                guard !scalar.isASCII else { return false }
                let category = scalar.properties.generalCategory
                return category == .lowercaseLetter || category == .modifierLetter
            }
        }
    }

    /// A section label and its header matter must end at the opening pipe.
    private static func sectionBeforeField(in text: NSString, context: NSRange, bodyStart: Int,
                                           followsOwnedField: Bool) -> (start: SectionStart, hasBoundary: Bool)? {
        let pattern = #"(?<!\S)\#(sectionQualifiers)(\#(posWords))\b(?=\#(sectionFieldMatter)$)"#
        guard let match = matches(pattern, in: text, range: context).first else { return nil }
        let prefixRange = NSRange(location: context.location, length: match.range.location - context.location)
        let prefix = text.substring(with: prefixRange)
        let prefixIsBlank = prefix.allSatisfy(\.isWhitespace)
        let hasBoundary = (followsOwnedField && prefixIsBlank)
            || prefix.range(of: #"(?:[.!?)\]]|\R)\s*\z"#, options: .regularExpression) != nil
        // A stand-alone POS after an example separator can itself be an example field.
        guard hasBoundary || !prefixIsBlank else { return nil }
        // Articles and naming words attach the POS to the surrounding prose.
        guard hasBoundary || prefix.range(of: #"\b(?:a|an|the|as|word|term|label)\s*$"#,
                                          options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        let bodyPrefix = NSRange(location: bodyStart, length: match.range.location - bodyStart)
        var depth = 0
        for character in text.substring(with: bodyPrefix) {
            switch character {
            case "(", "[": depth += 1
            case ")", "]": depth = max(0, depth - 1)
            default: break
            }
        }
        guard depth == 0 else { return nil }
        let core = match.range(at: 1)
        return (SectionStart(range: core, cores: [text.substring(with: core)]), hasBoundary)
    }

    /// Where each part-of-speech section opens: lettered sections ("B. transitive verb"), the label in
    /// the head, the label right after the head transcription and monolingual sections that follow
    /// a sentence and open with a sense number or an inflection note.
    private static func sectionStarts(in text: NSString, head: NSRange, bodyStart: Int, term: String) -> [SectionStart] {
        let q = sectionQualifiers
        var starts: [SectionStart] = []
        func add(_ pattern: String, range: NSRange) {
            for m in matches(pattern, in: text, range: range) {
                let core = m.range(at: 1)
                guard !starts.contains(where: { $0.range.location == core.location }) else { continue }
                var cores = [text.substring(with: core)]
                var end = NSMaxRange(core)
                if m.numberOfRanges > 2, m.range(at: 2).location != NSNotFound {
                    let extras = m.range(at: 2)
                    end = NSMaxRange(extras)
                    for extra in text.substring(with: extras).components(separatedBy: ",") {
                        let e = extra.trimmingCharacters(in: .whitespaces)
                        if !e.isEmpty, !cores.contains(e) { cores.append(e) }
                    }
                }
                starts.append(SectionStart(range: NSRange(location: core.location, length: end - core.location),
                                           cores: cores))
            }
        }
        let label = splitHead(text.substring(with: head), term: term).label
        if !label.isEmpty {
            let labelRange = text.range(of: label, options: .backwards, range: head)
            if labelRange.location != NSNotFound {
                add(#"^\#(headUsageNotePattern)(?:[A-H]\.\s+)?\#(q)(\#(posWords))\b"#, range: labelRange)
            }
        }
        let body = NSRange(location: bodyStart, length: text.length - bodyStart)
        add("^\\s*(?:[A-H]\\.\\s+)?\(q)(\(posWords))\\b((?:\\s*,\\s*(?:\(posWords))\\b)*)", range: body)
        add("(?<![A-Za-z])[A-H]\\.\\s+\(q)(\(posWords))\\b", range: body)
        add("[.!?)\\]]\\s+\(q)(\(posWords))\\b(?=(?:\\s*\\[[^\\]]*\\])*\\s*(?:1\\s|\\())", range: body)
        return starts.sorted { $0.range.location < $1.range.location }
    }

    /// The inflection note a transcription field belongs to, when the text before it ends with one
    /// ("past tense, past participle read", "(past and past participle led").
    private static func formNote(endingContext context: String) -> String? {
        let ns = context as NSString
        guard let m = firstMatch(#"^(?:\s*\[[^\]]*\])*\s*\(?\s*((?:past|present participle|plural|comparative|superlative)\b[^()|①-⑳▸]*?)\s*$"#,
                                 in: ns) else { return nil }
        let note = ns.substring(with: m.range(at: 1))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return note.count <= 60 ? note : nil
    }

    private static func matches(_ pattern: String, in text: NSString, range: NSRange) -> [NSTextCheckingResult] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: text as String, range: range)
    }

    private static func firstMatch(_ pattern: String, in text: NSString) -> NSTextCheckingResult? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        return re.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length))
    }
}
