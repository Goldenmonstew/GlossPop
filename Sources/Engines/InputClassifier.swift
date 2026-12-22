import Foundation
import NaturalLanguage

struct ClassifiedInput: Equatable, Sendable {
    let kind: InputKind
    let source: Locale.Language
    let sourceCode: String
    let confident: Bool   // false for short/ambiguous text (fall back to instant + plain refine)
}

extension ClassifiedInput {
    /// The recogniser's guess when it was not confident (the card's source is then "auto"), as a display
    /// code, used only to choose the voice for the source text. nil when the detection was confident or
    /// found no language; `sourceCode` cannot serve because "und" has the minimal identifier "en".
    var unconfidentGuess: String? {
        guard !confident, let code = source.languageCode?.identifier, code != "und" else { return nil }
        return TargetLanguage.displayCode(source)
    }
}

// Deterministic, on-device input classification (PLAN §2.5). Picks the output mode + detects source.
enum InputClassifier {
    /// Punctuation that makes a selection a sentence.
    static let sentencePunctuation = CharacterSet(charactersIn: ".!?。！？…；;\n")

    static func classify(_ text: String) -> ClassifiedInput {
        classify(text, first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage)
    }

    /// `first`/`second` are the user's languages: they decide the reported script of script-neutral
    /// Chinese text, and favour the user's own language for text in Latin letters (`detectLanguage`). `isTerm`
    /// is asked only about a dotted abbreviation on its own, whose full stops end no sentence.
    static func classify(
        _ text: String, first: String, second: String, isTerm: (String) -> Bool = SystemDictionary.isTerm
    ) -> ClassifiedInput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let detection = detectLanguage(trimmed, first: first, second: second)
        let dominant = detection.language
        let hypotheses = detection.hypotheses
        let detected = Locale.Language(identifier: (dominant ?? .undetermined).rawValue)
        let source = TargetLanguage.normalisedSource(
            detected: detected,
            evidence: TargetLanguage.isChinese(detected) ? ChineseScriptEvidence.classify(trimmed) : .neutral,
            first: first,
            second: second
        )
        let confident = dominant.map {
            $0 != .undetermined && confidence(of: $0, in: hypotheses) >= 0.5
        } ?? false

        var wordCount = 0
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = trimmed
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { _, _ in wordCount += 1; return true }

        let hasSentencePunct = trimmed.rangeOfCharacter(from: sentencePunctuation) != nil

        let kind: InputKind
        if wordCount <= 1 || (isDottedAbbreviation(trimmed) && isTerm(trimmed)) {
            kind = .word
        } else if !hasSentencePunct && !containsVerb(trimmed) && wordCount <= 4 {
            kind = .phrase
        } else {
            kind = .sentence
        }
        // sourceCode is persisted as part of the vocabulary entry key, so its format must stay stable
        // ("zh" for Simplified, "zh-TW" for Traditional Chinese).
        return ClassifiedInput(kind: kind, source: source, sourceCode: source.minimalIdentifier, confident: confident)
    }

    /// Letters with a full stop after each: "e.g.", "P.S.".
    private static func isDottedAbbreviation(_ text: String) -> Bool {
        text.range(of: #"^(?:\p{L}\.){2,}$"#, options: .regularExpression) != nil
    }

    /// Words in a short phrase the dictionary may know as one term.
    static let maxDictionaryPhraseWords = 6
    /// Characters in a Chinese term, which has no spaces to count words by.
    static let maxChineseTermLength = 8

    /// A short text with a verb is a sentence ("Stop it"), unless the system dictionary knows all of it as one
    /// term: a phrasal verb, an idiom, a hyphenated compound or a Chinese verb ("give up", "call it a day",
    /// "check-in", "睡着"), which is then looked up as a phrase. `isTerm` is `SystemDictionary.isTerm` outside tests.
    static func promotingDictionaryTerm(
        _ classified: ClassifiedInput, text: String, isTerm: (String) -> Bool
    ) -> ClassifiedInput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard classified.kind == .sentence, trimmed.rangeOfCharacter(from: sentencePunctuation) == nil,
              hasTheLengthOfATerm(trimmed), isTerm(trimmed) else { return classified }
        return ClassifiedInput(
            kind: .phrase, source: classified.source, sourceCode: classified.sourceCode, confident: classified.confident
        )
    }

    private static func hasTheLengthOfATerm(_ text: String) -> Bool {
        if isLatinScript(text) { return wordCount(text) <= maxDictionaryPhraseWords }
        return text.count <= maxChineseTermLength && text.allSatisfy(isHan)
    }

    static func wordCount(_ text: String) -> Int {
        var count = 0
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { _, _ in count += 1; return true }
        return count
    }

    /// The recogniser's language for `text` and the hypotheses its confidence is read from.
    struct LanguageDetection: Equatable {
        let language: NLLanguage?
        let hypotheses: [NLLanguage: Double]
    }

    /// Prior odds of text in Latin letters being in the user's own language rather than in another language
    /// that spells it the same way. The recogniser judges spelling alone, so English words also written in
    /// French, Spanish or Italian go to that language ("fabrication", "contribution" → French, 0.6), which
    /// gave them a French voice, no English readings and the wrong target. On 1,308 labelled words, phrases
    /// and sentences (macOS 27.2), for a reader of English and Chinese this raised correct detections from
    /// 1,025 to 1,200: 188 fixed, 13 French, German, Spanish, Portuguese or Dutch words (five of them also
    /// English words) now read as English. A factor of 5 fixed 160 and turned 9.
    static let userLanguagePrior: Double = 10

    /// More than the recogniser's language count, so the hypotheses cover every language it scored.
    private static let hypothesisLimit = 100

    static func detectLanguage(_ text: String, first: String, second: String) -> LanguageDetection {
        // "'til" is Danish to the recogniser and "'cos" Catalan.
        if SelectionText.isClippedWord(text) { return LanguageDetection(language: .english, hypotheses: [.english: 1]) }
        let userLanguages = recognizerLanguages(for: [first, second])
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detection = favouringUserLanguage(
            recognizer.languageHypotheses(withMaximum: hypothesisLimit),
            recognised: recognizer.dominantLanguage,
            userLanguages: userLanguages,
            isLatinScript: isLatinScript(text)
        )
        return detectionOfMixedText(text, recognised: detection.language, userLanguages: userLanguages) ?? detection
    }

    private static let eastAsianLanguages: Set<NLLanguage> = [.simplifiedChinese, .traditionalChinese, .japanese]
    /// The beginning of a passage settles its language.
    private static let maxExaminedCharacters = 2_000

    /// The language of text with both Chinese or Japanese characters and Latin words. The recogniser mostly goes by
    /// the words alone ("我今天要开个 meeting" and "make sense 是什么意思" are English to it, "SIM卡" Portuguese), so such
    /// text was translated into the language it is already in. nil for any other text, and where the recogniser is
    /// as good a judge. The script of Chinese is left to `TargetLanguage.normalisedSource`.
    static func detectionOfMixedText(
        _ text: String, recognised: NLLanguage?, userLanguages: Set<NLLanguage>
    ) -> LanguageDetection? {
        guard let mixed = MixedText(text.prefix(maxExaminedCharacters)), let frame = mixed.frame else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(frame == .words ? mixed.words : mixed.characters)
        let hypotheses = recognizer.languageHypotheses(withMaximum: hypothesisLimit)
        if frame == .words {
            let detection = favouringUserLanguage(
                hypotheses, recognised: recognizer.dominantLanguage, userLanguages: userLanguages, isLatinScript: true
            )
            // The words make an English sentence, however few they are ("Alice loves 麻婆豆腐").
            if detection.language == .english { return LanguageDetection(language: .english, hypotheses: [.english: 1]) }
            return detection.language == nil ? nil : detection
        }
        if let recognised, eastAsianLanguages.contains(recognised) { return nil }
        func certain(_ language: NLLanguage) -> LanguageDetection {
            LanguageDetection(language: language, hypotheses: [language: 1])
        }
        if mixed.characters.contains(where: isKana) { return certain(.japanese) }
        // Without kana it can still be Japanese ("Web会議"). A few characters are often both ("K歌"): the reader's
        // language decides, unless the recogniser is all but certain.
        let chinese = confidence(of: .simplifiedChinese, in: hypotheses), japanese = hypotheses[.japanese] ?? 0
        func prior(_ language: NLLanguage) -> Double {
            max(chinese, japanese) < 0.85 && userLanguages.contains(language) ? userLanguagePrior : 1
        }
        return certain(japanese * prior(.japanese) > chinese * prior(.simplifiedChinese) ? .japanese : .simplifiedChinese)
    }

    /// Han characters, with the iteration mark "々" and the zero "〇".
    static func isHan(_ character: Character) -> Bool {
        character == "々" || character.unicodeScalars.first?.properties.isIdeographic == true
    }

    /// The letters only: Chinese names may have the middle dot from the same block.
    static func isKana(_ character: Character) -> Bool {
        switch character.unicodeScalars.first?.value ?? 0 {
        case 0x3041...0x3096, 0x309D...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: true
        default: false
        }
    }

    /// Whether the character is a letter of a script other than Latin and Greek (Cyrillic, Hangul …).
    static func isOtherLetter(_ character: Character) -> Bool {
        character.isLetter && !isLatinScript(String(character))
            && character.unicodeScalars.first.map { $0.value >= 0x400 && !(0x2100...0x214F).contains($0.value) } == true
    }

    /// Applies `userLanguagePrior` to the recogniser's output. It applies only to text in Latin letters: in
    /// Han text the recogniser's own Chinese/Japanese decision is better than a prior (東京, 株式会社 stay
    /// Japanese for a Chinese reader). It applies only when exactly one of the user's languages is among the
    /// hypotheses: with two (French and English), it cannot tell which of them the user is reading. A result
    /// the prior does not change keeps the recogniser's hypotheses, so its confidence is exactly as before;
    /// only a language the prior promotes is judged on the re-weighted hypotheses.
    static func favouringUserLanguage(
        _ hypotheses: [NLLanguage: Double],
        recognised: NLLanguage?,
        userLanguages: Set<NLLanguage>,
        isLatinScript: Bool
    ) -> LanguageDetection {
        let unchanged = LanguageDetection(language: recognised, hypotheses: hypotheses)
        guard isLatinScript, let recognised, recognised != .undetermined else { return unchanged }
        let competing = userLanguages.filter { hypotheses[$0] != nil }
        let distinct = Set(competing.map { $0 == .traditionalChinese ? .simplifiedChinese : $0 })
        guard distinct.count == 1 else { return unchanged }
        let weighted = favouring(competing, in: hypotheses, by: userLanguagePrior)
        guard let winner = dominant(in: weighted), winner != recognised else { return unchanged }
        return LanguageDetection(language: winner, hypotheses: weighted)
    }

    /// The hypotheses with each of `languages` multiplied by `factor`, normalised to sum to 1; returned as
    /// they are when none of them was scored.
    static func favouring(
        _ languages: Set<NLLanguage>, in hypotheses: [NLLanguage: Double], by factor: Double
    ) -> [NLLanguage: Double] {
        guard languages.contains(where: { hypotheses[$0] != nil }) else { return hypotheses }
        var weighted = hypotheses
        for language in languages {
            if let probability = weighted[language] { weighted[language] = probability * factor }
        }
        let total = weighted.values.reduce(0, +)
        guard total > 0 else { return hypotheses }
        return weighted.mapValues { $0 / total }
    }

    /// The most probable language; equal scores go to the lower identifier so the result is stable.
    static func dominant(in hypotheses: [NLLanguage: Double]) -> NLLanguage? {
        hypotheses.max { a, b in
            a.value != b.value ? a.value < b.value : a.key.rawValue > b.key.rawValue
        }?.key
    }

    /// Codes the recogniser reports under another code.
    private static let recognizerCodeAliases = ["no": "nb", "nn": "nb", "iw": "he", "in": "id"]

    /// The recogniser languages of the user's language codes. Chinese (and Cantonese, written in Chinese
    /// characters) counts in both scripts: the script is decided afterwards from the characters themselves
    /// (`TargetLanguage.normalisedSource`).
    static func recognizerLanguages(for codes: [String]) -> Set<NLLanguage> {
        var languages: Set<NLLanguage> = []
        for code in codes {
            guard let base = Locale.Language(identifier: code).languageCode?.identifier.lowercased(),
                  !base.isEmpty, base != "und" else { continue }
            if base == "zh" || base == "yue" {
                languages.formUnion([.simplifiedChinese, .traditionalChinese])
            } else {
                languages.insert(NLLanguage(rawValue: recognizerCodeAliases[base] ?? base))
            }
        }
        return languages
    }

    /// Latin letters, with or without diacritics, and at least one of them; any letter of another script
    /// (Han, kana, Hangul, Cyrillic, Greek …) rules the text out. Digits, spaces, punctuation and combining
    /// marks (not alphabetic) are ignored.
    static func isLatinScript(_ text: String) -> Bool {
        var hasLetter = false
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            guard latinLetterRanges.contains(where: { $0.contains(scalar.value) }) else { return false }
            hasLetter = true
        }
        return hasLetter
    }

    private static let latinLetterRanges: [ClosedRange<UInt32>] = [
        0x41...0x5A, 0x61...0x7A, 0xAA...0xAA, 0xBA...0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F,
        0x250...0x2FF,          // IPA extensions and modifier letters
        0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xAB30...0xAB6F,
        0xFB00...0xFB06,        // ligatures such as "ﬁ", common in text copied from PDFs
        0xFF21...0xFF3A, 0xFF41...0xFF5A,  // full-width Latin
    ]

    /// Confidence in the detected LANGUAGE. The recogniser splits Chinese between zh-Hans and zh-Hant,
    /// so script-neutral text can score below 0.5 for each script while being certainly Chinese.
    static func confidence(of dominant: NLLanguage, in hypotheses: [NLLanguage: Double]) -> Double {
        let chinese: Set<NLLanguage> = [.simplifiedChinese, .traditionalChinese]
        guard chinese.contains(dominant) else { return hypotheses[dominant] ?? 0 }
        return chinese.reduce(0) { $0 + (hypotheses[$1] ?? 0) }
    }

    // True when the text spans more than one sentence. S/V/O is a single-sentence notion, so for a
    // multi-sentence selection the subject/predicate/objects are meaningless and the card hides them.
    static func isMultiSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = trimmed
        var count = 0
        tokenizer.enumerateTokens(in: trimmed.startIndex..<trimmed.endIndex) { _, _ in
            count += 1
            return count < 2   // stop as soon as a second sentence is seen
        }
        return count >= 2
    }

    private static func containsVerb(_ text: String) -> Bool {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var found = false
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitWhitespace, .omitPunctuation]) { tag, _ in
            if tag == .verb { found = true; return false }
            return true
        }
        return found
    }
}
