import Foundation
import NaturalLanguage

/// One piece of the source text: a tappable word or the text between words.
struct SentenceRun: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case word, separator }

    let kind: Kind
    let text: String
    let range: Range<String.Index>  // In the source string.
}

enum SentenceTokens {
    static let maxWords = 240

    static func runs(of source: String, language: String, maxWords: Int = SentenceTokens.maxWords) -> [SentenceRun]? {
        guard !source.isEmpty, maxWords > 0 else { return nil }

        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = source
        if let language = SentenceLanguage.resolve(language) {
            tokenizer.setLanguage(language)
        }

        var runs: [SentenceRun] = []
        var wordCount = 0
        var endOfLastWord = source.startIndex
        tokenizer.enumerateTokens(in: source.startIndex..<source.endIndex) { range, attributes in
            let token = source[range]
            guard !attributes.contains(.emoji), token.unicodeScalars.contains(where: isLetterOrDigit) else {
                return true
            }
            wordCount += 1
            guard wordCount <= maxWords else { return false }

            if endOfLastWord < range.lowerBound {
                let gap = endOfLastWord..<range.lowerBound
                runs.append(SentenceRun(kind: .separator, text: String(source[gap]), range: gap))
            }
            runs.append(SentenceRun(kind: .word, text: String(token), range: range))
            endOfLastWord = range.upperBound
            return true
        }

        guard wordCount > 0, wordCount <= maxWords else { return nil }
        if endOfLastWord < source.endIndex {
            let gap = endOfLastWord..<source.endIndex
            runs.append(SentenceRun(kind: .separator, text: String(source[gap]), range: gap))
        }
        return runs
    }

    /// Index of the first word run overlapping a spoken range in the same source string.
    static func wordIndex(spoken range: Range<String.Index>, in runs: [SentenceRun]) -> Int? {
        guard !range.isEmpty else { return nil }
        return runs.firstIndex { $0.kind == .word && $0.range.overlaps(range) }
    }

    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter, .decimalNumber:
            return true
        default:
            return false
        }
    }
}

enum SentenceLanguage {
    static func resolve(_ contentCode: String) -> NLLanguage? {
        let language = Locale.Language(identifier: contentCode)
        guard let code = language.languageCode?.identifier, !code.isEmpty, code != "und" else { return nil }
        if code == "zh" {
            // Likely subtags recover the script when the content code only gives a region.
            let script = Locale.Language(identifier: language.maximalIdentifier).script?.identifier
            return script == "Hant" ? .traditionalChinese : .simplifiedChinese
        }
        return NLLanguage(rawValue: code)
    }
}
