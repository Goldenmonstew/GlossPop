import Foundation

/// Homographs whose readings share a part of speech, told apart by what the words beside them say: a row that broke
/// out over money, someone who dove into a pool or wound a clock, the bow of a ship, the axes of a graph. A word
/// somewhere else in the sentence does not count ("They put a red bow on the new boat").
extension ReadingInContext {
    /// Sounds of the reading the sentence calls for, as in the tables of collocations; nil when it does not tell.
    static func spellingsFromSentence(in cues: Cues) -> [String]? {
        guard cues.words.indices.contains(cues.targetIndex) else { return nil }
        switch (cues.target.text, cues.target.partOfSpeech == "verb") {
        case ("row", false) where isQuarrel(cues): return ["raʊ"]
        case ("bow", false) where isOfShip(cues): return ["baʊ"]
        case ("aged", false) where isElderly(cues): return ["eɪdʒɪd", "eɪdʒəd"]
        case ("close", false) where isEnd(cues): return ["kləʊz", "kloʊz"]
        case ("tear", _) where isRip(cues): return ["tɛ"]
        case ("lead", _) where isMetal(cues): return ["lɛd"]
        case ("dove", true) where isPastOfDive(cues): return ["dəʊv", "doʊv"]
        case ("wound", true) where isPastOfWind(cues): return ["waʊnd"]
        case ("wind", _) where isOfRoads(cues): return ["waɪnd", "wʌɪnd"]
        case ("relay", true) where isPassedOn(cues): return ["rɪleɪ"]
        default: return nil
        }
    }

    /// The reading of a plural that another word shares ("axes", of "axis" and "axe"), among the groups of the
    /// first, when the words beside it speak of that one: "the x and y axes", "axes of symmetry", "the axes of the graph".
    static func sharedPluralGroup(for word: String, in groups: [PronunciationGroup], cues: Cues) -> PronunciationGroup? {
        guard word.lowercased() == "axes" else { return nil }
        let after = cues.next?.text == "of" ? cues.words.dropFirst(cues.targetIndex + 2).prefix(3).map(\.text) : []
        let isNamed = cues.previous.map { axisKinds.contains($0.text) } ?? false
        return isNamed || after.contains(where: axisOwners.contains) ? groups.first { $0.label.hasPrefix("plural") } : nil
    }

    // MARK: Row

    /// "row" for a quarrel: one that broke out, or a row with someone or about something ("after a row with his boss",
    /// "There was a row among the oarsmen about how to row"), not a line of things ("in the same row with him", "a new
    /// row over the weekend", "the row over there").
    private static func isQuarrel(_ cues: Cues) -> Bool {
        guard let next = cues.next, let article = cues.previous,
              !cues.words.contains(where: { wordsOfLines.contains($0.text) }) else { return false }
        let following = Array(cues.words[(cues.targetIndex + 1)...])
        func text(_ index: Int) -> String? { following.indices.contains(index) ? following[index].text : nil }
        if ["broke", "breaks"].contains(next.text), text(1) == "out" { return true }
        // "The whole row erupted in cheers"
        if quarrelVerbs.contains(next.text) { return !["in", "into", "with"].contains(text(1)) }

        // Any other word before it may count lines or places: "the next row with her husband", "Do that row over again".
        let opener = cues.wordBeforePrevious?.text
        guard article.text == "a", opener.map(wordsBeforeQuarrels.contains) ?? (cues.targetIndex == 1) else {
            // "The row over pay goes on"; places have an article there ("The row over the door").
            return article.text == "the" && cues.targetIndex == 1 && ["over", "about"].contains(next.text)
                && following.dropFirst().first.map { isTopic($0) && $0.partOfSpeech == "noun" } ?? false
        }
        if next.text == "with", let other = text(1) {
            // "a row with him last night", not "a row with him in it"
            if ["him", "her", "me", "us", "them"].contains(other),
               text(2).map({ ["about", "over", "yesterday", "last", "this", "today"].contains($0) }) ?? true { return true }
            return opponents.contains(other) || (determinersOfOpponents.contains(other) && text(2).map(opponents.contains) ?? false)
        }
        // "a row about money", and past the people in it: "a row among the oarsmen about how to row".
        let reach = ["among", "between"].contains(next.text) ? 6 : 1
        guard let topic = following.prefix(reach).firstIndex(where: { ["about", "over"].contains($0.text) }),
              following.indices.contains(topic + 1),
              !following[..<topic].contains(where: { $0.partOfSpeech == "verb" }) else { return false }
        let hasArticle = articles.contains(following[topic + 1].text)
        guard let subject = following.dropFirst(topic + (hasArticle ? 2 : 1)).first else { return false }
        return isTopic(subject) && !(hasArticle && following[topic + 1].text != "the" && lengths.contains(subject.text))
    }

    /// Not where or when a row is planted, or how long it is: "over there", "over the weekend", "about ten feet long".
    private static func isTopic(_ word: Cues.Word) -> Bool {
        !word.followsPunctuation && !word.isNumber && !placesAndTimes.contains(word.text)
    }

    // MARK: Past forms

    /// "dove" for dived: tagged as a verb and followed by where to, or said of a person ("She dove in"); not the bird
    /// the tagger takes for a verb ("The turtle dove in the tree").
    private static func isPastOfDive(_ cues: Cues) -> Bool {
        guard let next = cues.next else { return false }
        if let previous = cues.previous {
            if ["he", "she", "they", "we", "i", "who"].contains(previous.text), directions.contains(next.text) { return true }
            if ["determiner", "adjective"].contains(previous.partOfSpeech) || kindsOfDove.contains(previous.text) { return false }
        }
        return divingWords.contains(next.text)
    }

    /// "wound" for the past of wind: after "he", "was" or "has", where to wound has another form, and of a road or a
    /// river that wound somewhere; not "Did he wound him?" or "Don't let it wound your pride".
    private static func isPastOfWind(_ cues: Cues) -> Bool {
        guard let previous = cues.previous else { return false }
        // "It was wound tightly", not "There was wound care".
        if previous.partOfSpeech == "verb",
           formsOfBe.contains(previous.text) || ["has", "have", "had", "having", "being", "got"].contains(previous.text) {
            return cues.next?.partOfSpeech != "noun"
        }
        let before = cues.wordBeforePrevious
        if previous.partOfSpeech == "pronoun", ["he", "she", "it"].contains(previous.text) {
            guard let before else { return true }
            if ["has", "had"].contains(before.text) { return true }
            return !auxiliaries.contains(before.text) && !causatives.contains(before.text) && before.text != "to"
        }
        guard windingThings.contains(previous.text), let next = cues.next else { return false }
        return windingWords.contains(next.text) && !cues.hasVerb(from: cues.targetIndex + 1, to: cues.clause.upperBound)
    }

    /// "The roads wind through the hills", which the tagger takes for two nouns.
    private static func isOfRoads(_ cues: Cues) -> Bool {
        guard let things = cues.previous?.text, things.hasSuffix("s"), let next = cues.next else { return false }
        return windingThings.contains(String(things.dropLast())) && windingWords.contains(next.text)
    }

    /// "relay" for passing something on ("Please relay the message"), which the dictionary files as a verb beside
    /// laying a track again; not "relay stations", which the tagger may take for a verb.
    private static func isPassedOn(_ cues: Cues) -> Bool {
        let rest = cues.words[(cues.targetIndex + 1)..<cues.clause.upperBound]
        if rest.contains(where: { thingsLaid.contains($0.text) }) { return false }
        if let next = cues.next, imperativeObjects.contains(next.text) { return true }
        guard let previous = cues.previous else { return false }
        return ["to", "please", "not", "i", "we", "they", "you"].contains(previous.text) || auxiliaries.contains(previous.text)
    }

    // MARK: Other words

    /// "an aged parent", "care for the aged"; not "a middle-aged man" or "an aged cheese".
    private static func isElderly(_ cues: Cues) -> Bool {
        if cues.targetIndex > 0, cues.gapFromPreviousWord.hasSuffix("-") || cues.previous?.text == "middle" { return false }
        return cues.next.map { elderly.contains($0.text) } ?? (cues.previous?.text == "the" && cues.endsClause)
    }

    /// "close" for an end: "The afternoon drew to a close", "at the close of trading"; not "He came to a close friend"
    /// or "trapped by the close, humid air".
    private static func isEnd(_ cues: Cues) -> Bool {
        guard let article = cues.previous?.text, let before = cues.wordBeforePrevious?.text else { return false }
        if before == "to", article == "a" {
            return cues.endsClause(orBefore: ["in", "on", "at", "with", "by", "after", "when", "as", "before"])
        }
        return article == "the" && ["at", "by", "until", "before"].contains(before) && cues.endsClause(orBefore: ["of"])
    }

    /// "tear" for a rip: "wear and tear", "a tear in the fabric", "Tear along the line"; not "shed a tear in public".
    private static func isRip(_ cues: Cues) -> Bool {
        if cues.targetIndex == 0, let next = cues.next,
           ["along", "off", "here", "open", "up", "out"].contains(next.text) { return true }
        if cues.previous?.text == "and", cues.wordBeforePrevious?.text == "wear" { return true }
        // "She wiped away a tear in the tent."
        guard cues.next?.text == "in", cues.target.partOfSpeech != "verb",
              !cues.words[..<cues.targetIndex].contains(where: { wordsBeforeTears.contains($0.text) }) else { return false }
        return cues.words.dropFirst(cues.targetIndex + 2).prefix(4).contains { thingsTorn.contains($0.text) }
    }

    /// "lead" for the metal: "Is it lead?", "exposed to lead"; not "Is it lead singer or …".
    private static func isMetal(_ cues: Cues) -> Bool {
        guard let previous = cues.previous, let before = cues.wordBeforePrevious,
              ["determiner", "preposition"].contains(cues.next?.partOfSpeech) || cues.endsClause(orBefore: ["or", "and"]) else {
            return false
        }
        return (previous.text == "it" && cues.asksWithBe)
            || (previous.text == "to" && ["exposed", "exposure"].contains(before.text))
    }

    /// "bow" for the front of a ship: "the ship's bow", "the bow of the boat", "from bow to stern", "at the bow".
    private static func isOfShip(_ cues: Cues) -> Bool {
        let before = cues.wordBeforePrevious?.text
        if let previous = cues.previous?.text {
            if ["ship's", "boat's", "vessel's", "yacht's", "canoe's", "starboard"].contains(previous) { return true }
            if before == "stern", ["and", "to", "or"].contains(previous) { return true }
        }
        let after = cues.words.dropFirst(cues.targetIndex + 1).prefix(4).map(\.text)
        if cues.next != nil, after.count > 1, ["and", "to", "or"].contains(after[0]), after[1] == "stern" { return true }
        let isNamed = cues.previous?.text == "the"
        if isNamed, cues.next?.text == "of", after.contains(where: ships.contains) { return true }
        // "He stood at the bow", with a ship in the sentence
        return isNamed && before.map { ["at", "in", "over", "from", "towards", "across", "off", "near"].contains($0) } ?? false
            && cues.words.contains { ships.contains($0.text) }
    }

    // MARK: Words

    private static let articles: Set<String> = ["a", "an", "the", "his", "her", "my", "your", "our", "their", "its"]
    private static let quarrelVerbs: Set<String> = [
        "erupted", "erupts", "ensued", "ensues", "escalated", "escalates", "flared", "raged", "rages", "rumbled",
        "rumbles", "deepened", "deepens", "intensified",
    ]
    /// "There was a row over pay", "after a row about money", "started a row with him".
    private static let wordsBeforeQuarrels: Set<String> = [
        "was", "is", "after", "amid", "despite", "following", "by", "into", "over", "started", "provoked", "triggered", "prompted",
    ]
    private static let determinersOfOpponents: Set<String> = ["the", "a", "his", "her", "my", "your", "our", "their", "another"]
    private static let opponents: Set<String> = [
        "wife", "husband", "boss", "mother", "father", "mum", "dad", "parents", "sister", "brother", "son", "daughter",
        "neighbour", "neighbours", "girlfriend", "boyfriend", "partner", "manager", "landlord", "teacher", "colleague",
        "colleagues", "friend", "man", "woman", "police", "council", "government", "coach", "editor", "referee",
        "minister", "ministers", "union", "unions",
    ]
    /// Lines of cells, seats, plants and stitches.
    private static let wordsOfLines: Set<String> = [
        "column", "columns", "table", "tables", "cell", "cells", "header", "headers", "spreadsheet", "database", "insert",
        "drag", "hover", "paste", "seat", "seats", "sat", "sit", "chairs", "knit", "stitch", "stitches", "rows", "plant",
        "planted", "garden", "beans",
    ]
    private static let placesAndTimes: Set<String> = [
        "there", "here", "to", "by", "from", "and", "or", "in", "at", "on", "halfway", "half", "which", "again", "time",
        "lunch", "dinner", "christmas", "easter", "weekend", "week", "month", "year", "years", "summer", "winter", "spring",
        "autumn", "holidays", "last", "next", "past", "same", "size", "length", "width", "height", "middle", "door", "window",
        "road", "street", "fence", "wall", "hill", "bridge", "river", "field", "top", "edge", "other", "as", "this", "that",
        "every", "each", "level", "equal",
    ]
    private static let lengths: Set<String> = [
        "foot", "metre", "meter", "yard", "mile", "inch", "third", "quarter", "dozen", "hundred", "hand",
    ]

    private static let elderly: Set<String> = [
        "parent", "parents", "mother", "father", "man", "men", "woman", "women", "people", "person", "couple", "lady",
        "gentleman", "aunt", "uncle", "grandmother", "grandfather", "relative", "relatives", "widow", "population",
    ]

    /// They follow the bird too, so only after a person.
    private static let directions: Set<String> = ["in", "to", "for", "on", "out", "across", "over", "from", "back"]
    private static let divingWords: Set<String> = [
        "into", "off", "under", "beneath", "underneath", "headfirst", "headlong", "straight", "deep", "down", "towards",
        "toward", "behind", "right", "through",
    ]
    private static let kindsOfDove: Set<String> = ["turtle", "rock", "stock", "ground", "mourning"]

    private static let windingThings: Set<String> = [
        "river", "road", "path", "stream", "track", "trail", "lane", "street", "canal", "creek", "brook", "staircase",
        "corridor", "queue", "procession", "parade", "crowd", "line", "route", "train", "vine", "ivy", "snake",
    ]
    private static let windingWords: Set<String> = [
        "through", "around", "round", "along", "across", "past", "between", "into", "towards", "up", "down", "its", "his",
        "her", "their", "itself", "back", "upwards", "downwards",
    ]
    /// What is relaid rather than passed on.
    private static let thingsLaid: Set<String> = [
        "track", "tracks", "cable", "cables", "pipe", "pipes", "carpet", "carpets", "turf", "lawn", "tiles", "floor",
        "flooring", "floorboards", "patio", "paving", "slabs", "bricks", "stones", "cobbles", "road", "surface", "table",
        "tablecloth", "foundations",
    ]
    private static let wordsBeforeTears: Set<String> = [
        "shed", "sheds", "shedding", "wipe", "wiped", "wiping", "brush", "brushed", "brushing", "blink", "blinked", "fought",
        "fight", "fighting", "cry", "cried", "crying", "wept", "weep", "hold", "held", "holding", "stifled", "dab", "dabbed",
    ]
    private static let thingsTorn: Set<String> = [
        "dress", "shirt", "sleeve", "jeans", "trousers", "skirt", "coat", "jacket", "jumper", "tights", "stockings", "pocket",
        "seam", "hem", "lining", "fabric", "cloth", "canvas", "sail", "tent", "net", "curtain", "sheet", "paper", "page", "map",
        "bag", "seat", "upholstery", "leather", "roof", "hose", "muscle", "ligament", "tendon", "cartilage", "retina", "skin",
        "membrane", "artery",
    ]
    private static let ships: Set<String> = [
        "ship", "ships", "boat", "boats", "vessel", "yacht", "canoe", "kayak", "ferry", "dinghy", "barge", "trawler", "tanker",
    ]

    /// "the y axes", "the vertical axes"
    private static let axisKinds: Set<String> = [
        "x", "y", "z", "vertical", "horizontal", "perpendicular", "orthogonal", "parallel", "coordinate", "optical",
        "crystallographic", "graph", "chart", "plot",
    ]
    /// "the axes of the graph", "three axes of symmetry"
    private static let axisOwners: Set<String> = [
        "graph", "graphs", "chart", "charts", "plot", "symmetry", "rotation", "ellipse", "coordinates", "crystal", "earth",
        "planets",
    ]
}
