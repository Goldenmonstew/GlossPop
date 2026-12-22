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
            /// Whether it is written with a capital: "Phase" in "a Phase I contract".
            let isCapitalised: Bool
            let partOfSpeech: String?
            /// Whether a comma, colon or other mark parts it from the word before it.
            let followsPunctuation: Bool

            init(text: String, partOfSpeech: String?, followsPunctuation: Bool = false) {
                self.text = text.lowercased().replacingOccurrences(of: "’", with: "'")
                isCapitalised = text.first?.isUppercase ?? false
                self.partOfSpeech = partOfSpeech
                self.followsPunctuation = followsPunctuation
            }
        }

        let words: [Word]
        let targetIndex: Int
        let gapFromPreviousWord: String
        let gapToNextWord: String
        let characterAfterNextWord: Character?
        let followsPluralNoun: Bool
        /// Whether the sentence closes with a full stop or the like, which a heading does not.
        var endsWithStop = false
        /// Whether the tagger takes the target for a form of another word: "used", of "use".
        var isInflected = false

        var hasWhitespaceGap: Bool {
            !gapToNextWord.isEmpty && gapToNextWord.allSatisfy(\.isWhitespace)
        }

        var hasSameLineWhitespaceGapFromPreviousWord: Bool {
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
            Collocation(nextWords: ["singer", "singers", "vocalist", "vocals", "guitar", "guitarist", "role", "roles",
                                    "actor", "actress", "character", "characters", "article", "articles", "story",
                                    "stories", "author", "authors", "investigator", "negotiator", "time", "times"],
                        spellings: ["lid"]),
            Collocation(nextWords: ["pipe", "pipes", "poisoning", "paint", "pencil", "pencils", "weight", "weights",
                                    "crystal", "shot"],
                        spellings: leadMetalSpellings),
        ],
        "tear": [Collocation(nextWords: ["gas"], spellings: ["tɪə", "tɪr"])],
        "bow": [Collocation(nextWords: ["tie", "ties"], spellings: ["bəʊ", "boʊ"])],
        "wind": [Collocation(nextWords: ["farm", "farms", "turbine", "turbines"], spellings: ["wɪnd"])],
        "live": [Collocation(nextWords: ["music", "show", "shows"], spellings: ["laɪv", "lʌɪv"])],
        "wound": [Collocation(nextWords: ["up", "down"], spellings: ["waʊnd"])],
        "bass": [Collocation(nextWords: ["guitar", "guitars", "guitarist", "player", "players", "line", "lines",
                                         "clef", "drum", "drums", "singer", "voice", "note", "notes"],
                             spellings: ["beɪs"])],
        "row": [Collocation(nextWords: ["of"], spellings: ["rəʊ", "roʊ"])],
        "invalid": [Collocation(nextWords: ["wife", "husband", "mother", "father", "sister", "brother", "son", "daughter"],
                                spellings: ["ɪnvəlɪd", "ɪnvələd"])],
    ]

    /// Words just before a noun that tell its homographs apart ("took a bow", "sea bass", "a blazing row").
    private struct PrecedingCollocation: Sendable {
        let previousWords: [[String]]
        let spellings: [String]
    }

    private static let previousWordCollocations: [String: [PrecedingCollocation]] = [
        "bass": [
            PrecedingCollocation(previousWords: [["sea"], ["striped"], ["largemouth"], ["smallmouth"]],
                                 spellings: ["bas", "bæs"]),
            PrecedingCollocation(previousWords: [["double"], ["electric"], ["acoustic"]], spellings: ["beɪs"]),
        ],
        "bow": [
            PrecedingCollocation(previousWords: [["take", "a"], ["takes", "a"], ["took", "a"], ["taking", "a"],
                                                 ["taken", "a"], ["gave", "a"], ["gave", "a", "small"], ["deep"], ["low"],
                                                 ["slight"], ["polite"]],
                                 spellings: ["baʊ"]),
            PrecedingCollocation(previousWords: [["ribbon"], ["silk"], ["satin"], ["velvet"], ["tie", "a"], ["tied", "a"]],
                                 spellings: ["bəʊ", "boʊ"]),
        ],
        "row": [
            PrecedingCollocation(previousWords: [["involved", "in", "a"], ["embroiled", "in", "a"],
                                                 ["caught", "up", "in", "a"]],
                                 spellings: ["raʊ"]),
            PrecedingCollocation(previousWords: [["front"], ["back"], ["first"], ["second"], ["third"], ["last"],
                                                 ["middle"], ["death"], ["in", "a"]],
                                 spellings: ["rəʊ", "roʊ"]),
            PrecedingCollocation(previousWords: [["terrible"], ["blazing"], ["furious"], ["almighty"], ["flaming"],
                                                 ["bitter"], ["huge"], ["public"], ["diplomatic"], ["family"],
                                                 ["heated"], ["angry"], ["sparked", "a"], ["caused", "a"],
                                                 ["kick", "up", "a"], ["kicked", "up", "a"],
                                                 ["had", "a"], ["have", "a"], ["has", "a"], ["having", "a"]],
                                 spellings: ["raʊ"]),
        ],
    ]
    private static let imperativePrefixes: Set<String> = ["please", "just", "don't", "never", "always", "do", "not"]
    static let imperativeObjects: Set<String> = [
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
        if let previous {
            tags.followsPluralNoun = isPluralNoun(
                text[previous.range], tag: previous.tag, lemma: lemma(at: previous.range.lowerBound)
            )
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
            words: words.enumerated().map { index, word in
                let gap = index > 0 ? text[words[index - 1].range.upperBound..<word.range.lowerBound] : ""
                return Cues.Word(text: word.text, partOfSpeech: partOfSpeech(at: word.range.lowerBound),
                                 followsPunctuation: gap.contains { !$0.isWhitespace })
            },
            targetIndex: targetIndex,
            gapFromPreviousWord: preceding.map { String(text[$0.range.upperBound..<range.lowerBound]) } ?? "",
            gapToNextWord: next.map { String(text[range.upperBound..<$0.range.lowerBound]) } ?? "",
            characterAfterNextWord: next.flatMap { text[$0.range.upperBound...].first },
            followsPluralNoun: tags.followsPluralNoun,
            endsWithStop: text[sentence].last { !$0.isWhitespace }.map { ".!?".contains($0) } ?? false,
            isInflected: isInflectionOfAnotherWord(lemma: tags.lemma, headword: String(text[range]))
        )
        return (tags, cues)
    }

    static func isPrecedingWord(tag: NLTag?, range: Range<String.Index>, before start: String.Index) -> Bool {
        range.upperBound <= start && tag != .other && tag != .punctuation && tag != .whitespace
    }

    /// Whether a word is a noun in the plural: one the tagger calls a noun, unless it ends in -ing ("parking") or its
    /// dictionary form is only spelt otherwise ("standalone", "stand-alone"); or one it calls an adjective although
    /// the dictionary form is without the -s ("Cows" in "Cows digest grass").
    static func isPluralNoun(_ spelling: Substring, tag: NLTag?, lemma: String?) -> Bool {
        let word = spelling.lowercased()
        switch tag {
        case .noun:
            return nounIsPlural(spelling, lemma: lemma) && !word.hasSuffix("ing")
                && word != lemma?.lowercased().filter { $0 != "-" && $0 != " " }
        case .adjective:
            return !(lemma ?? "").isEmpty && word.hasSuffix("s") && nounIsPlural(spelling, lemma: lemma)
        default: return false
        }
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
        if let spellings = collocationSpellings(in: cues, next: next) ?? spellingsFromSentence(in: cues) {
            return groups.first { group in
                group.variants.prefix(2).contains { variant in
                    let ipa = variant.ipa.filter { $0 != "ː" && $0 != "ˈ" }
                    return spellings.contains { ipa.contains($0) }
                }
            } ?? fallback
        }

        if let plural = sharedPluralGroup(for: word, in: groups, cues: cues) { return plural }
        if let tense = tenseGroup(for: word, in: groups, cues: cues) { return tense }
        if let corrected = correctedPartOfSpeech(in: cues) ?? partOfSpeechFromNeighbours(in: cues, groups: groups),
           let group = group(for: word, headword: headword, partOfSpeech: corrected, in: groups) {
            return group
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

    /// For a verb spelt like its own past form ("read"), the reading the sentence calls for: the present in an
    /// order ("Read the last page") and after "will", "to", "don't" or "let it", the past after "have", "was" or
    /// "he" (looking past a subject to the auxiliary before it: "have you read", "can't he read"), else what the
    /// sentence's time words say ("last week", "tomorrow"). nil when nothing tells, when a comma or colon parts the
    /// word from the one before it ("Well, read it"), or when the tagger reads a noun ("a good read").
    static func tenseGroup(for word: String, in groups: [PronunciationGroup], cues: Cues) -> PronunciationGroup? {
        guard groups.count == 2, let past = groups.first(where: { isSameSpellingPast($0.label, word: word) }),
              let present = groups.first(where: { $0 != past }),
              cues.words.indices.contains(cues.targetIndex),
              cues.words[cues.targetIndex].partOfSpeech.map({ $0 == "verb" }) ?? true else { return nil }
        let words = cues.words.map(\.text)
        let next = cues.targetIndex + 1
        if words.first != "not", words.prefix(cues.targetIndex).allSatisfy({ orderPrefixes.contains($0) }),
           words.indices.contains(next), !["by", "and", "yet", "aloud"].contains(words[next]), !isPastTime(at: next, in: words) {
            return present
        }
        var index = cues.targetIndex - 1
        while index >= 0, tenseNeutralWords.contains(words[index]) { index -= 1 }
        let isParted = !cues.gapFromPreviousWord.allSatisfy(\.isWhitespace)
            || (index + 1 < cues.targetIndex && cues.words[(index + 1)..<cues.targetIndex].contains { $0.followsPunctuation })
        if index >= 0, !isParted {
            var before = words[index]
            var earlier = index - 1
            while earlier >= 0, words[earlier] == "n't" { earlier -= 1 }
            if earlier >= 0 {
                if objectPronouns.contains(before), causatives.contains(words[earlier]) { return present }
                if subjectPronouns.contains(before), auxiliaries.contains(words[earlier]) { before = words[earlier] }
            }
            if pastCues.contains(before) { return past }
            if presentCues.contains(before) { return present }
        }
        let saysPast = words.indices.contains { isPastTime(at: $0, in: words) }
        let saysPresent = words.indices.contains { isPresentTime(at: $0, in: words) }
        guard saysPast != saysPresent else { return nil }
        return saysPast ? past : present
    }

    /// "yesterday", "last week" or "earlier today", but not "the last page" or "an earlier draft".
    private static func isPastTime(at index: Int, in words: [String]) -> Bool {
        let next = words.indices.contains(index + 1) ? words[index + 1] : nil
        switch words[index] {
        case "last": return next.map(timeUnits.contains) ?? false
        case "earlier": return next.map { ["today", "this", "that", "in"].contains($0) } ?? true
        default: return pastTimeWords.contains(words[index])
        }
    }

    /// "tomorrow", "every day" or "next week", but not "the next page" or "every word".
    private static func isPresentTime(at index: Int, in words: [String]) -> Bool {
        switch words[index] {
        case "next", "every": return words.indices.contains(index + 1) && timeUnits.contains(words[index + 1])
        default: return presentTimeWords.contains(words[index])
        }
    }

    /// The part of speech the sentence calls for when the tagger's is known to mislead: a word straight after
    /// "be", "seem" or "very" that ends its phrase is an adjective, not a noun ("The changes were minute"), unless
    /// it is a noun that needs no article ("the pipe is lead"; "content" only when a person is, or with "with"); a
    /// word between a determiner and "was", "has" or "will" is the subject's noun, not an adjective ("The invalid
    /// was taken").
    static func correctedPartOfSpeech(in cues: Cues) -> String? {
        guard cues.words.indices.contains(cues.targetIndex), cues.targetIndex > 0,
              cues.hasSameLineWhitespaceGapFromPreviousWord else { return nil }
        let target = cues.words[cues.targetIndex]
        let previous = cues.words[cues.targetIndex - 1]
        let next = cues.words.indices.contains(cues.targetIndex + 1) ? cues.words[cues.targetIndex + 1] : nil
        if target.partOfSpeech == "noun", linkingWords.contains(previous.text),
           next.map({ $0.partOfSpeech != "noun" && $0.partOfSpeech != "adjective" }) ?? true {
            guard uncountableNouns.contains(target.text) else { return "adjective" }
            let subject = cues.targetIndex > 1 ? cues.words[cues.targetIndex - 2].text : nil
            let describesPerson = subject.map(personPronouns.contains) ?? false
            return target.text == "content" && (describesPerson || (cues.hasWhitespaceGap && next?.text == "with"))
                ? "adjective" : nil
        }
        // "There is content on the page."
        if target.partOfSpeech == "adjective", cues.targetIndex > 1, linkingWords.contains(previous.text),
           cues.words[cues.targetIndex - 2].text == "there", next?.partOfSpeech != "noun", next?.partOfSpeech != "adjective" {
            return "noun"
        }
        if target.partOfSpeech == "adjective", previous.partOfSpeech == "determiner", cues.hasWhitespaceGap,
           let next, finiteAuxiliaries.contains(next.text) {
            return "noun"
        }
        return nil
    }

    static let uncountableNouns: Set<String> = ["lead", "content", "bass"]
    static let personPronouns: Set<String> = ["i", "you", "we", "they", "he", "she"]
    static let finiteAuxiliaries: Set<String> = [
        "is", "was", "are", "were", "has", "have", "had", "will", "would", "can", "could", "may", "might", "must",
        "should", "does", "did",
    ]

    static let linkingWords: Set<String> = [
        "is", "are", "was", "were", "be", "been", "being", "am", "seem", "seems", "seemed", "appear", "appears",
        "appeared", "become", "becomes", "became", "remain", "remains", "remained", "very", "so", "too",
        "extremely", "quite", "rather",
    ]

    /// "past tense, past participle read" for "read".
    private static func isSameSpellingPast(_ label: String, word: String) -> Bool {
        let words = label.split { $0.isWhitespace || $0 == "," }
        guard words.count > 1, let form = words.last,
              word.compare(String(form), options: spellingOptions) == .orderedSame else { return false }
        return words.dropLast().contains { $0.lowercased() == "past" }
    }

    private static let tenseNeutralWords: Set<String> = [
        "already", "just", "never", "ever", "also", "not", "n't", "recently", "finally", "first", "all", "both",
        "only", "still", "even", "really", "actually", "carefully", "quickly", "often", "always", "usually",
    ]
    /// Words an order may start with ("Always read the label"). Not "just": "Just read it" may say "I have".
    private static let orderPrefixes: Set<String> = ["please", "don't", "always", "never", "do", "not", "n't"]
    static let subjectPronouns: Set<String> = ["i", "you", "we", "they", "he", "she", "it"]
    private static let objectPronouns: Set<String> = ["me", "you", "him", "her", "it", "us", "them"]
    /// "Let it read", "heard him read": the verb after the object is in its plain form.
    static let causatives: Set<String> = [
        "let", "lets", "letting", "make", "makes", "made", "making", "help", "helps", "helped", "helping", "hear",
        "hears", "heard", "see", "sees", "saw", "watch", "watches", "watched",
    ]
    static let auxiliaries: Set<String> = [
        "have", "has", "had", "do", "does", "did", "will", "would", "shall", "should", "can", "could", "may",
        "might", "must", "haven't", "hasn't", "hadn't", "don't", "doesn't", "didn't", "won't", "wouldn't",
        "shouldn't", "can't", "cannot", "couldn't", "mustn't",
    ]
    private static let pastCues: Set<String> = [
        "have", "has", "had", "having", "was", "were", "been", "be", "being", "is", "are", "am", "get", "gets",
        "got", "gotten", "getting", "he", "she", "it", "well", "widely", "i've", "you've", "we've", "they've",
        "he's", "she's", "it's", "haven't", "hasn't", "hadn't", "isn't", "aren't", "wasn't", "weren't",
    ]
    private static let presentCues: Set<String> = [
        "will", "would", "shall", "should", "can", "could", "may", "might", "must", "to", "do", "does", "did",
        "don't", "doesn't", "didn't", "won't", "wouldn't", "can't", "cannot", "couldn't", "shouldn't",
        "mustn't", "please", "let", "let's", "i'll", "you'll", "we'll", "they'll", "he'll", "she'll",
    ]
    /// Beside "last week" and "earlier today" (`isPastTime`).
    private static let pastTimeWords: Set<String> = ["yesterday", "ago", "previously", "formerly"]
    /// Beside "every day" and "next week" (`isPresentTime`).
    private static let presentTimeWords: Set<String> = [
        "tomorrow", "usually", "often", "always", "now", "tonight", "soon", "daily", "nowadays", "sometimes",
    ]
    private static let timeUnits: Set<String> = [
        "day", "night", "morning", "afternoon", "evening", "week", "weekend", "month", "year", "term", "summer",
        "winter", "spring", "autumn", "fall", "time", "monday", "tuesday", "wednesday", "thursday", "friday",
        "saturday", "sunday", "january", "february", "march", "april", "may", "june", "july", "august",
        "september", "october", "november", "december", "decade", "century",
    ]

    private static func collocationSpellings(in cues: Cues, next: Cues.Word?) -> [String]? {
        let target = cues.words[cues.targetIndex]
        if let next, cues.hasWhitespaceGap, cues.characterAfterNextWord != "-",
           target.text == "wound" || (target.partOfSpeech != "verb" && !cues.followsPluralNoun),
           let match = nextWordCollocations[target.text]?.first(where: { $0.nextWords.contains(next.text) }) {
            return match.spellings
        }
        if target.partOfSpeech != "verb", cues.hasSameLineWhitespaceGapFromPreviousWord,
           let patterns = previousWordCollocations[target.text] {
            let before = cues.words.prefix(cues.targetIndex).map(\.text)
            if let match = patterns.first(where: { $0.previousWords.contains { before.suffix($0.count).elementsEqual($0) } }) {
                return match.spellings
            }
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
            let cores = cores(of: group.label)
            if cores.contains(partOfSpeech) {
                matches.append(group)
            } else if cores.isEmpty, inflectionBlocksReading(group.label, for: word, partOfSpeech: partOfSpeech) {
                return nil
            }
        }
        if matches.count == 1 { return matches.first }
        if partOfSpeech == "verb", commonFirstVerbs.contains(headword.lowercased()) { return matches.first }
        // Homographs often share a part of speech ("wind" the air is also a verb, "wind" the coil also a
        // noun); the entry that lists it first is the one whose main reading it is. Not for "lead", whose
        // noun is as often the front position (/liːd/) as the metal, or "do", seldom the musical note.
        guard !["lead", "do"].contains(headword.lowercased()) else { return nil }
        let primary = matches.filter { $0.label.split(separator: ",").first.map(String.init) == partOfSpeech }
        return primary.count == 1 ? primary.first : nil
    }

    /// `groups` with the others stripped of the transcriptions they share with `chosen`, where they list more of
    /// that accent: the dictionary gives the verb "export" the noun's reading too, beside its own, and a word whose
    /// readings all open alike is left to the voice, which says the verb in "Tea is the main export".
    static func groups(_ groups: [PronunciationGroup], toldApartFrom chosen: PronunciationGroup) -> [PronunciationGroup] {
        groups.map { group in
            guard group != chosen else { return group }
            let own = group.variants.filter { !chosen.variants.contains($0) }
            return PronunciationGroup(label: group.label, variants: group.variants.filter { variant in
                own.contains(variant) || !own.contains { $0.accent == variant.accent }
            })
        }
    }

    /// The parts of speech a group's label lists; none for an inflection note ("past tense read") or no label.
    static func cores(of label: String) -> [String] {
        let cores = label.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return cores.allSatisfy(dictionaryCores.contains) ? cores : []
    }

    /// Verbs whose first entry gives the common reading, and a later one a rare verb of the same spelling: to walk in
    /// procession, to look threatening, to post someone elsewhere.
    private static let commonFirstVerbs: Set<String> = ["process", "lower", "second"]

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
