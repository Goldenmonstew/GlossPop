import CoreServices
import Foundation

// macOS built-in dictionary lookup (DictionaryServices) — instant (~1–30ms), offline, no LLM. Uses whatever
// dictionaries the user has enabled in Dictionary.app; if a 简体中文-English dictionary is enabled the result
// is bilingual, otherwise it's the monolingual (e.g. Oxford English) entry.
enum SystemDictionary {
    struct Entry: Sendable {
        let headword: String
        let pronunciation: String
        let body: String        // the definition text (everything after headword | pron)
        let hasCJK: Bool        // true if the entry contains Chinese — used to nudge enabling a CN dictionary
        /// IPA readings of this entry only (other homographs: `pronunciationGroups(for:)`). Empty for
        /// pinyin and for entries without IPA.
        var pronunciations: [PronunciationGroup] = []
    }

    /// Look up a term. nil when it isn't in any enabled dictionary (caller falls back to the LLM).
    static func lookup(_ term: String) -> Entry? {
        guard let (raw, key) = rawText(for: term.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return parse(raw: raw, term: key)
    }

    /// Whether the active dictionaries know all of `text` as one term: a word, a hyphenated compound, a phrasal
    /// verb or an idiom ("check-in", "give up", "call it a day"), not just its first word.
    static func isTerm(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = DCSGetTermRangeInString(nil, text as CFString, 0)
        return range.location == 0 && range.length == text.utf16.count
    }

    /// Parse one DCS raw entry string (separated out so tests can feed captured fixtures without DCS).
    static func parse(raw: String, term t: String) -> Entry? {
        let hasCJK = raw.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        // Standard Oxford-style layout: "headword | pron | POS definition…". Split on the FIRST two " | "
        // only (definitions themselves contain " | " between examples).
        let parts = raw.components(separatedBy: " | ")
        if parts.count == 1 || isPipeInBody(parts) {
            // 汉英 / CJK layouts have NO " | " separators — the whole entry is one run-on string
            // ("学习 xuéxí verb ① …"). parts.first would render the ENTIRE entry as the bold headline
            // AND duplicate it in the body. Use the term as the headword and strip it from the body.
            var rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // Same phrase guard as the piped layout: a spaced phrase whose pipe-less entry
            // doesn't OPEN with the phrase itself is a first-word sub-term hit → miss, let AI handle it.
            if t.contains(where: { $0 == " " }), !rest.hasPrefix(t),
               !phraseNorm(rest).hasPrefix(phraseNorm(t)) { return nil }
            if rest.hasPrefix(t) {
                rest = String(rest.dropFirst(t.count)).trimmingCharacters(in: .whitespaces)
            }
            // "了 2 （瞭） liǎo verb …": a homograph number and the traditional form come before the pinyin.
            var traditional = ""
            if let lead = rest.range(of: #"^(?:\d{1,2}\s+)?(?:（[^）]{1,8}）\s*)?(?=\S)"#, options: .regularExpression), !lead.isEmpty,
               t.range(of: #"^\p{script=Han}+$"#, options: .regularExpression) != nil {
                traditional = String(rest[lead]).trimmingCharacters(in: CharacterSet(charactersIn: "0123456789 "))
                rest = String(rest[lead.upperBound...])
            }
            // Leading pinyin tokens (e.g. "xuéxí", "rénɡōnɡ zhìnénɡ", "yījǔ-liǎnɡdé") → pronunciation.
            // Pinyin always carries a non-ASCII letter (tone mark / ɡ), which keeps English body words
            // ("verb", "idiom", "kill") and CJK from being eaten.
            var pron: [String] = []
            var tokens = rest.split(separator: " ", omittingEmptySubsequences: true)
            while let tok = tokens.first, pron.count < 4, isPinyinToken(String(tok)) {
                pron.append(String(tok)); tokens.removeFirst()
            }
            let body = pron.isEmpty ? rest : tokens.joined(separator: " ")
            return Entry(headword: t, pronunciation: pron.joined(separator: " "),
                         body: (traditional.isEmpty ? "" : traditional + "\n") + formatBody(body), hasCJK: hasCJK)
        }
        let (headword, headLabel, usage) = splitHead(parts[0], term: t)
        // Phrase guard: for a multi-word term, DCS often returns just the FIRST word's entry. That's a
        // sub-term hit, not the phrase — treat it as a miss so AI / translation handles the phrase.
        // Lenient compare: trailing punctuation, curly vs straight apostrophes, case, diacritics
        // and whitespace runs must NOT reject a legitimate phrase hit.
        // "et cetera, etcetera" is an entry for either.
        if t.contains(where: { $0 == " " }), isRedirect(headword: headword, from: t) { return nil }
        var pron = parts.count >= 3 ? parts[1] : ""
        var rawBody = parts.count >= 3 ? parts[2...].joined(separator: " | ")
                    : (parts.count == 2 ? parts[1] : raw)
        if !headLabel.isEmpty {
            if let inflection = leadingInflection(headLabel: headLabel, parts: parts) {
                pron = inflection.pronunciation
                rawBody = inflection.body
            } else {
                // "record A. noun | pron | …": the part of speech opens the body as its section header.
                rawBody = headLabel + " " + rawBody
            }
        }
        let readings = pronunciationReadings(inEntry: raw, term: t)
        return Entry(headword: headword, pronunciation: pron,
                     body: (usage.isEmpty ? "" : usage + "\n") + formatLookupBody(rawBody, term: t), hasCJK: hasCJK,
                     pronunciations: pronunciationGroups(fromEntries: [readings]))
    }

    /// An entry with no transcription whose definition happens to contain " | " between examples ("@ symbol … 2 at,
    /// used for a price per item: 3 pens @ £1 each | a room @ £80 a night"): its first field runs on into the
    /// definition instead of ending after the headword, and the second is no transcription.
    static func isPipeInBody(_ parts: [String]) -> Bool {
        parts.count >= 2 && parts[0].count > 60 && pronunciationVariants(inField: parts[1]) == nil
    }

    static let headUsageNotePattern = #"(?:\([^()|]+\)\s+)?"#

    /// Labels of register the bilingual dictionary prints behind a headword: "detox informal", "rehash informal derogatory",
    /// "overvote US English". Not "rare", "slang" or "British", which end headwords of their own ("medium rare").
    private static let headRegisters: String = {
        let label = "(?:mainly\\s+|chiefly\\s+)?(?:informal|formal|literary|technical|dated|archaic|derogatory|humorous|euphemistic|poetic|US(?:\\s+English)?)"
        return "\(label)(?:,?\\s+\(label))*"
    }()

    /// Splits the text before the first " | " into the headword and what follows it: a homograph
    /// number is dropped, and a part-of-speech label is returned with its preceding usage note, or the letter of the
    /// section alone ("approximate A."). Labels of register in front of it and other spellings come as `usage`.
    /// Prefer the printed term before interpreting any numbers or parts of speech as suffixes.
    static func splitHead(_ head: String, term: String) -> (headword: String, label: String, usage: String) {
        let h = head.trimmingCharacters(in: .whitespaces)
        let norm = phraseNorm(term)
        if !term.isEmpty, phraseNorm(h) == norm { return (h, "", "") }
        if let pair = spellingPair(in: h, term: norm) { return pair }
        // The labels a head may end with: groups 1 to 3 are the register, the part of speech and a lone letter.
        let labels = #"(?:(\#(headRegisters))(?:\s+|$))?(?:(\#(headUsageNotePattern)(?:[A-H]\.\s+)?(?:(?:\#(posQualifiers))\s+)*(?:\#(posWords))\b.*)|([A-H]\.))?$"#
        func groups(_ match: NSTextCheckingResult, in text: NSString, from first: Int) -> (label: String, usage: String) {
            func group(_ index: Int) -> String {
                match.range(at: index).location == NSNotFound ? "" : text.substring(with: match.range(at: index))
            }
            return (group(first + 1) + group(first + 2), group(first))
        }
        if !norm.isEmpty, let suffixPattern = try? NSRegularExpression(pattern: #"^(?:\d{1,2}(?:\s+|$))?"# + labels) {
            for word in h.split(whereSeparator: { $0.isWhitespace }).dropFirst() {
                let prefix = String(h[..<word.startIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                // "axe, US ax" is a list of spellings.
                guard phraseNorm(prefix) == norm, !prefix.hasSuffix(",") else { continue }
                let suffix = String(h[word.startIndex...]) as NSString
                guard let match = suffixPattern.firstMatch(in: suffix as String,
                                                           range: NSRange(location: 0, length: suffix.length))
                else { continue }
                let (label, usage) = groups(match, in: suffix, from: 1)
                return (prefix, label, usage)
            }
        }
        // The entry of another form of the term ("approximated").
        let ns = h as NSString
        guard let re = try? NSRegularExpression(pattern: #"^(.+?)(?:\s+\d{1,2})?(?:\s+|$)"# + labels),
              let m = re.firstMatch(in: h, range: NSRange(location: 0, length: ns.length)) else {
            return (h, "", "")
        }
        let (label, usage) = groups(m, in: ns, from: 2)
        return (ns.substring(with: m.range(at: 1)), label, usage)
    }

    /// A headword printed with its other spelling, "flavour British, flavor US" or "kilogram (British also) kilogramme":
    /// the one the term is, or the first for a form of either.
    private static func spellingPair(in head: String, term: String) -> (headword: String, label: String, usage: String)? {
        let text = head as NSString
        let label = #"(?:\s+((?:[A-H]\.\s+)?(?:(?:\#(posQualifiers))\s+)*(?:\#(posWords))\b.*|[A-H]\.))?$"#
        for pattern in [
            #"^([^,(]+?)(?:\s+\d{1,2})?\s+(British,\s+([^,(]+?)\s+US)"# + label,
            #"^([^,(]+?)\s+(\((?:mainly |also )?(?:British|US)(?: also)?\)\s+(?!(?:\#(posQualifiers)|\#(posWords))\b|[A-H]\.)([^\s,(]+))"# + label,
        ] {
            guard let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: head, range: NSRange(location: 0, length: text.length)) else { continue }
            func group(_ index: Int) -> String {
                match.range(at: index).location == NSNotFound ? "" : text.substring(with: match.range(at: index))
            }
            return phraseNorm(group(3)) == term ? (group(3), group(4), group(1) + " " + group(2)) : (group(1), group(4), group(2))
        }
        return nil
    }

    /// Monolingual Oxford prints an inflection's transcription before the headword's own:
    /// "read verb (past and past participle read | rɛd |) [with object] | riːd | 1 …". Returns the
    /// headword's transcription and a body that keeps the inflection inside its section header.
    private static func leadingInflection(headLabel: String, parts: [String])
        -> (pronunciation: String, body: String)? {
        guard headLabel.filter({ $0 == "(" }).count > headLabel.filter({ $0 == ")" }).count,
              parts.count >= 4,
              let close = parts[1].range(of: " |)") else { return nil }
        let inflection = String(parts[1][..<close.lowerBound])
        let afterClose = String(parts[1][close.upperBound...])
        guard pronunciationVariants(inField: inflection) != nil,
              pronunciationVariants(inField: parts[2]) != nil else { return nil }
        let header = headLabel + " | " + inflection + " |)" + afterClose
        return (parts[2], header + " " + parts[3...].joined(separator: " | "))
    }

    /// Lenient phrase comparison: case/diacritic folded, curly→straight apostrophe, edge punctuation
    /// trimmed, internal whitespace collapsed ("Ice  cream." matches headword "ice cream").
    static func phraseNorm(_ s: String) -> String {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return folded.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Whether the dictionary answered `term` with a different entry's headword (e.g. "ordering" →
    /// "order"). A comma-separated headword is not a redirect when any comma-separated component
    /// matches `term` under `phraseNorm`, covering spelling-variant lists ("email, e-mail",
    /// "crêpe, crepe") and "Surname, Forenames" biography entries ("Nehru, Jawaharlal").
    static func isRedirect(headword: String, from term: String) -> Bool {
        let normalizedHeadword = phraseNorm(headword)
        let normalizedTerm = phraseNorm(term)
        guard !normalizedHeadword.isEmpty, !normalizedTerm.isEmpty else { return false }
        if normalizedHeadword == normalizedTerm { return false }
        // "behaviour, US behavior" is an entry for "behavior" too.
        return !headword.split(separator: ",").contains {
            let spelling = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return phraseNorm(spelling) == normalizedTerm
                || phraseNorm(spelling.replacingOccurrences(of: #"^(?:US|British|also|or)\s+"#, with: "", options: .regularExpression)) == normalizedTerm
        }
    }

    /// Pinyin (or zhuyin-ish romanization) token: pure letters/hyphen/apostrophe with at least one
    /// NON-ASCII letter (tone marks, ɡ) — never a plain English word and never CJK.
    private static func isPinyinToken(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 24 else { return false }
        var hasNonASCIILetter = false
        for scalar in s.unicodeScalars {
            if (0x4E00...0x9FFF).contains(scalar.value) { return false }            // CJK → body, stop
            if scalar.properties.isAlphabetic {
                if !scalar.isASCII { hasNonASCIILetter = true }
            } else if scalar.value != 0x2D, scalar.value != 0x27, scalar.value != 0x2019 { // - ' ’
                return false
            }
        }
        return hasNonASCIILetter
    }

    private static func formatLookupBody(_ raw: String, term: String) -> String {
        let body = term.range(of: hanCharacterPattern, options: .regularExpression) == nil
            ? removingTranslationPinyin(from: raw) : raw
        return formatBody(body)
    }

    private static let hanCharacterPattern = #"\p{Han}\p{M}*"#
    private static let fullWidthPinyinPunctuation = Set("…，。！？；：、“”‘’《》〈〉「」『』【】（）")
    private static let chineseTextPunctuation = fullWidthPinyinPunctuation.union("()/·—～－")
    private static let pinyinPartSeparators = Set("'’-·…/()（）")
    private static let spacedASCIIPunctuation: Set<Substring> = [",", "!", "?"]
    private static let letteredSections: Set<Substring> = ["A.", "B.", "C.", "D.", "E.", "F.", "G.", "H."]

    /// Removes the pinyin printed after each Chinese gloss of an English–Chinese entry. A run goes only when its
    /// syllables, digits and erhua r match the Han characters and digits of the Chinese text before it, so text
    /// that does not transcribe that Chinese (English headings, labels, a mismatched run) stays as it is.
    private static func removingTranslationPinyin(from body: String) -> String {
        let tokens = body.split(separator: " ")
        var cleaned = ""
        var retainedStart = body.startIndex
        for index in tokens.indices.dropLast() {
            let chinese = tokens[index]
            guard chinese.endIndex > retainedStart, let count = chineseUnitCount(ending: chinese) else { continue }
            // Han in the previous token on the same line means a space splits the gloss. Keep the pinyin, which may
            // transcribe all parts. Bracketed sense notes are never transcribed and do not count.
            if index > tokens.startIndex, !chinese.contains(where: \.isNewline),
               let preceding = tokens[index - 1].split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last,
               preceding.last != "]",
               preceding.range(of: hanCharacterPattern, options: .regularExpression) != nil {
                continue
            }
            guard let end = pinyinRunEnd(in: tokens[(index + 1)...], matching: count, after: chinese) else { continue }
            cleaned += body[retainedStart..<chinese.endIndex]
            retainedStart = end
        }
        cleaned += body[retainedStart...]
        return cleaned
    }

    private static func chineseUnitCount(ending token: Substring) -> (units: Int, digits: Int)? {
        var han = 0
        var digits = 0
        for character in token.reversed() {
            if character.isASCII, character.isNumber {
                digits += 1
            } else if chineseTextPunctuation.contains(character) {
                continue
            } else if !character.isASCII,
                      String(character).range(of: hanCharacterPattern, options: .regularExpression) != nil {
                han += 1
            } else {
                // A Latin prefix can be part of the original gloss and its transcription.
                if han > 0, String(character).range(of: #"\p{Latin}\p{M}*"#, options: .regularExpression) != nil {
                    return nil
                }
                break
            }
        }
        return han > 0 ? (han + digits, digits) : nil
    }

    private static func pinyinRunEnd(in tokens: ArraySlice<Substring>, matching count: (units: Int, digits: Int),
                                     after chinese: Substring) -> String.Index? {
        var remaining = count.units
        var remainingDigits = count.digits
        var hasMarkedLetter = false
        for index in tokens.indices {
            let token = tokens[index]
            if spacedASCIIPunctuation.contains(token) || fullWidthPinyinPunctuationEnd(in: token) == token.endIndex {
                continue
            }
            guard let pinyin = pinyinToken(in: token), pinyin.units <= remaining,
                  pinyin.digits <= remainingDigits else { return nil }
            remaining -= pinyin.units
            remainingDigits -= pinyin.digits
            hasMarkedLetter = hasMarkedLetter || pinyin.hasMarkedLetter
            if remaining == 0 {
                guard hasMarkedLetter, remainingDigits == 0,
                      let candidateEnd = confirmedPinyinEnd(pinyin.end, in: token, followedBy: tokens[(index + 1)...]),
                      let lastUnit = token[..<pinyin.end].lastIndex(where: { $0.isLetter || $0.isNumber }) else {
                    return nil
                }
                let run = token.base[tokens[tokens.startIndex].startIndex..<candidateEnd]
                let end = pinyinPunctuationEnd(in: run, after: token.index(after: lastUnit), matching: chinese)
                if end < token.endIndex {
                    let next = token[end]
                    guard next != ".", next != "%", !next.isLetter,
                          next.unicodeScalars.first?.properties.numericType != .decimal else { return nil }
                }
                return end
            }
            guard pinyin.end == token.endIndex else { return nil }
        }
        return nil
    }

    private static func confirmedPinyinEnd(_ matchedEnd: String.Index, in matchedToken: Substring,
                                           followedBy tokens: ArraySlice<Substring>) -> String.Index? {
        let suffix = matchedToken[matchedEnd...]
        let afterPunctuation = suffix.drop(while: { ",!?".contains($0) })
        if !afterPunctuation.isEmpty {
            if afterPunctuation.startIndex != suffix.startIndex,
               pinyinToken(in: afterPunctuation)?.hasMarkedLetter == true { return nil }
            return matchedEnd
        }

        var end = matchedEnd
        var canRemovePunctuation = suffix.isEmpty
        for token in tokens {
            if spacedASCIIPunctuation.contains(token) {
                canRemovePunctuation = false
                continue
            }
            if let punctuationEnd = fullWidthPinyinPunctuationEnd(in: token) {
                if canRemovePunctuation { end = punctuationEnd }
                if punctuationEnd != token.endIndex { break }
                continue
            }
            // A further marked word can belong to a longer, mis-delimited Chinese segment.
            if pinyinToken(in: token)?.hasMarkedLetter == true { return nil }
            break
        }
        return end
    }

    private static func pinyinPunctuationEnd(in run: Substring, after unitsEnd: String.Index,
                                             matching chinese: Substring) -> String.Index {
        let trailing = run[unitsEnd...]
        var openParentheses = 0
        if trailing.contains(")") || trailing.contains("）") {
            for character in run[..<unitsEnd] {
                if character == "(" || character == "（" { openParentheses += 1 }
                if character == ")" || character == "）", openParentheses > 0 { openParentheses -= 1 }
            }
        }

        var end = unitsEnd
        var punctuation = ""
        for index in trailing.indices {
            let character = trailing[index]
            if character == " " { continue }
            if character == "(" || character == "（" { openParentheses += 1 }
            if character == ")" || character == "）" {
                guard openParentheses > 0 else { break }
                openParentheses -= 1
            }
            if fullWidthPinyinPunctuation.contains(character) { punctuation.append(character) }
            // A balanced closer can belong to the transcription even without a full-width match.
            let withoutClosers = punctuation.filter { $0 != "）" }
            if withoutClosers.isEmpty || chinese.hasSuffix(punctuation) || chinese.hasSuffix(withoutClosers) {
                end = trailing.index(after: index)
            }
        }
        return end
    }

    private static func fullWidthPinyinPunctuationEnd(in token: Substring) -> String.Index? {
        let rest = token.drop(while: fullWidthPinyinPunctuation.contains)
        guard rest.startIndex != token.startIndex else { return nil }
        // Punctuation attached to a following word can open a separate note.
        if let next = rest.first, next.isLetter || (next.isASCII && next.isNumber) { return nil }
        return rest.startIndex
    }

    private static func pinyinToken(in token: Substring)
        -> (units: Int, digits: Int, hasMarkedLetter: Bool, end: String.Index)? {
        guard token != "a", token != "A", !letteredSections.contains(token) else { return nil }
        let stem = token.prefix {
            $0.isLetter || ($0.isASCII && $0.isNumber) || pinyinPartSeparators.contains($0)
        }
        let digits = stem.filter { $0.isASCII && $0.isNumber }.count
        var units = digits
        var hasMarkedLetter = false
        for part in stem.lowercased().split(whereSeparator: {
            pinyinPartSeparators.contains($0) || ($0.isASCII && $0.isNumber)
        }) {
            var letters: [Character] = []
            for character in part {
                if character.isASCII, character.isLetter {
                    letters.append(character)
                } else if let toneless = tonelessPinyinLetters[character] {
                    letters.append(toneless)
                    hasMarkedLetter = hasMarkedLetter || character != "ê"
                } else {
                    return nil
                }
            }
            guard let count = pinyinSyllableCount(letters) else { return nil }
            units += count
        }
        guard units > 0 else { return nil }
        let end = fullWidthPinyinPunctuationEnd(in: token[stem.endIndex...]) ?? stem.endIndex
        return (units, digits, hasMarkedLetter, end)
    }

    private static func pinyinSyllableCount(_ letters: [Character]) -> Int? {
        // Use the fewest units among complete segmentations, counting a syllable-final r as one unit.
        var minimumUnits = Array(repeating: Int.max, count: letters.count + 1)
        minimumUnits[0] = 0
        for start in letters.indices where minimumUnits[start] != Int.max {
            // An apostrophe or other part boundary is required before a non-initial a, e or o.
            if start > 0, "aeoê".contains(letters[start]) { continue }
            let limit = min(start + maximumPinyinSyllableLength, letters.count)
            for end in (start + 1)...limit where pinyinSyllables.contains(String(letters[start..<end])) {
                let count = minimumUnits[start] + 1
                minimumUnits[end] = min(minimumUnits[end], count)
                if end < letters.count, letters[end] == "r" {
                    minimumUnits[end + 1] = min(minimumUnits[end + 1], count + 1)
                }
            }
        }
        let count = minimumUnits[letters.count]
        return count == Int.max ? nil : count
    }

    private static let tonelessPinyinLetters: [Character: Character] = [
        "ā": "a", "á": "a", "ǎ": "a", "à": "a",
        "ē": "e", "é": "e", "ě": "e", "è": "e",
        "ī": "i", "í": "i", "ǐ": "i", "ì": "i",
        "ō": "o", "ó": "o", "ǒ": "o", "ò": "o",
        "ū": "u", "ú": "u", "ǔ": "u", "ù": "u",
        "ü": "ü", "ǖ": "ü", "ǘ": "ü", "ǚ": "ü", "ǜ": "ü",
        "ê": "ê", "ê̄": "ê", "ế": "ê", "ê̌": "ê", "ề": "ê",
        "ḿ": "m", "ń": "n", "ň": "n", "ǹ": "n", "ɡ": "g", "ɑ": "a",
    ]

    // Toneless Mandarin syllables from ISO 7098 Annex A, with dictionary forms such as ê and hm.
    private static let pinyinSyllables = Set("""
        a ai an ang ao
        ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu
        ca cai can cang cao ce cei cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua
        chuai chuan chuang chui chun chuo ci cong cou cu cuan cui cun cuo
        da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo
        e ei en eng er
        fa fan fang fei fen feng fiao fo fou fu
        ga gai gan gang gao ge gei gen geng gong gou gu gua guai guan guang gui gun guo
        ha hai han hang hao he hei hen heng hm hng hong hou hu hua huai huan huang hui hun huo
        ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun
        ka kai kan kang kao ke kei ken keng kong kou ku kua kuai kuan kuang kui kun kuo
        la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo
        lü lüe
        m ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu
        n na nai nan nang nao ne nei nen neng ng ni nian niang niao nie nin ning niu nong nou nu nuan nun
        nuo nü nüe
        o ou
        pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu
        qi qia qian qiang qiao qie qin qing qiong qiu qu quan que qun
        ran rang rao re ren reng ri rong rou ru rua ruan rui run ruo
        sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai
        shuan shuang shui shun shuo si song sou su suan sui sun suo
        ta tai tan tang tao te tei teng ti tian tiao tie ting tong tou tu tuan tui tun tuo
        wa wai wan wang wei wen weng wo wu
        xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun
        ya yai yan yang yao ye yi yin ying yo yong you yu yuan yue yun
        za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu
        zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo
        ê
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let maximumPinyinSyllableLength = pinyinSyllables.map(\.count).max() ?? 0

    // DCS returns the whole entry as ONE flat run-on string. Insert line breaks so it's readable instead of
    // a wall of text: each part-of-speech section, numbered sense, "•" sub-sense, and ORIGIN/etc. on its own line.
    /// "transitive verb", "transitive or intransitive verb", "plural noun".
    private static let posQualifierRun = "(?:(?:\(posQualifiers)|plural)(?:\\s+(?:or|and))?\\s+)*"
    static let posWords = "noun|verb|adjective|adverb|pronoun|preposition|conjunction|exclamation|determiner|abbreviation|phrase"
    static func formatBody(_ raw: String) -> String {
        var s = raw
        func re(_ pat: String, _ tmpl: String) {
            s = s.replacingOccurrences(of: pat, with: tmpl, options: .regularExpression)
        }
        // "→ think A, BB. noun": the letters of a reference run into the next section's.
        re(#"(?<=[ ,][A-H])(?=[A-H]\.\s+[a-z])"#, " ")
        s = separatingSections(in: s)
        // Bilingual (英汉) dictionaries: circled-number senses ①②③… and example markers (▸ / ‣).
        re(#"\s*([①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳])\s*"#, "\n$1 ")
        for mark in ["▸", "‣"] { s = s.replacingOccurrences(of: mark, with: "\n   · ") }
        // English (Oxford) layout: POS sections, numbered senses, bullets, trailing headers.
        // Embedded "POS | pron |" → header, keeping a section letter, qualifier and grammar note with it
        // ("B. transitive verb | BrE …, AmE … |", "verb [with object] | rɪˈkɔːd |").
        re(#"\s*((?:\b[A-H]\.\s+)?\#(posQualifierRun)\b(?:\#(posWords))(?:\s+\[[^\]|]*\])*)\s+\|\s+([^|]+?)\s+\|\s+"#,
           "\n\n$1  $2\n")
        re(#"([.:)])\s+(\d+)\s+"#, "$1\n$2. ")                              // numbered senses → own line
        s = s.replacingOccurrences(of: " • ", with: "\n   · ")              // bullet sub-senses
        re(#"\s+(ORIGIN|PHRASES|DERIVATIVES|PHRASAL VERBS?|USAGE)\b"#, "\n\n$1 ") // section headers
        re(#"·[ ]+"#, "· ")        // collapse double space after a bullet
        re(#"\n{3,}"#, "\n\n")     // collapse runs of blank lines
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `text` with each lettered section in a paragraph of its own, also where the text runs into it ("‹price›C. noun ①")
    /// or a phrase comes before its part of speech ("E. in advance adverb phrase") and it has the next letter. Phrasal
    /// verbs begin at "A." again.
    private static func separatingSections(in text: String) -> String {
        guard let pattern = try? NSRegularExpression(
            pattern: #"(?:\s+|(?<=[^\sA-Z.])|^)([A-H])\.\s+((?:[\p{Latin}'’()/-]+\s+){0,6}?)\#(posQualifierRun)(?:\#(posWords))\b"#
        ) else { return text }
        let source = text as NSString
        var result = "", location = 0, next = 0
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let start = match.range(at: 1).location, index = Int(source.character(at: start)) - 0x41
            guard match.range(at: 2).length == 0 || (index == next && next > 0) else { continue }
            result += source.substring(with: NSRange(location: location, length: match.range.location - location)) + "\n\n"
            location = start
            next = index + 1
        }
        return result + source.substring(from: location)
    }

    // MARK: - Look Up-style typography for the formatted body

    enum BodyLineKind: Equatable { case posHeader, sectionHeader, sense, example, plain }

    /// Classify one formatBody output line so the card can style it (pure — unit-tested).
    static func classifyLine(_ line: String) -> BodyLineKind {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("·") { return .example }
        if let first = t.unicodeScalars.first, (0x2460...0x2473).contains(first.value) { return .sense } // ①–⑳
        if t.range(of: #"^\d+\.\s"#, options: .regularExpression) != nil { return .sense }
        if t.range(of: #"^(ORIGIN|PHRASES|DERIVATIVES|PHRASAL VERBS?|USAGE)\b"#, options: .regularExpression) != nil {
            return .sectionHeader
        }
        // "left²", "便宜¹ piányi", "→ axis", and "past tense → leave" above the entry it leads to (`fullEntry`).
        if t.range(of: #"^(?:→ )?\p{Latin}[\p{Latin}'’ -]*[¹²³⁴⁵⁶⁷⁸⁹]$"#, options: .regularExpression) != nil
            || t.range(of: #"^→ [\p{Latin}\p{script=Han}][\p{Latin}\p{script=Han}'’, -]*$"#, options: .regularExpression) != nil
            || t.range(of: #"^\p{script=Han}{1,12}[¹²³⁴⁵⁶⁷⁸⁹](?: [\p{Latin}\p{M}'’ -]+)?$"#, options: .regularExpression) != nil
            || t.range(of: #"^(?:past|present|plural|comparative|superlative)\b[^→①-⑳]{0,80}→ [\p{Latin}'’ -]+$"#, options: .regularExpression) != nil {
            return .sectionHeader
        }
        if t.range(of: #"^(?:[A-H]\.\s+(?:[\p{Latin}'’()/-]+\s+){0,6}?)?\#(posQualifierRun)(\#(posWords))\b"#,
                   options: .regularExpression) != nil { return .posHeader }
        return .plain
    }

    /// Names of all dictionaries macOS has available (for the Settings list). Uses DictionaryServices via
    /// dlsym so a missing symbol degrades to [] instead of crashing. The user enables/downloads them in
    /// Dictionary.app — there is no third-party API to toggle them (Apple restriction).
    static func availableNames() -> [String] {
        guard let handle = dlopen(nil, RTLD_NOW) else { return [] }
        guard let copySym = dlsym(handle, "DCSCopyAvailableDictionaries"),
              let nameSym = dlsym(handle, "DCSDictionaryGetName") else { return [] }
        typealias CopyFn = @convention(c) () -> Unmanaged<CFSet>?
        typealias NameFn = @convention(c) (CFTypeRef) -> Unmanaged<CFString>?
        let copy = unsafeBitCast(copySym, to: CopyFn.self)
        let name = unsafeBitCast(nameSym, to: NameFn.self)
        guard let set = copy()?.takeRetainedValue() else { return [] }   // "Copy" → we own it
        let names = (set as NSSet).allObjects.compactMap { d -> String? in
            name(d as CFTypeRef)?.takeUnretainedValue() as String?
        }
        return Array(Set(names)).sorted()
    }
}
