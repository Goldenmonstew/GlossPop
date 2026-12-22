import Foundation

/// Place names spelt like an everyday word but said otherwise: "Reading", "Nice" and "Mobile". The dictionary
/// look-up answers with the everyday word, so the names and their readings are kept here.
enum PlaceNameReading {
    /// The place's reading and then the everyday word's, when the words around `run` show that it names the
    /// place; nil for every other word and sentence ("Reading is fun", "Have a Nice Day"). Blocking tagger work.
    static func groups(for run: SentenceRun, in text: String, language: String) -> [PronunciationGroup]? {
        guard let entry = entries[run.text], HeadwordReadings.isEnglish(language),
              let runs = SentenceTokens.runs(of: text, language: language, maxWords: .max),
              let index = runs.firstIndex(where: { $0.range == run.range }),
              isPlace(run.text, Surroundings(of: index, in: runs), partOfSpeech: {
                  ReadingInContext.partOfSpeech(of: $0.range, in: text, language: language)
              }) else { return nil }
        return [entry.place, entry.word]
    }

    private struct Entry {
        let place: PronunciationGroup
        let word: PronunciationGroup

        init(place: (british: String, american: String), word: (british: String, american: String)) {
            func group(_ label: String, _ ipa: (british: String, american: String)) -> PronunciationGroup {
                PronunciationGroup(label: label, variants: [
                    PronunciationVariant(accent: .british, ipa: ipa.british),
                    PronunciationVariant(accent: .american, ipa: ipa.american),
                ])
            }
            self.place = group("noun", place)
            self.word = group("", word)
        }
    }

    private static let entries: [String: Entry] = [
        "Reading": Entry(place: ("ˈrɛdɪŋ", "ˈrɛdɪŋ"), word: ("ˈriːdɪŋ", "ˈridɪŋ")),
        "Nice": Entry(place: ("niːs", "nis"), word: ("nʌɪs", "naɪs")),
        "Mobile": Entry(place: ("məʊˈbiːl", "moʊˈbil"), word: ("ˈməʊbʌɪl", "ˈmoʊb(ə)l")),
    ]

    /// The words around a name, as they are written.
    private struct Surroundings {
        /// The words just before it on the same line, nearest first, with nothing but spaces between.
        var before: [String] = []
        /// The word just after it, and what parts the two.
        var next: SentenceRun?
        var gapToNext = ""
        /// The word after that.
        var afterNext: String?
        /// The other words of its sentence.
        var others: [String] = []

        init(of index: Int, in runs: [SentenceRun]) {
            func isSpace(_ run: SentenceRun) -> Bool { run.text.allSatisfy { $0.isWhitespace && !$0.isNewline } }
            func endsSentence(_ run: SentenceRun) -> Bool { run.text.contains { $0.isNewline || ".!?".contains($0) } }
            var isAdjacent = true
            for run in runs[..<index].reversed() {
                if run.kind == .word {
                    others.append(run.text)
                    if isAdjacent { before.append(run.text) }
                } else if endsSentence(run) {
                    break
                } else if !isSpace(run) {
                    isAdjacent = false
                }
            }
            for run in runs[(index + 1)...] {
                if run.kind == .word {
                    if next == nil { next = run } else if afterNext == nil { afterNext = run.text }
                    others.append(run.text)
                } else if endsSentence(run) {
                    break
                } else if next == nil {
                    gapToNext = run.text
                }
            }
        }

        /// The word after the name with only spaces between.
        var adjacentNext: SentenceRun? { gapToNext.allSatisfy { $0.isWhitespace && !$0.isNewline } ? next : nil }
    }

    private static func isPlace(
        _ name: String, _ words: Surroundings, partOfSpeech: (SentenceRun) -> String?
    ) -> Bool {
        let next = words.adjacentNext
        switch name {
        case "Mobile":
            return words.next?.text == "Alabama" && [", ", " "].contains(words.gapToNext)
        case "Reading":
            if let next, readingInstitutions.contains(next.text.lowercased()) { return isInstitution(next, words) }
            // "the University of Reading", not "the joy of Reading"
            if words.before.first == "of", let head = words.before.dropFirst().first {
                return ["university", "town", "borough", "centre", "outskirts"].contains(head.lowercased())
            }
            guard words.others.allSatisfy({ !schoolWords.contains($0.lowercased()) }),
                  words.before.dropFirst().first.map({ !learningHeads.contains($0.lowercased()) }) ?? true else { return false }
        default: break
        }
        // In a title every word that matters is capitalised ("Getting Boys into Reading"), so its capital says nothing.
        guard let previous = words.before.first,
              placePrepositions.contains(name == "Nice" ? previous.lowercased() : previous),
              words.others.contains(where: { $0.first?.isLowercase == true && !titleLowercase.contains($0) }) else { return false }
        guard let next else { return true }
        // "in Nice weather" and "to Reading Music" go on with what the everyday word describes or reads.
        if ["last", "next", "airport"].contains(next.text) { return true }
        guard next.text.first?.isLowercase == true, let tag = partOfSpeech(next) else { return false }
        return tag != "noun" && tag != "adjective"
    }

    /// "Reading University", "Reading station is closed", "at Reading station"; not "Reading university textbooks can be
    /// hard", which opens with the everyday word, or a title in capitals.
    private static func isInstitution(_ next: SentenceRun, _ words: Surroundings) -> Bool {
        if next.text.first?.isUppercase == true {
            // "Reading Station Eleven was fun" is about a book.
            let namesMore = words.afterNext?.first?.isUppercase == true
            return !(next.text == "Station" && namesMore)
                && words.others.contains { $0.first?.isLowercase == true && !titleLowercase.contains($0) }
        }
        if let previous = words.before.first?.lowercased() { return placePrepositions.contains(previous) || previous == "the" }
        return words.afterNext.map { ["is", "was", "has", "will"].contains($0) } ?? false
    }

    /// In lower case before "Reading": "In Reading, we ask …" may be about the subject.
    private static let placePrepositions: Set<String> = [
        "to", "in", "from", "near", "at", "via", "into", "towards", "outside", "around", "between",
    ]
    private static let readingInstitutions: Set<String> = ["station", "university", "fc", "festival", "borough", "gaol"]
    /// The school subject, not the town: "good marks in Reading, Writing and Maths".
    private static let schoolWords: Set<String> = [
        "writing", "maths", "math", "mathematics", "arithmetic", "numeracy", "literacy", "spelling", "grammar",
        "comprehension", "vocabulary", "phonics", "listening", "speaking", "poetry", "novels", "books", "scores", "grade",
        "grades", "marks", "skills", "sats", "ielts", "toefl", "attainment", "proficiency",
    ]
    /// "better at Reading", "an introduction to Reading".
    private static let learningHeads: Set<String> = [
        "good", "better", "best", "bad", "poor", "weak", "strong", "interest", "interested", "improve", "improved",
        "improvement", "improvements", "progress", "achievement", "level", "levels", "confidence", "difficulties",
        "introduction", "guide", "approach", "approaches", "key", "barriers",
    ]
    /// Words that titles leave in lower case.
    private static let titleLowercase: Set<String> = [
        "a", "an", "the", "and", "or", "but", "nor", "of", "to", "in", "from", "near", "at", "via", "into", "towards",
        "outside", "around", "between", "on", "by", "for", "with", "as", "than", "vs",
    ]
}
