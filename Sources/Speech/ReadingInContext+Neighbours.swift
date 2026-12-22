import Foundation

/// What the words beside a homograph say about it where the tagger's label cannot be right: it takes "minute" in
/// "minute particles" for a noun, "abstract" in "They abstract water" for an adjective and most verbs after a
/// plural noun for nouns. A rule speaks up only where the grammar leaves no other reading. A word that merely
/// suggests one stands beside the others too ("I signed the contract myself", "Does this record audio?", "put to use
/// this morning"), so there the label is kept.
extension ReadingInContext {
    /// The part of speech the neighbouring words leave the target, among those the dictionary gives a reading for;
    /// nil when they agree with the tagger or do not decide.
    static func partOfSpeechFromNeighbours(in cues: Cues, groups: [PronunciationGroup]) -> String? {
        guard cues.words.indices.contains(cues.targetIndex), !cues.gapToNextWord.hasPrefix("-") else { return nil }
        let listed = groups.map { cores(of: $0.label) }, offered = Set(listed.joined())
        func suggests(_ partOfSpeech: String, _ rule: (Cues, Set<String>) -> Bool) -> Bool {
            // After a plural noun the tagger's noun is as often a verb (`tagIsReliable`).
            offered.contains(partOfSpeech) && (cues.target.partOfSpeech != partOfSpeech || cues.followsPluralNoun)
                && rule(cues, offered)
        }
        // "Can you project manage this?", "They live stream every match"
        if let next = cues.next, compoundVerbs[cues.target.text]?.contains(next.text) ?? false {
            return offered.contains("noun") ? "noun" : "adjective"
        }
        // The spelling may be the past of another verb ("wound", of "wind", and "used", of "use"), read otherwise.
        let mayBePast = cues.isInflected || groups.contains { $0.label.isEmpty || $0.label.hasSuffix(" " + cues.target.text) }
        if !mayBePast, suggests("verb", isVerb) { return "verb" }
        // The adverb "overall" is said otherwise than the adjective.
        let hasOwnAdverb = listed.contains { $0.contains("adverb") && !$0.contains("adjective") }
        if !hasOwnAdverb, suggests("adjective", isAdjective) { return "adjective" }
        if offered.contains("noun"), isThingAskedAbout(cues) { return "noun" }
        // Not between two nouns: "the do statement" is not about the musical note.
        if listed.filter({ $0.contains("noun") }).count == 1, suggests("noun", isNoun) { return "noun" }
        return nil
    }

    // MARK: Verbs

    private static func isVerb(_ cues: Cues, offered: Set<String>) -> Bool {
        guard let previous = cues.previous else { return false }
        return takesObjectPronoun(cues, after: previous) || hasPronounAsSubject(cues, previous)
            || isInfinitive(cues) || isAskedOrLet(cues, subject: previous) || isOnlyVerbOfQuestion(cues, subject: previous)
            || isPredicateOfPluralNoun(cues, subject: previous)
            || (cues.target.text == "live" && isAboutLives(cues, after: previous))
    }

    /// "The news upset her.": no noun is followed by "him" or "them", nor by "her" or "it" where nothing or a comma
    /// comes next ("the record her band made"). Not after an article or "be" ("Is the suspect him?", "Is this record it?").
    private static func takesObjectPronoun(_ cues: Cues, after previous: Cues.Word) -> Bool {
        guard let next = cues.next, !articlesAndPossessives.contains(previous.text) else { return false }
        let before = cues.words[cues.clause.lowerBound..<cues.targetIndex]
        guard previous.text == "to" || !before.contains(where: { formsOfBe.contains($0.text) }) else { return false }
        let afterNext = cues.afterNext
        switch next.text {
        case "me", "him", "them":
            return !["and", "or"].contains(afterNext?.text)   // "that record me and Tom made"
        case "her", "it":
            return afterNext?.followsPunctuation ?? true
        case "us":
            // "music to entrance us"; elsewhere it may be the country ("Project US").
            return previous.text == "to" && (afterNext?.followsPunctuation ?? true)
        case "themselves":
            // "The choir conduct themselves well", not "They built the console themselves", which stresses "they".
            return previous.partOfSpeech == "noun" && !cues.hasVerb(from: cues.clause.lowerBound, to: cues.targetIndex)
                && !cues.hasVerbAfterTarget
        default:
            return false
        }
    }

    /// "They abstract water", "the songs I record"; not "Are they content?", "a Phase I contract" or "We desert tribes
    /// are …".
    private static func hasPronounAsSubject(_ cues: Cues, _ subject: Cues.Word) -> Bool {
        guard ["i", "we", "they"].contains(subject.text), !cues.mayFollowRomanNumeral else { return false }
        // "The trouble is they conflict" has a clause of its own after "is"; "Nor were they close" has not.
        if let be = cues.indexOfBeBeforeSubject {
            return be > 0 && cues.words[be - 1].partOfSpeech == "noun" && cues.target.partOfSpeech == "noun"
        }
        return subject.text != "we" || cues.next?.partOfSpeech != "noun"
            || !cues.hasVerb(from: cues.targetIndex + 2, to: cues.clause.upperBound)
    }

    /// "He began to mouth the words", "how to house them"; after other words "to" may open a phrase with a noun
    /// ("put to use", "access to content", "agreed to contract changes").
    private static func isInfinitive(_ cues: Cues) -> Bool {
        guard cues.previous?.text == "to", let governor = cues.wordBeforePrevious else { return false }
        return wordsBeforeInfinitives.contains(governor.text)
    }

    /// "Did she contest it?", "Let them separate": a verb in its plain form comes after such a word and a pronoun.
    /// "This" may go with a noun ("Did this contract end?"), so then an object has to follow ("Did this upset you?").
    private static func isAskedOrLet(_ cues: Cues, subject: Cues.Word) -> Bool {
        guard let opener = cues.wordBeforePrevious else { return false }
        if opener.text == "let" { return ["it", "him", "them", "me", "us", "you"].contains(subject.text) }
        guard auxiliaryQuestions.contains(opener.text) else { return false }
        if subjectPronouns.contains(subject.text) { return true }
        // "Did anyone object?", not "Did anyone present object?"
        if ["anyone", "anybody", "someone", "somebody", "everyone", "everybody", "nobody"].contains(subject.text) {
            return !adjectivesAfterNouns.contains(cues.target.text)
        }
        // "Do this survey the right way" is an order.
        guard ["this", "that"].contains(subject.text), !["do", "don't"].contains(opener.text), let next = cues.next,
              !cues.hasVerbAfterTarget else { return false }
        // "Could this increase more than double?"
        if next.text == "more", cues.afterNext?.text == "than" { return false }
        return isObject(next) || (next.text == "with" && ["conflict", "contrast", "overlap"].contains(cues.target.text))
    }

    /// "Does your phone record calls?": "does" asks with a verb, and no other word is one.
    private static func isOnlyVerbOfQuestion(_ cues: Cues, subject: Cues.Word) -> Bool {
        let start = cues.clause.lowerBound
        guard start < cues.targetIndex - 1, subject.partOfSpeech == "noun", let next = cues.next,
              ["do", "does", "did", "don't", "doesn't", "didn't"].contains(cues.words[start].text),
              !adjectivesAfterNouns.contains(cues.target.text) else { return false }
        return isObject(next) && !cues.hasVerb(from: start + 1, to: cues.targetIndex) && !cues.hasVerbAfterTarget
    }

    /// Whether a word opens an object and cannot be the verb that a noun before it would need: a verb after "does" is
    /// in its plain form, never in -s ("Does this record calls?"), but "Did this project work?" may have "work" for one.
    private static func isObject(_ word: Cues.Word) -> Bool {
        articlesAndPossessives.contains(word.text) || objectsAfterThis.contains(word.text)
            || (word.partOfSpeech == "noun" && word.text.hasSuffix("s") && !word.text.hasSuffix("ss"))
    }

    /// The verb of a sentence that opens with a plural noun ("Metals contract when they cool", "These colours contrast
    /// well"), not the second half of a compound ("The sales contract this year was fair").
    private static func isPredicateOfPluralNoun(_ cues: Cues, subject: Cues.Word) -> Bool {
        let clause = cues.clause, opening = cues.words[clause.lowerBound]
        // An adjective may follow the noun it describes ("the people present when it began"), and the "plural" may be
        // the verb of a description ("Saves progress every five minutes").
        guard cues.followsPluralNoun, !attributivePlurals.contains(subject.text),
              !adjectivesAfterNouns.contains(cues.target.text), !verbsOfDescriptions.contains(subject.text) else { return false }
        let isBare = clause.lowerBound == cues.targetIndex - 1
        let hasVerbAfter = cues.hasVerbAfterTarget
        // "Do these colours contrast enough?", "Do metals conduct heat?"
        if auxiliaryQuestions.contains(opening.text), !isBare {
            guard !hasVerbAfter, !cues.hasVerb(from: clause.lowerBound + 1, to: cues.targetIndex) else { return false }
            guard let next = cues.next else { return cues.targetIndex == cues.words.count - 1 }
            return isPlainAdverb(next) || articlesAndPossessives.contains(next.text)
                || (next.partOfSpeech == "noun" && clause.lowerBound == cues.targetIndex - 2)
        }
        // An article may go with a compound: "The players contract ends soon".
        guard let next = cues.next, opening.partOfSpeech != "preposition", !articlesAndPossessives.contains(opening.text),
              !cues.hasVerb(from: clause.lowerBound, to: cues.targetIndex) else { return false }
        let afterNext = cues.afterNext
        // "when they cool", not "when signed"
        if subordinators.contains(next.text) {
            return afterNext.map { ["pronoun", "determiner", "noun"].contains($0.partOfSpeech) } ?? false
        }
        guard !hasVerbAfter else {
            // "Muscles contract and relax."
            return next.text == "and" && afterNext?.partOfSpeech == "verb" && cues.words.count == cues.targetIndex + 3
                && !["s", "ed"].contains { afterNext?.text.hasSuffix($0) ?? false }
        }
        if isPlainAdverb(next) { return true }
        // Without any other verb a full stop makes it a sentence, not a heading ("Rebels record deal").
        guard cues.endsWithStop, clause.lowerBound == 0 else { return false }
        switch next.partOfSpeech {
        case "noun": return true
        case "adjective": return afterNext?.partOfSpeech == "noun"
        case "preposition": return !["of", "for", "between", "by"].contains(next.text)
        default: return articlesAndPossessives.contains(next.text) || ["it", "us"].contains(next.text)
        }
    }

    /// An adverb that cannot be the verb itself, unlike "last" and "matter" in "Did the players contract last?".
    private static func isPlainAdverb(_ word: Cues.Word) -> Bool {
        word.partOfSpeech == "adverb" && !["last", "matter", "fast", "long", "close", "still", "better", "best"].contains(word.text)
    }

    /// "Some live quiet lives", "Let her live life her own way", "Many live miles away"; not "a live life drawing class".
    private static func isAboutLives(_ cues: Cues, after previous: Cues.Word) -> Bool {
        guard let next = cues.next, !["a", "an", "the"].contains(previous.text) else { return false }
        let afterNext = cues.afterNext
        switch next.text {
        case "life": return afterNext?.partOfSpeech != "noun"
        case "miles": return afterNext.map { ["away", "from", "apart"].contains($0.text) } ?? false
        default: return next.partOfSpeech == "adjective" && afterNext?.text == "lives"
        }
    }

    // MARK: Adjectives

    private static func isAdjective(_ cues: Cues, offered: Set<String>) -> Bool {
        if cues.target.text == "minute" { return meansTiny(cues) }
        guard let previous = cues.previous else { return false }
        // "Are they content?", "Is it live?": neither a verb nor, without an article, a thing that can be counted.
        if cues.asksWithBe {
            guard cues.next?.partOfSpeech != "noun" else { return false }
            if ["this", "that"].contains(previous.text) { return !offered.contains("noun") }
            return subjectPronouns.contains(previous.text)
                && (previous.text != "it" || !(uncountableNouns.contains(cues.target.text) || cues.target.text == "arithmetic"))
        }
        // "Are the rooms separate?", "Is this show live?"
        if cues.target.partOfSpeech == "verb", previous.partOfSpeech == "noun", cues.isInQuestionWithBe {
            // Not "in" or "by": "Is the house people live in old?"
            return cues.endsClause(orBefore: ["from", "on", "at", "now", "today", "tonight", "yet", "enough"])
        }
        if isOfDegree(cues, previous) { return true }
        // Below, the tagger has given a label the dictionary does not know the word by.
        guard !offered.contains("noun"), cues.target.partOfSpeech == "noun" else { return false }
        if let next = cues.next, next.partOfSpeech == "noun" || next.partOfSpeech == "adjective" {
            // "an articulate speaker", "in diffuse light"; "the animate command" is called by its verb.
            guard !namedByVerb.contains(next.text) else { return false }
            let opening = degrees.contains(previous.text) ? cues.wordBeforePrevious ?? previous : previous
            return determinersOfNouns.contains(opening.text) || prepositionsBeforeNouns.contains(opening.text)
        }
        // "The light was soft and diffuse."
        guard ["and", "but", "yet"].contains(previous.text), cues.targetIndex > 2,
              cues.words[cues.targetIndex - 2].partOfSpeech == "adjective",
              linkingWords.contains(cues.words[cues.targetIndex - 3].text) else { return false }
        return cues.endsClause
    }

    /// "Why are you this upset?", "It can be this compact": "this" as in "so", after "be" and perhaps its subject.
    private static func isOfDegree(_ cues: Cues, _ previous: Cues.Word) -> Bool {
        guard ["this", "that"].contains(previous.text), ["upset", "compact", "content"].contains(cues.target.text),
              cues.next.map({ $0.partOfSpeech == "preposition" }) ?? cues.endsClause,
              let before = cues.wordBeforePrevious else { return false }
        if ["be", "been", "being"].contains(before.text) { return true }
        guard personPronouns.contains(before.text), cues.targetIndex > 2 else { return false }
        return formsOfBe.contains(cues.words[cues.targetIndex - 3].text)
    }

    /// "minute" for tiny ("minute particles", "in minute detail"), not for time ("a five minute walk", "last minute
    /// changes", "the minute hand"), which the tagger labels alike.
    private static func meansTiny(_ cues: Cues) -> Bool {
        guard let next = cues.next, next.partOfSpeech == "noun" || next.partOfSpeech == "adjective" else { return false }
        let afterNext = cues.afterNext
        if let previous = cues.previous {
            if previous.isNumber || wordsBeforeMinutes.contains(previous.text) { return false }
            // "Every minute changes the odds" is about time: a plural does not follow "every".
            if ["a", "every", "each", "this", "that", "another"].contains(previous.text), next.text.hasSuffix("s") { return false }
            // So is "Call me the minute details are confirmed", but not "the minute details of the plan".
            if previous.text == "the", !(afterNext.map { ["in", "of", "to"].contains($0.text) } ?? false) { return false }
        } else if cues.targetIndex > 0, ![", ", "; ", ": "].contains(cues.gapFromPreviousWord) {
            return false   // "five-minute walk"
        }
        if tinyThings.contains(next.text) { return cues.previous?.text != "a" || !uncountableTinyThings.contains(next.text) }
        // A single minute of time needs an article: "into minute tatters".
        guard next.partOfSpeech == "noun", next.text.hasSuffix("s"), !minuteCompounds.contains(next.text) else { return false }
        return cues.previous.map { ["of", "in", "into", "with", "from"].contains($0.text) || $0.partOfSpeech == "verb" } ?? true
    }

    // MARK: Nouns

    private static func isNoun(_ cues: Cues, offered: Set<String>) -> Bool {
        guard let previous = cues.previous, let opening = cues.wordBeforeModifiers else { return false }
        if cues.target.text == "invalid" { return isPerson(cues, previous: previous, opening: opening) }
        // "her Act I entrance"
        if cues.followsRomanNumeral || followsPrepositionTo(cues) { return true }
        // "Note that reuse of the key is unsafe"; but "the man they suspect of theft", "what we use of it"
        if cues.target.partOfSpeech == "verb", cues.next?.text == "of", previous.partOfSpeech != "pronoun",
           !["suspect", "convict", "permit"].contains(cues.target.text) { return true }
        // "He had a stomach upset", but not "It made his stomach upset"
        if cues.target.text == "upset", ["stomach", "tummy"].contains(previous.text), let article = cues.wordBeforePrevious,
           ["a", "any", "no"].contains(article.text) { return true }
        if cues.followsPluralNoun { return isInCompound(cues, after: previous) }
        // "Will this contract be long?", "Is this upgrade free?": these questions have their verb already.
        if previous.text == "this", cues.target.partOfSpeech == "verb" {
            return cues.next.map {
                (cues.asksWithBe && !offered.contains("adjective")) || finiteAuxiliaries.contains($0.text) || $0.text == "be"
            } ?? false
        }
        guard determinersOfNouns.contains(opening.text),
              opening.text != "his" || cues.words.prefix(cues.targetIndex).dropLast().last?.text != "of" else { return false }
        if opening == previous {
            // "a rewrite followed"; a word that may be an adjective too has to end its phrase ("an upset in the final").
            return cues.target.partOfSpeech == "verb" || !offered.contains("adjective") || cues.endsClause(orBefore: ["of", "in"])
        }
        // "a weekly digest of the news", not "a little upset"; "The elderly digest it slowly" has a verb there.
        guard !offered.contains("adjective") else { return false }
        return ["a", "an"].contains(opening.text) || cues.next.map { $0.text == "of" || finiteAuxiliaries.contains($0.text) } ?? false
    }

    /// "Is it content or an advertisement?", not "Is it content with that?"
    private static func isThingAskedAbout(_ cues: Cues) -> Bool {
        cues.asksWithBe && cues.previous?.text == "it" && ["content", "arithmetic"].contains(cues.target.text)
            && cues.endsClause(orBefore: ["or", "and", "that", "you", "we"])
    }

    /// "subjected to abuse", "The talks led to conflict", "put to use": this "to" never opens an infinitive.
    private static func followsPrepositionTo(_ cues: Cues) -> Bool {
        guard cues.previous?.text == "to", let governor = cues.wordBeforePrevious,
              cues.next?.partOfSpeech != "noun", cues.next?.partOfSpeech != "adjective" else { return false }
        if ["exposed", "exposure", "subjected", "addicted"].contains(governor.text) { return true }
        if cues.target.text == "use" { return ["put", "puts", "putting"].contains(governor.text) }
        // "He was led to suspect it" has a verb.
        guard ["led", "leads", "leading"].contains(governor.text), cues.targetIndex > 2 else { return false }
        return !formsOfBe.contains(cues.words[cues.targetIndex - 3].text)
    }

    /// The second half of a compound whose first is a plural that seldom does anything itself: "The sales contract was
    /// signed", "The arms export ban was lifted", "The sports record still stands".
    private static func isInCompound(_ cues: Cues, after plural: Cues.Word) -> Bool {
        guard attributivePlurals.contains(plural.text), cues.target.partOfSpeech == "noun", let next = cues.next else {
            return false
        }
        let start = min(cues.clause.lowerBound, cues.targetIndex - 1), before = cues.words[start..<(cues.targetIndex - 1)]
        // Not "The goods the ships transport are …", "What systems record is …" or "That sales increase is obvious".
        let opener = start > 0 && !cues.words[start].followsPunctuation ? cues.words[start - 1].text : ""
        guard before.last.map({ determiners.contains($0.text) }) ?? true,
              !["noun", "pronoun"].contains(before.dropLast().last?.partOfSpeech),
              !relativeWords.contains(opener), !subordinators.contains(opener) else { return false }
        if finiteAuxiliaries.contains(next.text) { return true }
        if next.partOfSpeech == "noun", !before.isEmpty, let verb = cues.afterNext, finiteAuxiliaries.contains(verb.text) {
            return true
        }
        return onlyAttributivePlurals.contains(plural.text)
            && cues.hasVerb(from: cues.targetIndex + 1, to: cues.clause.upperBound)
            && !determiners.contains(next.text) && next.partOfSpeech != "pronoun"
    }

    /// "invalid" for a person: "an elderly invalid", "She was an invalid for years"; not what something was found to be
    /// ("declared the marriage invalid", "the second invalid") or "an invalid (or expired) code".
    private static func isPerson(_ cues: Cues, previous: Cues.Word, opening: Cues.Word) -> Bool {
        let article = cues.wordBeforePrevious?.text ?? ""
        if ["elderly", "aged", "helpless", "bedridden", "lifelong"].contains(previous.text) {
            return ["a", "an", "the"].contains(opening.text) || ["a", "an", "the"].contains(article)
        }
        // "an invalid for years", not "an invalid for loop"
        guard cues.endsClause(orBefore: ["who", "for", "in", "from", "since", "after", "at", "all"]),
              !["loop", "loops", "statement", "clause", "parameter", "block", "rule"].contains(cues.afterNext?.text ?? "") else {
            return false
        }
        return ["a", "an"].contains(previous.text)
            || (["wartime", "war", "chronic", "permanent", "virtual"].contains(previous.text) && ["a", "an"].contains(article))
    }

    // MARK: Labels in doubt

    /// Whether the tagger's label leaves the sentence with no verb ("These approximate real values.") or with one too
    /// many ("The people present this morning, however, disagreed"). The voice reads such a word.
    static func isLabelDoubtful(_ cues: Cues) -> Bool {
        guard cues.words.indices.contains(cues.targetIndex), let next = cues.next else { return false }
        if cues.target.text == "present", cues.target.partOfSpeech == "verb", cues.followsPluralNoun {
            return ["this", "today", "yesterday", "tonight", "last", "here", "at", "in", "on", "when", "during"].contains(next.text)
                && cues.hasVerb(from: cues.targetIndex + 2, to: cues.words.count)
        }
        return cues.endsWithStop && cues.targetIndex == 1 && cues.target.partOfSpeech != "verb"
            && ["these", "those", "some", "many", "most", "few", "others", "both", "all"].contains(cues.words[0].text)
            && !cues.words.contains { $0.partOfSpeech == "verb" }
    }

    /// Whether more than the tagger says that the target is a noun: "the main export", "the arms export ban".
    static func isCertainlyNoun(_ cues: Cues) -> Bool {
        if let previous = cues.previous, cues.followsPluralNoun { return isInCompound(cues, after: previous) }
        return cues.wordBeforeModifiers.map { determinersOfNouns.contains($0.text) || $0.text == "her" } ?? false
    }

    // MARK: Forms in -s

    /// The part of speech of a form in -s ("records"), a plural noun or a verb, where a word beside it allows no other
    /// ("He confines himself", "the confines of the town"). The voice reads the rest.
    static func partOfSpeechOfFormInS(_ tags: Tags, cues: Cues) -> String? {
        guard cues.words.indices.contains(cues.targetIndex), let previous = cues.previous else { return nil }
        // No plural follows these: "He confines himself", "This conflicts with it"; "this contents" is a slip.
        switch previous.text {
        case "he", "she": return "verb"
        case "it", "this":
            if tags.partOfSpeech == "verb" { return "verb" }
            let opensClause = previous.text == "this" && cues.clause.lowerBound == cues.targetIndex - 1
            if opensClause, let next = cues.next, !finiteAuxiliaries.contains(next.text) { return "verb" }
        default: break
        }
        let isDetermined = articlesAndPossessives.union(determinersOfPlurals).contains(previous.text)
        if !isDetermined, takesObject(cues, after: previous) { return "verb" }
        guard tags.partOfSpeech == "noun", let opening = cues.wordBeforeModifiers else { return nil }
        // Only a plural noun has these after it: "One of his records was broken", "The two new contracts were alike".
        if let next = cues.next, finiteAuxiliaries.contains(next.text),
           isDetermined || previous.isNumber || opening.isNumber || articlesAndPossessives.contains(opening.text) { return "noun" }
        if opening != previous {
            // "many different uses", but not "The dual contrasts with it"
            return ["many", "several", "few", "various", "these", "those"].contains(opening.text) ? "noun" : nil
        }
        let before = cues.wordBeforePrevious
        switch previous.text {
        case "the", "my", "your", "its", "our", "their", "both", "no", "some", "many", "several", "few", "various":
            return "noun"
        case "these", "those", "his":
            return before?.text == "of" ? nil : "noun"   // "One of those rejects it", "A friend of his objects"
        case "such":
            return before?.text == "as" ? nil : "noun"   // "The rule as such conflicts with it"
        case "her":
            return before == nil || before?.text == "and" ? "noun" : nil   // "What he told her conflicts with it"
        case "all", "other":
            return opensPhrase(before) ? "noun" : nil   // "It all conflicts", "The other objects to it"
        default:
            // "There are two objects", but not "Neither of the two objects to it" or "The study from 2020 presents …"
            return previous.isNumber && previous.text != "one" && !previous.isYear && opensPhrase(before) ? "noun" : nil
        }
    }

    /// "The news upsets her.", "The author confines himself to facts"; not "He signed the contracts himself".
    private static func takesObject(_ cues: Cues, after previous: Cues.Word) -> Bool {
        guard let next = cues.next else { return false }
        if ["himself", "herself", "itself"].contains(next.text) {
            return previous.partOfSpeech == "noun" && !cues.hasVerb(from: 0, to: cues.targetIndex)
        }
        return ["him", "them", "her", "it"].contains(next.text)
            && cues.afterNext?.followsPunctuation ?? true
    }

    /// Whether a noun phrase may start after `word`: at the start, or after a verb or "and".
    private static func opensPhrase(_ word: Cues.Word?) -> Bool {
        guard let word else { return true }
        return word.partOfSpeech == "verb" || word.partOfSpeech == "conjunction"
    }

    // MARK: Words

    /// Verbs that the target opens as a noun or an adverb.
    private static let compoundVerbs: [String: Set<String>] = [
        "project": ["manage", "managed", "managing"],
        "live": ["stream", "streamed", "streaming", "tweet", "blog", "chat"], "second": ["guess"],
    ]
    static let formsOfBe: Set<String> = ["am", "is", "are", "was", "were", "be", "been", "isn't", "aren't", "wasn't", "weren't"]
    /// "Did she …?", "Will this …?"
    private static let auxiliaryQuestions: Set<String> = [
        "do", "does", "did", "will", "would", "shall", "should", "can", "could", "may", "might", "must",
        "don't", "doesn't", "didn't", "won't", "wouldn't", "shouldn't", "can't", "couldn't",
    ]
    /// Always followed by an infinitive after "to".
    private static let wordsBeforeInfinitives: Set<String> = [
        "begin", "begins", "began", "begun", "want", "wants", "wanted", "try", "tries", "tried", "trying", "hope", "hopes",
        "hoped", "decide", "decides", "decided", "refuse", "refuses", "refused", "manage", "managed", "fail", "fails", "failed",
        "seem", "seems", "seemed", "tend", "tends", "tended", "started", "able", "unable", "willing", "unwilling", "eager",
        "reluctant", "likely", "unlikely", "how", "whether",
    ]
    /// Objects in "Did this upset you?" and "Does this record audio?"; most other nouns there may be verbs ("Did this
    /// project work?").
    private static let objectsAfterThis: Set<String> = [
        "you", "me", "us", "anyone", "anybody", "anything", "everyone", "everybody", "everything", "someone", "something",
        "much", "many", "more", "enough", "any", "people", "audio", "video", "data", "electricity", "energy", "information",
        "memory", "money",
    ]
    private static let articlesAndPossessives: Set<String> = [
        "a", "an", "the", "my", "your", "his", "her", "its", "our", "their",
    ]
    /// Never the subject or object of a verb that follows ("some object", "let her present it", "Does this record it?").
    private static let determinersOfNouns: Set<String> = [
        "a", "an", "the", "my", "your", "his", "its", "our", "their", "every", "no",
    ]
    private static let determiners: Set<String> = articlesAndPossessives.union([
        "this", "these", "those", "every", "each", "another", "some", "any", "no",
    ])
    /// Not "that", which the tagger calls a preposition where it opens a clause ("filters that diffuse light").
    private static let prepositionsBeforeNouns: Set<String> = [
        "in", "of", "with", "by", "for", "from", "into", "under", "through", "without",
    ]
    static let degrees: Set<String> = ["very", "more", "most", "less", "quite", "rather", "so", "too", "highly", "fairly"]
    /// "the animate command", "the separate function"
    private static let namedByVerb: Set<String> = [
        "command", "commands", "program", "function", "method", "option", "operator", "keyword", "button", "tool",
    ]
    private static let determinersOfPlurals: Set<String> = quantifiers.union(["these", "those", "all", "both", "some", "any", "no"])
    static let quantifiers: Set<String> = ["many", "several", "few", "other", "such", "various"]
    private static let subordinators: Set<String> = [
        "when", "whenever", "if", "as", "because", "while", "although", "though", "whereas", "unless", "until",
    ]
    private static let relativeWords: Set<String> = [
        "that", "what", "whatever", "which", "who", "whom", "where", "when", "how", "why",
    ]
    /// "the people present", "clothes appropriate for the weather"
    private static let adjectivesAfterNouns: Set<String> = [
        "present", "content", "live", "close", "perfect", "absent", "appropriate", "subordinate", "separate",
    ]
    /// Verbs that open the description of a program or a button, where the tagger takes them for plural nouns.
    private static let verbsOfDescriptions: Set<String> = [
        "adds", "adjusts", "allows", "applies", "builds", "calls", "changes", "checks", "clears", "computes", "controls",
        "converts", "copies", "creates", "defines", "deletes", "determines", "disables", "displays", "downloads",
        "enables", "exports", "extracts", "filters", "finds", "fixes", "forces", "formats", "gets", "handles", "hides",
        "holds", "ignores", "imports", "inserts", "installs", "limits", "lists", "loads", "maps", "marks", "matches",
        "merges", "moves", "opens", "parses", "performs", "prevents", "prints", "processes", "provides", "reads",
        "records", "removes", "replaces", "requires", "resets", "restores", "returns", "runs", "saves", "selects",
        "sends", "sets", "shows", "sorts", "specifies", "splits", "starts", "stops", "stores", "supports", "switches",
        "takes", "tests", "toggles", "turns", "unifies", "updates", "uploads", "uses", "validates", "verifies", "waits",
        "writes",
    ]
    /// Plurals that describe the noun after them ("arms export", "sports record"), and units of measure ("800 metres
    /// record").
    private static let attributivePlurals: Set<String> = [
        "accounts", "admissions", "affairs", "arms", "awards", "careers", "claims", "communications", "customs",
        "drugs", "earnings", "economics", "fees", "futures", "games", "goods", "graphics", "jobs", "logistics",
        "mathematics", "needs", "news", "operations", "parts", "physics", "politics", "relations",
        "resources", "rights", "sales", "savings", "securities", "services", "sports", "stocks", "supplies",
        "systems", "works",
        "metres", "meters", "kilometres", "miles", "yards", "feet", "years", "months", "weeks", "days", "hours",
        "minutes", "seconds", "pounds", "dollars", "euros",
    ]
    /// Plurals that hardly ever do anything themselves.
    private static let onlyAttributivePlurals: Set<String> = ["arms", "customs", "goods", "jobs", "sales", "savings", "sports"]
    /// A length of time follows ("five minute walk", "last minute changes") or an instrument reads arc minutes.
    private static let wordsBeforeMinutes: Set<String> = [
        "half", "quarter", "first", "second", "third", "last", "final", "next", "same", "per", "extra", "added",
        "additional", "opening", "closing", "full", "whole", "single", "arc",
    ]
    private static let minuteCompounds: Set<String> = [
        "hands", "books", "men", "takers", "steaks", "marks", "markers", "intervals", "increments", "walks", "breaks",
        "silences", "bursts", "sessions", "rounds", "slots", "segments", "blocks", "steps", "timers", "noodles",
    ]
    private static let tinyThings: Set<String> = [
        "adjustment", "adjustments", "alteration", "alterations", "amount", "amounts", "attention", "bubbles", "care",
        "chance", "change", "changes", "concentration", "concentrations", "crack", "cracks", "creature", "creatures",
        "crystal", "crystals", "detail", "details", "difference", "differences", "dose", "doses", "dot", "dots", "droplet",
        "droplets", "examination", "fraction", "fractions", "fragment", "fragments", "grain", "grains", "handwriting", "hole",
        "holes", "insects", "inspection", "movement", "movements", "observation", "organism", "organisms", "particle",
        "particles", "percentage", "piece", "pieces", "portion", "portions", "precision", "proportion", "proportions",
        "quantities", "quantity", "scratch", "scratches", "scrutiny", "size", "speck", "specks", "spots", "structures",
        "trace", "traces", "tumour", "tumours", "variation", "variations",
    ]
    /// They take no article: "with minute care", but "After a minute care staff came".
    private static let uncountableTinyThings: Set<String> = ["attention", "care", "concentration", "precision", "scrutiny"]
}

extension ReadingInContext.Cues.Word {
    /// "5", "10,000", "90th" or "ten".
    var isNumber: Bool { text.first?.isNumber == true || Self.numbers.contains(text) }

    /// "2020", as in "the study from 2020".
    var isYear: Bool { text.count == 4 && text.allSatisfy(\.isNumber) }

    private static let numbers: Set<String> = [
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "fifteen",
        "twenty", "thirty", "forty", "fifty", "sixty", "ninety", "hundred", "thousand",
    ]
}

extension ReadingInContext.Cues {
    var target: Word { words[targetIndex] }

    /// The word before the target on its line, with nothing but spaces between.
    var previous: Word? {
        targetIndex > 0 && hasSameLineWhitespaceGapFromPreviousWord ? words[targetIndex - 1] : nil
    }

    /// The word before that, past a "not": "did" for "didn't it upset".
    var wordBeforePrevious: Word? {
        indexBeforePrevious.map { words[$0] }
    }

    private var indexBeforePrevious: Int? {
        guard previous != nil, targetIndex > 1, !words[targetIndex - 1].followsPunctuation else { return nil }
        var index = targetIndex - 2
        while index > 0, ["n't", "not"].contains(words[index].text), !words[index].followsPunctuation { index -= 1 }
        return index
    }

    /// The word after the target, with nothing but white space between.
    var next: Word? {
        hasWhitespaceGap && words.indices.contains(targetIndex + 1) ? words[targetIndex + 1] : nil
    }

    /// The word after that.
    var afterNext: Word? { words.dropFirst(targetIndex + 2).first }

    /// The word before the adjectives, "very" and the like in front of the target: "a" for "a very young conscript",
    /// "many" for "many different uses".
    var wordBeforeModifiers: Word? {
        guard previous != nil else { return nil }
        var index = targetIndex - 1
        while index > 0, !words[index].followsPunctuation, isModifier(words[index]) { index -= 1 }
        return words[index]
    }

    private func isModifier(_ word: Word) -> Bool {
        (word.partOfSpeech == "adjective" && !ReadingInContext.quantifiers.contains(word.text))
            || ReadingInContext.degrees.contains(word.text)
    }

    /// The form of "be" before the word in front of the target: "are" for "Are they …" and "The trouble is they …".
    var indexOfBeBeforeSubject: Int? {
        indexBeforePrevious.flatMap { ReadingInContext.formsOfBe.contains(words[$0].text) ? $0 : nil }
    }

    /// Whether the target comes after "be" and its subject, turned round: "Are they …", "How is it …", "Nor were they …".
    var asksWithBe: Bool {
        guard let index = indexOfBeBeforeSubject else { return false }
        return index == 0 || words[index].followsPunctuation
            || ["how", "why", "when", "where", "what", "and", "but", "so", "or", "nor", "neither", "only", "then", "never"]
            .contains(words[index - 1].text)
    }

    /// Whether the "I" before the target counts a phase, an act or a war: "the World War I conflict".
    var followsRomanNumeral: Bool {
        guard previous?.text == "i", let counted = wordBeforePrevious else { return false }
        return counted.isCapitalised && Self.countedThings.contains(counted.text)
    }

    /// The same, or a noun the "I" may count: "a type I defect", "the Henry I portrait".
    var mayFollowRomanNumeral: Bool {
        guard previous?.text == "i", let counted = wordBeforePrevious else { return false }
        return followsRomanNumeral || (counted.isCapitalised && targetIndex > 2)
            || ["phase", "type", "class", "stage", "grade", "tier", "category", "level"].contains(counted.text)
    }

    /// Whether the clause is a question whose verb is "be", so that no other can follow: "Are the rooms …".
    var isInQuestionWithBe: Bool {
        let start = clause.lowerBound
        return start < targetIndex - 1 && ReadingInContext.formsOfBe.contains(words[start].text)
            && !words[(start + 1)..<targetIndex].contains { $0.text == "to" || $0.partOfSpeech == "verb" }
    }

    private static let countedThings: Set<String> = [
        "war", "phase", "act", "part", "type", "class", "stage", "grade", "tier", "category", "level", "chapter", "volume",
        "book", "section", "article", "title", "division", "group", "round",
    ]

    /// The words from the last mark or conjunction before the target to the next one after it.
    var clause: Range<Int> {
        var start = targetIndex, end = targetIndex + 1
        while start > 0, !words[start].followsPunctuation, !Self.clauseOpeners.contains(words[start - 1].text) { start -= 1 }
        while end < words.count, !words[end].followsPunctuation, !Self.clauseOpeners.contains(words[end].text),
              !isInfinitive(at: end) { end += 1 }
        return start..<end
    }

    private func isInfinitive(at index: Int) -> Bool {
        words[index].text == "to" && words.indices.contains(index + 1) && words[index + 1].partOfSpeech == "verb"
    }

    /// Whether one of the words from `start` up to `end` is a verb; one in -ing ("rising fees") is not a clause's own.
    func hasVerb(from start: Int, to end: Int) -> Bool {
        start < end && words[start..<end].contains {
            $0.partOfSpeech == "verb" && (!$0.text.hasSuffix("ing") || ["bring", "sing", "ring", "swing"].contains($0.text))
        }
    }

    var hasVerbAfterTarget: Bool { hasVerb(from: targetIndex + 1, to: words.count) }

    /// Whether the sentence ends with the target, or a mark that parts clauses comes next: not a bracket, a stroke or
    /// a comma, after which its phrase may go on ("an invalid (or expired) code", "the close, humid air").
    var endsClause: Bool {
        targetIndex == words.count - 1 || [".", "!", "?", ";", ":", "…"].contains { gapToNextWord.hasPrefix($0) }
    }

    /// The same, or one of `words` comes next.
    func endsClause(orBefore words: Set<String>) -> Bool {
        next.map { words.contains($0.text) } ?? endsClause
    }

    private static let clauseOpeners: Set<String> = [
        "and", "but", "or", "so", "that", "which", "who", "when", "whenever", "if", "as", "because", "while", "although",
        "though", "whereas", "unless", "until", "where", "how", "why", "what", "whether", "than",
    ]
}
