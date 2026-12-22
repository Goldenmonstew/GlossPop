import CoreServices
import Foundation

// The public lookup returns the first homograph only, and for an irregular form that is a bare reference: "left" gave
// "past tense, past participle → leave" and neither what "leave" means nor the left side, "axes" was only the tool, and
// "打" only the dozen (dá). The card's entry is put together from every record the same dictionary has for the term.
extension SystemDictionary {
    /// A record the dictionary returns for a term, by its own headword; a Chinese one comes with its pinyin ("便宜",
    /// "piányi").
    struct Record: Equatable, Sendable {
        let name: String
        let text: String
        var pinyin = ""
    }

    /// The entry a card shows for `term`. Blocking dictionary work. `ignoringAccents` also tries the word without its
    /// accents ("smörgåsbord"); not for text in another language, where "für" would become "fur".
    static func fullEntry(for term: String, ignoringAccents: Bool = false) -> Entry? {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        let plain = ignoringAccents ? t.folding(options: .diacriticInsensitive, locale: nil) : t
        guard let (raw, key) = rawText(for: t) ?? (plain == t ? nil : rawText(for: plain)), let entry = parse(raw: raw, term: key) else { return nil }
        let records = DictionaryRecords.shared?.records(for: key, publicText: raw) ?? [Record(name: key, text: raw)]
        return fullEntry(entry, text: raw, term: key, records: records) { word in
            guard let (raw, key) = rawText(for: word) else { return [] }
            return DictionaryRecords.shared?.records(for: key, publicText: raw) ?? [Record(name: key, text: raw)]
        }
    }

    /// `records` are what the dictionary has for `term`, with `text`, that of `entry`, among them; `referenced` returns
    /// those of another headword.
    static func fullEntry(
        _ entry: Entry, text: String, term: String, records: [Record], referenced: (String) -> [Record]
    ) -> Entry {
        if term.range(of: #"^\p{script=Han}+$"#, options: .regularExpression) != nil {
            return fullChineseEntry(entry, term: term, records: records, referenced: referenced)
        }
        let own = ownRecords(records, of: term, first: text)
        var sections: [Section] = [], shown: Set<String> = []
        for record in own {
            guard let homograph = parse(raw: record.text, term: term) else { continue }
            var body = homograph.body, isReference = false
            if let reference = reference(in: body), let target = target(of: reference, in: referenced(reference.headword)),
               let meaning = parse(raw: target, term: reference.headword)?.body, self.reference(in: meaning) == nil {
                // Next to other homographs only its senses, so that those are not pages further down.
                body = (reference.note.isEmpty ? "" : reference.note + " ") + "→ " + reference.headword + "\n"
                    + (own.count > 1 ? outline(of: meaning) : brief(meaning))
                shown.insert(phraseNorm(reference.headword))
                isReference = true
            } else {
                let meanings = meanings(behind: body, referenced: referenced)
                body += joined(meanings, isOnly: own.count == 1)
                shown.formUnion(meanings.map { phraseNorm($0.head) })
            }
            sections.append(Section(head: term, number: homographNumber(of: record.text, headword: term), body: body, isReference: isReference))
        }
        let bases = records.compactMap { record -> (head: String, text: String)? in
            guard !own.contains(record), let head = heads(of: record, term: term).first, !head.hasPrefix("-"),
                  !shown.contains(phraseNorm(head)), isForm(term, of: head, entry: record.text, comparisons: own.isEmpty) else { return nil }
            return (head, record.text)
        }
        if sections.contains(where: { !$0.isReference }) { return assembled(entry, sections, pointing: bases.map(\.head)) }
        var first: Entry?
        for base in bases {
            guard let parsed = parse(raw: base.text, term: base.head) else { continue }
            if first == nil { first = parsed }
            let body = parsed.body + joined(meanings(behind: parsed.body, referenced: referenced), isOnly: bases.count == 1)
            sections.append(Section(head: "→ " + base.head, number: homographNumber(of: base.text, headword: base.head), body: body, isReference: true))
        }
        if sections.isEmpty {
            // Found under another name: "TM" for "™".
            let body = entry.body + joined(meanings(behind: entry.body, referenced: referenced), isOnly: true)
            sections = [Section(head: term, number: nil, body: body, isReference: false)]
        }
        // A redirected card is headed by its first entry already ("→ axe").
        return assembled(own.isEmpty ? first ?? entry : entry, sections, pointing: [])
    }

    /// The entries of the words `body` only equates its own with: "US = colour" says nothing to who does not know the
    /// other word.
    private static func meanings(behind body: String, referenced: (String) -> [Record]) -> [(head: String, body: String)] {
        let words = equivalents(in: body).prefix(3)
        return words.compactMap { word in
            guard let target = target(of: (note: "", headword: word.headword, number: word.number), in: referenced(word.headword)),
                  let meaning = parse(raw: target, term: word.headword)?.body, reference(in: meaning) == nil,
                  equivalents(in: meaning).isEmpty else { return nil }
            // "= mould1, mould2"
            let isRepeated = words.filter { $0.headword == word.headword }.count > 1
            return (word.headword + (isRepeated ? word.number.map(superscript) ?? "" : ""), meaning)
        }
    }

    private static func joined(_ meanings: [(head: String, body: String)], isOnly: Bool) -> String {
        meanings.map { meaning in
            let senses = outline(of: meaning.body)
            // Some entries are told by their only example ("noun ▸ the United States 美国").
            let isTold = !isOnly && (classifyLine(senses) != .posHeader || senses.contains(where: \.isNewline) || senses.count > 30)
            return "\n\n→ " + meaning.head + "\n" + (isTold || meanings.count > 2 ? senses : brief(meaning.body))
        }.joined()
    }

    /// The records of `term` itself: those with its very case, when there are any ("led" is not "LED", "US" is not
    /// "us"); a word with only its first letter capitalised may just open a sentence, so "Left" is "left" as well.
    static func ownRecords(_ records: [Record], of term: String, first text: String) -> [Record] {
        // A suffix ("-travelled") is not the word, though it is spelt like it.
        let own = records.filter { record in
            heads(of: record, term: term).contains { phraseNorm($0) == phraseNorm(term) && $0.hasPrefix("-") == term.hasPrefix("-") }
        }
        let exact = own.filter { heads(of: $0, term: term).contains(term) }
        let chosen = exact.isEmpty || opensSentence(term) ? own : exact
        return chosen.filter { $0.text == text } + chosen.filter { $0.text != text }
    }

    /// Whether only the first letter of `word` is a capital, as at the start of a sentence.
    private static func opensSentence(_ word: String) -> Bool {
        word.first?.isUppercase == true && word.dropFirst() == word.dropFirst().lowercased()
    }

    private struct Section {
        let head: String
        let number: Int?
        let body: String
        let isReference: Bool
    }

    /// One entry whose body holds every section, each under its own heading when there are several.
    private static func assembled(_ entry: Entry, _ sections: [Section], pointing: [String]) -> Entry {
        guard let first = sections.first else { return entry }
        var body = first.body
        if sections.count > 1 {
            let repeated = Dictionary(grouping: sections, by: \.head).filter { $1.count > 1 }.keys
            let isRedirect = first.head.hasPrefix("→ ")
            body = sections.enumerated().map { index, section in
                let position = sections[...index].filter { $0.head == section.head }.count
                let heading = section.head + (repeated.contains(section.head) ? superscript(section.number ?? position) : "")
                return isRedirect && index == 0 && !repeated.contains(section.head) ? section.body : heading + "\n" + section.body
            }.joined(separator: "\n\n")
        }
        var seen: Set<String> = []
        let names = pointing.filter { seen.insert($0).inserted }
        if !names.isEmpty { body += "\n\n→ " + names.joined(separator: ", ") }
        guard body != entry.body else { return entry }
        return Entry(headword: entry.headword, pronunciation: entry.pronunciation, body: body,
                     hasCJK: body.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }, pronunciations: entry.pronunciations)
    }

    /// An entry behind a reference in full, unless it runs to pages ("went" leads to the whole of "go").
    private static func brief(_ body: String) -> String {
        body.split(separator: "\n").count <= 80 ? body : outline(of: body, limit: 40)
    }

    /// The senses of an entry without its examples and phrases, at most `limit` lines.
    static func outline(of body: String, limit: Int = 12) -> String {
        var lines: [String] = []
        for line in body.split(separator: "\n").map(String.init) {
            switch classifyLine(line) {
            case .example: continue
            case .sectionHeader: return lines.joined(separator: "\n")
            case .posHeader, .sense, .plain:
                guard lines.count < limit else { return (lines + ["…"]).joined(separator: "\n") }
                lines.append(line)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Every reading of a Chinese word, the current ones first: "便宜 piányi" (cheap) before the literary "便宜 biànyí".
    private static func fullChineseEntry(
        _ entry: Entry, term: String, records: [Record], referenced: (String) -> [Record]
    ) -> Entry {
        let own = records.filter { $0.name == term }.compactMap { record in
            parse(raw: record.text, term: term).map { withPinyin(record.pinyin, in: $0) }
        }
        guard own.count > 1 else {
            let entry = own.first ?? entry
            guard let word = chineseReference(in: entry.body), let target = referenced(word).first(where: { $0.name == word }),
                  let meaning = parse(raw: target.text, term: word), chineseReference(in: meaning.body) == nil else { return entry }
            return Entry(headword: entry.headword, pronunciation: entry.pronunciation, body: "→ " + word + "\n" + meaning.body, hasCJK: true)
        }
        func rank(_ body: String) -> Int {
            let text = withoutTraditionalForm(body)
            if text.range(of: "^\\s*(?:(?:\(posWords))\\s*)?→", options: .regularExpression) != nil { return 2 }
            return text.range(of: #"^[^①\n]{0,60}\b(literary|archaic|dated|dialect|historical)\b"#, options: .regularExpression) != nil ? 1 : 0
        }
        let sorted = own.enumerated().sorted { (rank($0.element.body), $0.offset) < (rank($1.element.body), $1.offset) }.map(\.element)
        var seen: Set<String> = []
        let readings = sorted.filter { rank($0.body) < 2 }.map(\.pronunciation).filter { !$0.isEmpty && seen.insert($0).inserted }
        return Entry(
            headword: entry.headword, pronunciation: readings.isEmpty ? entry.pronunciation : readings.joined(separator: " / "),
            body: sorted.enumerated().map { index, reading in
                term + superscript(index + 1) + (reading.pronunciation.isEmpty ? "" : " " + reading.pronunciation) + "\n" + reading.body
            }.joined(separator: "\n\n"), hasCJK: true
        )
    }

    /// "（瞭）" on the first line only says how the word is written in Traditional Chinese.
    private static func withoutTraditionalForm(_ body: String) -> String {
        body.replacingOccurrences(of: #"^（[^）]{1,8}）\s*"#, with: "", options: .regularExpression)
    }

    /// A neutral-tone reading has no tone mark to tell it from an English word, so "了 le auxiliary …" keeps it in its
    /// text; the record's own pinyin says that it is one.
    private static func withPinyin(_ pinyin: String, in entry: Entry) -> Entry {
        guard entry.pronunciation.isEmpty, !pinyin.isEmpty else { return entry }
        var lines = entry.body.components(separatedBy: "\n")
        if let index = lines.firstIndex(where: { $0 == pinyin || $0.hasPrefix(pinyin + " ") }), index < 2 {
            lines[index] = String(lines[index].dropFirst(pinyin.count)).trimmingCharacters(in: .whitespaces)
        }
        return Entry(headword: entry.headword, pronunciation: pinyin, body: lines.filter { !$0.isEmpty }.joined(separator: "\n"), hasCJK: entry.hasCJK)
    }

    /// The word behind an entry that only names it: "noun → 高速铁路ɡāosù tiělù"; not the word an entry with a meaning
    /// of its own adds ("verb know clearly → 明白").
    static func chineseReference(in body: String) -> String? {
        let text = withoutTraditionalForm(body)
        let pattern = "^(?:(?:\(posWords))\\s*)?→\\s*(\\p{script=Han}{1,12})(?![\\p{script=Han},，、])[^\\p{script=Han},]*$"
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(match.range(at: 1), in: text).map { String(text[$0]) }
    }

    /// The reference that is all `body` says: "past tense → go A, B", "past participle → spell3" or, in the
    /// monolingual dictionary, "plural form of mouse."; nil for a body with a meaning of its own. Letters after an
    /// inflected form's word name its sections; after another label they belong to the word ("noun → vitamin B").
    static func reference(in body: String) -> (note: String, headword: String, number: Int?)? {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 120, !text.contains("\n"), !text.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) else { return nil }
        for pattern in [
            #"^([^→]{0,80}?)\s*→\s*([\p{Latin}'’ -]+?)\s?(\d{1,2})?(?:\s+[A-H](?:,\s*[A-H])*)?\.?$"#,
            #"^((?:(?:past|present|tense|participle|plural|singular|form|comparative|superlative|variant|alternative|another|spelling|term|third|person|and|North|American|US|British),? )+(?:of|for)) ([\p{Latin}'’-]+?)(\d{1,2})?\.$"#,
        ] {
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let note = Range(match.range(at: 1), in: text), let word = Range(match.range(at: 2), in: text) else { continue }
            let number = Range(match.range(at: 3), in: text).flatMap { Int(text[$0]) }
            let label = String(text[note])
            let isInflection = label.isEmpty || label.range(of: #"past|participle|plural|present|comparative|superlative|singular|tense"#, options: .regularExpression) != nil
            let name = isInflection || number != nil ? String(text[word]) : text[word.lowerBound...].trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            return (label, name.trimmingCharacters(in: .whitespaces), number)
        }
        return nil
    }

    /// The words an entry equates its own with when that is all it says: "noun, transitive verb US = colour", or
    /// "A. noun = detoxification" and "B. verb = detoxify"; none for an entry with a meaning.
    static func equivalents(in body: String) -> [(headword: String, number: Int?)] {
        guard body.count <= 300, body.contains("="), !body.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) else { return [] }
        // "noun", "B. transitive verb", or "TM abbreviation" for an entry found under "™"
        let label = #"^(?:[^\s=]{1,12}\s+(?=abbreviation\b))?(?:(?:[A-H]\.|\#(posWords)|\#(posQualifiers)|or|and|plural|uncountable|countable|attributive|predicative|informal|formal|"#
            + #"literary|technical|dated|British, \p{Latin}+ US|British|US|mainly|also),?\s*)+(?:\b(?:BrE|AmE)\b.*)?$"#
        var words: [(headword: String, number: Int?)] = []
        for line in body.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            // "abbreviation = application 5", "noun ① = baloney"
            guard let sign = line.range(of: #"^(?:[A-H]\.\s)?[^=→.!?]{0,90}=\s*(?=[\p{Latin}'’0-9 ,-]+\.?$)"#, options: .regularExpression) else {
                guard line.range(of: label, options: .regularExpression) != nil else { return [] }
                continue
            }
            for word in line[sign.upperBound...].split(separator: ",") {
                let spelling = word.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
                let headword = spelling.replacingOccurrences(of: #"\s?\d{0,2}(?:\s+[A-H]\d{0,2})?$"#, with: "", options: .regularExpression)
                let number = spelling.range(of: #"(?<=\p{L})\s?\d{1,2}(?=$|\s)"#, options: .regularExpression)
                    .flatMap { Int(spelling[$0].trimmingCharacters(in: .whitespaces)) }
                if !headword.isEmpty, !words.contains(where: { $0 == (headword, number) }) { words.append((headword, number)) }
            }
        }
        return words
    }

    private static func target(of reference: (note: String, headword: String, number: Int?), in records: [Record]) -> String? {
        let own = records.filter { heads(of: $0, term: reference.headword).contains(reference.headword) }.map(\.text)
        return own.first { homographNumber(of: $0, headword: reference.headword) == reference.number } ?? own.first
    }

    /// The headwords a record prints before its transcription, without region labels: "axe, US ax" is "axe" and "ax".
    /// A record without a transcription ("WHO abbreviation World Health Organization.") goes by its name.
    static func heads(of record: Record, term: String) -> [String] {
        guard let head = record.text.components(separatedBy: " | ").first, head != record.text else {
            guard record.text.hasPrefix(record.name) else { return [] }
            // Not the "ear" of "ear, nose, and throat"; "ml, mL" are two spellings.
            let rest = record.text.dropFirst(record.name.count)
            let goesOn = rest.first.map { $0.isLetter || "-'’".contains($0) } == true
                || rest.range(of: #"^,[^,|]+,\s+(?:and|&)\s"#, options: .regularExpression) != nil
            return goesOn && record.name.last.map { InputClassifier.isLatinScript(String($0)) } == true ? [] : [record.name]
        }
        let headword = splitHead(head, term: term).headword
        // "ear, nose, and throat" is one phrase, "email, e-mail" two spellings.
        guard headword.range(of: #",\s+(?:and|&)\s"#, options: .regularExpression) == nil else { return [headword] }
        return headword.split(separator: ",").map {
            $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: #"^(?:US|British|also|or)\s+"#, with: "", options: .regularExpression)
        }
    }

    /// Whether `term` is a form of `base`: a regular one, or one that the entry names as a form before its first sense
    /// ("past tense, past participle left"). The search also returns words that merely sound or look alike. The
    /// comparison of an adjective counts only with `comparisons`: "number" is seldom the comparative of "numb".
    static func isForm(_ term: String, of base: String, entry text: String, comparisons: Bool = true) -> Bool {
        let t = term.lowercased(), b = base.lowercased()
        // "US" is not the plural of "U", nor "AIDS" of "aid".
        guard t != b, b.count > 1, !(term.count > 1 && term == term.uppercased() && base != base.uppercased()), let last = b.last else { return false }
        var forms = ["s", "es", "ing"].map { b + $0 }
        if b.count > 2 {
            forms += last == "e" ? [b + "d", String(b.dropLast()) + "ing"] : [b + "ed", b + String(last) + "ed", b + String(last) + "ing"]
            if comparisons { forms += last == "e" ? [b + "r", b + "st"] : [b + "er", b + "est", b + String(last) + "er", b + String(last) + "est"] }
            if last == "y" { forms += ["ies", "ied"].map { String(b.dropLast()) + $0 } + (comparisons ? ["ier", "iest"].map { String(b.dropLast()) + $0 } : []) }
            if last == "c" { forms += ["ked", "king"].map { b + $0 } }
        }
        if forms.contains(t) { return true }
        // Without the transcriptions, where "lid" is how American says "lead".
        let opening = String(text.prefix(320)).components(separatedBy: "①")[0].replacingOccurrences(of: #"\|[^|]*\|"#, with: " ", options: .regularExpression)
        let word = "(?<![\\p{L}-])" + NSRegularExpression.escapedPattern(for: t) + "(?![\\p{L}-])"
        return ["\\b(?:past|participle|plural|comparative|superlative|singular|tense)\\b[^.:]{0,60}?" + word, "^[^.:]{0,60}\\([^().:]{0,60}" + word].contains {
            opening.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    /// 2 for "left 2 | …"; nil for a headword without homographs.
    static func homographNumber(of text: String, headword: String) -> Int? {
        guard let head = text.components(separatedBy: " | ").first, head.lowercased().hasPrefix(headword.lowercased() + " ") else { return nil }
        return head.dropFirst(headword.count + 1).split(separator: " ").first.flatMap { Int($0) }
    }

    /// "¹" for 1, as dictionaries number homographs.
    static func superscript(_ number: Int) -> String {
        String(String(number).compactMap { $0.wholeNumberValue.map { Array("⁰¹²³⁴⁵⁶⁷⁸⁹")[$0] } })
    }

    // MARK: Finding the text

    /// The dictionaries' text for `term` and the spelling it was found under.
    static func rawText(for term: String) -> (text: String, key: String)? {
        guard !term.isEmpty else { return nil }
        for key in [term] + plainerSpellings(of: term) {
            guard let raw = publicText(for: key) else { continue }
            let heads = heads(of: Record(name: key, text: raw), term: key), head = heads.first ?? key
            // "re-sign" (sign again) brings back "resign", another word.
            if key.lowercased().hasPrefix("re-"), head.lowercased() == key.lowercased().replacingOccurrences(of: "-", with: "") {
                if let exact = DictionaryRecords.shared?.exactText(for: key) { return (exact, key) }
                if otherWordsWithoutHyphen.contains(head.lowercased()) { return nil }
            }
            // "travelled" brings back the suffix "-travelled" first, and "US" might bring back "us".
            let isSuffix = head.hasPrefix("-") && !key.hasPrefix("-")
            if isSuffix || (!opensSentence(key) && !heads.contains(key) && heads.contains(where: { $0.caseInsensitiveCompare(key) == .orderedSame })),
               let records = DictionaryRecords.shared?.records(for: key, publicText: raw),
               let better = betterRecord(than: raw, for: key, in: records, orForm: isSuffix) {
                return (better, key)
            }
            return (raw, key)
        }
        return nil
    }

    /// The record spelt with the very case of `key`; for a suffix also the word in another case, or one that `key` is
    /// a form of.
    static func betterRecord(than raw: String, for key: String, in records: [Record], orForm: Bool) -> String? {
        let others = records.filter { $0.text != raw }
        if let exact = others.first(where: { heads(of: $0, term: key).contains(key) }) { return exact.text }
        guard orForm else { return nil }
        return others.first { record in
            guard let head = heads(of: record, term: key).first, !head.hasPrefix("-") else { return false }
            return head.caseInsensitiveCompare(key) == .orderedSame || isForm(key, of: head, entry: record.text)
        }?.text
    }

    /// Words that are other words than those written with a hyphen after "re"; "re-open" is only "reopen".
    private static let otherWordsWithoutHyphen: Set<String> = [
        "resign", "recover", "reform", "recreate", "represent", "resent", "resort", "remark", "repress", "release", "react", "recount",
        "restore", "retire", "retreat", "reserve", "reside", "rebound", "relay", "resolve", "redress", "refuse", "reprove", "recede",
    ]

    /// Spellings to try when the dictionaries do not know the one given: letters copied from formulas ("𝛼") and old
    /// prints ("Congreſs"), ligatures ("encyclopædia"), a diaeresis that only parts two vowels ("coöperate") and
    /// Traditional Chinese ("電腦"), which they file under the Simplified form. Other accents stay: "für" is not "fur".
    static func plainerSpellings(of term: String) -> [String] {
        if term.range(of: #"^\p{script=Han}+$"#, options: .regularExpression) != nil {
            return term.applyingTransform(StringTransform("Hant-Hans"), reverse: false).map { $0 == term ? [] : [$0] } ?? []
        }
        let letters = String(String.UnicodeScalarView(term.unicodeScalars.flatMap { scalar -> [Unicode.Scalar] in
            (0x1D400...0x1D7FF).contains(scalar.value) || scalar.value == 0x17F ? Array(String(scalar).precomposedStringWithCompatibilityMapping.unicodeScalars) : [scalar]
        }))
        let apart = [("æ", "ae"), ("œ", "oe"), ("Æ", "Ae"), ("Œ", "Oe")].reduce(letters) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        let parted = [("ä", "a"), ("ë", "e"), ("ï", "i"), ("ö", "o"), ("ü", "u")].reduce(apart.precomposedStringWithCanonicalMapping) {
            $0.replacingOccurrences(of: "(?<=[aeiou])" + $1.0, with: $1.1, options: .regularExpression)
        }
        var seen: Set<String> = [term]
        return [letters, apart, parted].filter { seen.insert($0).inserted }
    }

    private static func publicText(for term: String) -> String? {
        guard let raw = DCSCopyTextDefinition(nil, term as CFString, CFRangeMake(0, term.utf16.count))?.takeRetainedValue() as String?,
              !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return raw
    }
}
