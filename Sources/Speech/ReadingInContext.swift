import Foundation
import NaturalLanguage

enum ReadingInContext {
    private static let dictionaryCores = Set(SystemDictionary.posWords.split(separator: "|").map(String.init))
    private static let spellingOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// What the tagger says about a token in its sentence.
    struct Tags: Equatable, Sendable {
        /// Core part of speech, in the vocabulary of pronunciation group labels.
        var partOfSpeech: String?
        /// Dictionary form of the token; nil when the tagger has none.
        var lemma: String?
        /// Whether the word before it in the same sentence appears to be a plural noun.
        var followsPluralNoun = false
        /// Whether it is the first word of its sentence.
        var isFirstInSentence = false
    }

    struct Cues: Equatable, Sendable {
        struct Word: Equatable, Sendable {
            let text: String
            let partOfSpeech: String?

            init(text: String, partOfSpeech: String?) {
                self.text = text.lowercased().replacingOccurrences(of: "’", with: "'")
                self.partOfSpeech = partOfSpeech
            }
        }

        let words: [Word]
        let targetIndex: Int
        let gapFromPreviousWord: String
        let gapToNextWord: String
        let characterAfterNextWord: Character?
        let followsPluralNoun: Bool

        fileprivate var hasWhitespaceGap: Bool {
            !gapToNextWord.isEmpty && gapToNextWord.allSatisfy(\.isWhitespace)
        }

        fileprivate var hasSameLineWhitespaceGapFromPreviousWord: Bool {
            !gapFromPreviousWord.isEmpty && gapFromPreviousWord.allSatisfy { $0.isWhitespace && !$0.isNewline }
        }
    }

    private struct Collocation: Sendable {
        let nextWords: Set<String>
        let spellings: [String]
    }

    private static let leadMetalSpellings = ["lɛd"]
    private static let nextWordCollocations: [String: [Collocation]] = [
        "lead": [
            Collocation(nextWords: ["singer"], spellings: ["lid"]),
            Collocation(nextWords: ["pipe", "pipes"], spellings: leadMetalSpellings),
        ],
        "tear": [Collocation(nextWords: ["gas"], spellings: ["tɪə", "tɪr"])],
        "bow": [Collocation(nextWords: ["tie", "ties"], spellings: ["bəʊ", "boʊ"])],
        "wind": [Collocation(nextWords: ["farm", "farms", "turbine", "turbines"], spellings: ["wɪnd"])],
        "live": [Collocation(nextWords: ["music", "show", "shows"], spellings: ["laɪv", "lʌɪv"])],
        "wound": [Collocation(nextWords: ["up", "down"], spellings: ["waʊnd"])],
    ]
    private static let imperativePrefixes: Set<String> = ["please", "just", "don't", "never", "always", "do", "not"]
    private static let imperativeObjects: Set<String> = [
        "the", "a", "an", "my", "your", "his", "her", "its", "our", "their",
        "me", "you", "him", "it", "us", "them", "myself", "yourself", "yourselves",
        "himself", "herself", "itself", "ourselves", "themselves",
    ]

    /// Core part of speech of the token at `range`, in the vocabulary of pronunciation group labels.
    static func partOfSpeech(of range: Range<String.Index>, in sentence: String, language: String) -> String? {
        tags(of: range, in: sentence, language: language).partOfSpeech
    }

    /// The tagger's view of the token at `range`. Blocking; call it off the main actor.
    static func tags(of range: Range<String.Index>, in text: String, language: String) -> Tags {
        taggedContext(of: range, in: text, language: language, includeCues: false).tags
    }

    /// The existing tags and, when requested, the word runs of the target's sentence.
    static func taggedContext(
        of range: Range<String.Index>, in text: String, language: String, includeCues: Bool
    ) -> (tags: Tags, cues: Cues?) {
        guard !range.isEmpty else { return (Tags(), nil) }
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        if let language = SentenceLanguage.resolve(language) {
            tagger.setLanguage(language, range: text.startIndex..<text.endIndex)
        }
        func partOfSpeech(at index: String.Index) -> String? {
            corePartOfSpeech(for: tagger.tag(at: index, unit: .word, scheme: .lexicalClass).0)
        }
        func lemma(at index: String.Index) -> String? {
            tagger.tag(at: index, unit: .word, scheme: .lemma).0?.rawValue
        }
        let sentence = tagger.tokenRange(at: range.lowerBound, unit: .sentence)
        var previous: (tag: NLTag?, range: Range<String.Index>)?
        if sentence.lowerBound < range.lowerBound {
            tagger.enumerateTags(in: sentence.lowerBound..<range.lowerBound, unit: .word, scheme: .lexicalClass,
                                 options: [.omitPunctuation, .omitWhitespace, .omitOther]) { tag, word in
                if isPrecedingWord(tag: tag, range: word, before: range.lowerBound) {
                    previous = (tag, word)
                }
                return true
            }
        }
        var tags = Tags(partOfSpeech: partOfSpeech(at: range.lowerBound), lemma: lemma(at: range.lowerBound))
        tags.isFirstInSentence = previous == nil
        if let previous, previous.tag == .noun {
            tags.followsPluralNoun = nounIsPlural(text[previous.range], lemma: lemma(at: previous.range.lowerBound))
        }

        guard includeCues, let runs = SentenceTokens.runs(of: text, language: language, maxWords: .max) else {
            return (tags, nil)
        }
        let words = runs.filter {
            $0.kind == .word && sentence.lowerBound <= $0.range.lowerBound && $0.range.upperBound <= sentence.upperBound
        }
        guard let targetIndex = words.firstIndex(where: { $0.range == range }) else { return (tags, nil) }
        let preceding = words.prefix(targetIndex).last
        let next = words.dropFirst(targetIndex + 1).first
        let cues = Cues(
            words: words.map { Cues.Word(text: $0.text, partOfSpeech: partOfSpeech(at: $0.range.lowerBound)) },
            targetIndex: targetIndex,
            gapFromPreviousWord: preceding.map { String(text[$0.range.upperBound..<range.lowerBound]) } ?? "",
            gapToNextWord: next.map { String(text[range.upperBound..<$0.range.lowerBound]) } ?? "",
            characterAfterNextWord: next.flatMap { text[$0.range.upperBound...].first },
            followsPluralNoun: tags.followsPluralNoun
        )
        return (tags, cues)
    }

    static func isPrecedingWord(tag: NLTag?, range: Range<String.Index>, before start: String.Index) -> Bool {
        range.upperBound <= start && tag != .other && tag != .punctuation && tag != .whitespace
    }

    static func nounIsPlural(_ spelling: Substring, lemma: String?) -> Bool {
        if let lemma, !lemma.isEmpty {
            return lemma.compare(spelling, options: spellingOptions) != .orderedSame
        }
        // The tagger may omit the lemma for British spellings such as "travellers".
        return spelling.lowercased().hasSuffix("s")
    }

    /// Whether the tagged class can be trusted to pick a reading. The tagger reads a verb after a plural
    /// noun subject ("Metals conduct heat", "The shops close at six") as a noun or an adverb, and an
    /// imperative that opens a sentence ("Close your eyes") as an adverb; abstaining then leaves the word
    /// to the voice, as without a dictionary.
    static func tagIsReliable(_ tags: Tags) -> Bool {
        if tags.followsPluralNoun, tags.partOfSpeech == "noun" || tags.partOfSpeech == "adverb" { return false }
        if tags.isFirstInSentence, tags.partOfSpeech == "adverb" { return false }
        return true
    }

    /// Whether the token is an inflection of another word although its spelling is a headword of its own
    /// ("used" in "He used the map", filed as "used" with the reading of "used to"). An unknown lemma
    /// does not count: the spelling check in `group` still applies.
    static func isInflectionOfAnotherWord(lemma: String?, headword: String) -> Bool {
        guard let lemma, !lemma.isEmpty else { return false }
        return lemma.compare(headword, options: spellingOptions) != .orderedSame
    }

    /// Whether a reading may be chosen for a token with these tags and this entry headword.
    static func choosesReading(_ tags: Tags, headword: String) -> Bool {
        tagIsReliable(tags) && !isInflectionOfAnotherWord(lemma: tags.lemma, headword: headword)
    }

    static func corePartOfSpeech(for tag: NLTag?) -> String? {
        guard let tag else { return nil }
        switch tag {
        case .noun: return "noun"
        case .verb: return "verb"
        case .adjective: return "adjective"
        case .adverb: return "adverb"
        case .pronoun: return "pronoun"
        case .preposition: return "preposition"
        case .conjunction: return "conjunction"
        case .determiner: return "determiner"
        case .interjection: return "exclamation"
        default: return nil
        }
    }

    static func chooseGroup(
        for word: String,
        headword: String,
        in groups: [PronunciationGroup],
        cues: Cues,
        fallback: PronunciationGroup?
    ) -> PronunciationGroup? {
        guard groups.count > 1, cues.words.indices.contains(cues.targetIndex) else { return fallback }
        let next = cues.words.dropFirst(cues.targetIndex + 1).first
        if let spellings = collocationSpellings(in: cues, next: next) {
            return groups.first { group in
                group.variants.prefix(2).contains { variant in
                    let ipa = variant.ipa.filter { $0 != "ː" && $0 != "ˈ" }
                    return spellings.contains { ipa.contains($0) }
                }
            } ?? fallback
        }

        if let next, imperativeObjects.contains(next.text),
           !cues.gapToNextWord.isEmpty, cues.gapToNextWord.allSatisfy({ $0.isWhitespace && !$0.isNewline }),
           cues.words.prefix(cues.targetIndex).allSatisfy({ imperativePrefixes.contains($0.text) }) {
            return group(for: word, headword: headword, partOfSpeech: "verb", in: groups) ?? fallback
        }

        guard let fallback, let next, cues.hasWhitespaceGap else { return fallback }
        let target = cues.words[cues.targetIndex]
        let correctedPartOfSpeech: String
        switch (target.text, target.partOfSpeech) {
        case ("content", "adjective"?) where next.partOfSpeech == "noun":
            return groups.first { $0.label == "noun" } ?? fallback
        case ("close", "verb"?) where next.text == "to":
            correctedPartOfSpeech = "adjective"
        case ("refuse", "noun"?) where next.text == "to":
            correctedPartOfSpeech = "verb"
        default:
            return fallback
        }
        return group(for: word, headword: headword, partOfSpeech: correctedPartOfSpeech, in: groups) ?? fallback
    }

    private static func collocationSpellings(in cues: Cues, next: Cues.Word?) -> [String]? {
        let target = cues.words[cues.targetIndex]
        if let next, cues.hasWhitespaceGap, cues.characterAfterNextWord != "-",
           target.text == "wound" || (target.partOfSpeech != "verb" && !cues.followsPluralNoun),
           let match = nextWordCollocations[target.text]?.first(where: { $0.nextWords.contains(next.text) }) {
            return match.spellings
        }
        if target.text == "lead", cues.targetIndex > 0, cues.words[cues.targetIndex - 1].text == "of",
           cues.hasSameLineWhitespaceGapFromPreviousWord,
           next?.partOfSpeech != "noun", next?.partOfSpeech != "adjective" {
            return leadMetalSpellings
        }
        return nil
    }

    /// The unique reading for this part of speech, or nil to let the voice read the spelling.
    static func group(
        for word: String,
        headword: String,
        partOfSpeech: String?,
        in groups: [PronunciationGroup]
    ) -> PronunciationGroup? {
        guard groups.count > 1, let partOfSpeech,
              word.compare(headword, options: spellingOptions) == .orderedSame else {
            return nil
        }

        var matches: [PronunciationGroup] = []
        for group in groups {
            let cores = group.label.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if cores.allSatisfy({ dictionaryCores.contains($0) }) {
                if cores.contains(partOfSpeech) { matches.append(group) }
            } else if inflectionBlocksReading(group.label, for: word, partOfSpeech: partOfSpeech) {
                return nil
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    // A lexical class cannot distinguish inflections with the same spelling.
    private static func inflectionBlocksReading(_ label: String, for word: String, partOfSpeech: String) -> Bool {
        let words = label.split { $0.isWhitespace || $0 == "," }
        guard words.count > 1, let form = words.last,
              word.compare(String(form), options: spellingOptions) == .orderedSame else { return false }

        let note = words.dropLast().map { $0.lowercased() }
        if note.first == "past" || note.contains("tense") || note.contains("participle") || note.contains("participles") {
            return partOfSpeech == "verb"
        }
        if note.contains("plural") || note.contains("plurals") {
            return partOfSpeech == "noun"
        }
        return true
    }
}
