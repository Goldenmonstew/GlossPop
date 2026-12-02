import Foundation
import NaturalLanguage

struct ClassifiedInput: Sendable {
    let kind: InputKind
    let source: Locale.Language
    let sourceCode: String
    let confident: Bool   // false for short/ambiguous text (fall back to instant + plain refine)
}

// Deterministic, on-device input classification (PLAN §2.5). Picks the output mode + detects source.
enum InputClassifier {
    static func classify(_ text: String) -> ClassifiedInput {
        classify(text, first: TargetLanguage.firstLanguage, second: TargetLanguage.secondLanguage)
    }

    /// `first`/`second` are the user's languages; they only decide the reported script of
    /// script-neutral Chinese text.
    static func classify(_ text: String, first: String, second: String) -> ClassifiedInput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let recognizer = NLLanguageRecognizer()
        recognizer.processString(trimmed)
        let dominant = recognizer.dominantLanguage
        let hypotheses = recognizer.languageHypotheses(withMaximum: 3)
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

        let hasSentencePunct = trimmed.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?。！？…；;\n")) != nil

        let kind: InputKind
        if wordCount <= 1 {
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
