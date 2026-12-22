import Foundation
import NaturalLanguage

/// A text of Chinese or Japanese characters and Latin words, as the stretches of either in turn. Quotations and code are
/// left out: what is only quoted does not tell the language of the text around it.
struct MixedText {
    /// What holds the text together: the words of an English sentence ("人工智能 is the future.") or the characters of a
    /// Chinese one with English in it ("make sense 是什么意思").
    enum Frame { case words, characters }
    private enum Stretch { case words([Substring]), characters(String) }

    private var stretches: [Stretch]
    private let hasSpaces: Bool
    private let endsSentence: Bool
    private let endsWithFullStop: Bool

    /// nil without such characters, without Latin letters, or with letters of a third script. Greek letters are symbols
    /// here ("σ值").
    init?(_ text: Substring) {
        guard text.contains(where: Self.isHanOrKana),
              !text.contains(where: { !Self.isHanOrKana($0) && InputClassifier.isOtherLetter($0) }),
              text.contains(where: { $0.isLetter && InputClassifier.isLatinScript(String($0)) }) else { return nil }
        let unquoted = text.replacing(/“[^”]*”|"[^"]*"|「[^」]*」|『[^』]*』|《[^》]*》|`[^`]*`/) { _ in " " }
        stretches = Self.stretches(of: unquoted[...])
        hasSpaces = text.contains(where: \.isWhitespace)
        endsSentence = text.last.map { ".!?".contains($0) } == true
        endsWithFullStop = text.last == "." && !text.hasSuffix("..")
        // Words outside are enough only as a sentence (He asked “你吃饭了吗？”), not as a label or code (title: "确定").
        if characterRuns.isEmpty, !hasEnglishClause { stretches = Self.stretches(of: text) }
    }

    var characters: String { characterRuns.joined(separator: "，") }
    var words: String { wordRuns.joined().joined(separator: " ") }

    private var characterRuns: [String] { stretches.compactMap { if case .characters(let run) = $0 { run } else { nil } } }
    private var wordRuns: [[Substring]] { stretches.compactMap { if case .words(let run) = $0 { run } else { nil } } }

    /// nil when neither does ("React 教程 for beginners").
    var frame: Frame? {
        let characterRuns = characterRuns, wordRuns = wordRuns
        guard let words = wordRuns.last else { return .characters }
        guard let characters = characterRuns.last else { return .words }
        let characterCount = characterRuns.reduce(0) { $0 + $1.count }, wordCount = wordRuns.reduce(0) { $0 + $1.count }
        let opensInCharacters = if case .characters = stretches.first { true } else { false }
        let endsInCharacters = if case .characters = stretches.last { true } else { false }
        /// "Someone wrote 祝你生日快乐 on the wall."
        let isAroundOneRun = !opensInCharacters && !endsInCharacters && characterRuns.count == 1

        let isEnglish = hasEnglishClause
        // "I love you 歌词"; "Can you explain 语法?" ends as English does.
        if endsInCharacters, !(isEnglish && endsSentence), Self.asks(characters, about: words) { return .characters }
        let isClause = Self.isClause(self.characters)
        if isEnglish || opensInAnotherLanguage || (!opensInCharacters && !isClause && opensWithANounPhrase) {
            guard isClause else { return .words }
            // Both do. Characters that go on from the words before them make those a part of their own sentence.
            let goesOn = Self.goesOn(characters)
            if opensWithASentence, !goesOn { return .words }
            if endsInCharacters, goesOn || Self.isQuestion(characters), characterCount * 2 >= wordCount { return .characters }
            if endsInCharacters && stretches.count == 2 || isAroundOneRun && wordCount * 2 >= characterCount { return .words }
            return characterCount > wordCount ? .characters : .words
        }
        // Many more words than characters are English notes with a Chinese gloss, for the recogniser to judge.
        if wordCount > max(5, characterCount * 2) { return nil }
        if isClause || opensInCharacters { return .characters }
        if isAroundOneRun, endsSentence { return .words }
        // Names have a Chinese noun behind them: "Harry Potter 电影".
        return endsInCharacters || characterCount > wordCount || !hasSpaces ? .characters : nil
    }

    private static func stretches(of text: Substring) -> [Stretch] {
        var stretches: [Stretch] = []
        var start: Substring.Index?
        func endWord(at end: Substring.Index) {
            guard let from = start else { return }
            start = nil
            let word = text[from..<end]
            // Numbers and signs belong to either language, and an address is not a word.
            guard InputClassifier.isLatinScript(String(word)),
                  !word.contains("://"), !word.contains("@"), !word.hasPrefix("www.") else { return }
            if case .words(let run) = stretches.last { stretches[stretches.count - 1] = .words(run + [word]) } else { stretches.append(.words([word])) }
        }
        for index in text.indices {
            let character = text[index]
            if isHanOrKana(character) {
                endWord(at: index)
                if case .characters(let run) = stretches.last {
                    stretches[stretches.count - 1] = .characters(run + String(character))
                } else {
                    stretches.append(.characters(String(character)))
                }
            } else if character.isWhitespace || (character.isPunctuation && !character.isASCII && character != "’") {
                endWord(at: index)
            } else if start == nil {
                start = index
            }
        }
        endWord(at: text.endIndex)
        return stretches
    }

    private static func isHanOrKana(_ character: Character) -> Bool {
        InputClassifier.isHan(character) || InputClassifier.isKana(character)
    }

    // MARK: Characters

    /// Whether the characters have words that hold a sentence together, and not only nouns ("的歌很好听", not "演唱会").
    private static func isClause(_ characters: String) -> Bool {
        let isJapanese = characters.contains(where: InputClassifier.isKana)
        return lexicalClasses(in: characters, language: isJapanese ? .japanese : .simplifiedChinese).contains { word, tag, _ in
            isJapanese ? japaneseParticles.contains(word) : grammaticalClasses.contains(tag) || clauseWords.contains(word)
        }
    }

    private static let grammaticalClasses: Set<NLTag> = [.particle, .pronoun, .conjunction, .preposition, .adverb, .determiner]
    /// Words the tagger calls verbs or nothing in particular.
    private static let clauseWords: Set<String> = [
        "是", "有", "还有", "没有", "可以", "应该", "能", "会", "要", "需要", "用", "叫", "属于", "吗", "呢", "吧",
        "里", "里面", "中", "上", "下", "前面", "后面", "几点", "现在", "一下",
    ]
    private static let personalPronouns: Set<String> = ["我", "你", "您", "他", "她", "它", "我们", "你们", "他们", "她们", "咱们", "大家", "自己"]
    private static let japaneseParticles: Set<String> = [
        "は", "が", "を", "に", "の", "で", "と", "も", "へ", "から", "まで", "って", "です", "ます", "する", "した", "ない", "か",
    ]

    /// Whether characters behind words take them up: "是什么意思", "怎么读", "和 …", "这首歌", "の歌詞". Not "你好" or "上海".
    private static func goesOn(_ run: String) -> Bool {
        if run.contains(where: InputClassifier.isKana) {
            return run.range(of: "^(?:[はがをのにでとも]|って|から|まで)", options: .regularExpression) != nil
        }
        guard let first = lexicalClasses(in: run, language: .simplifiedChinese).first else { return false }
        return (grammaticalClasses.contains(first.tag) || clauseWords.contains(first.word)) && !personalPronouns.contains(first.word)
    }

    private static func isQuestion(_ run: String) -> Bool {
        run.range(of: "什么|怎么|怎样|如何|多少|哪", options: .regularExpression) != nil
    }

    /// Whether the text ends by asking for something about the words before it: "look forward to 用法", not "What is the
    /// 意思".
    private static func asks(_ run: String, about words: [Substring]) -> Bool {
        let nouns = "用法|意思|含义|发音|读音|区别|同义词|反义词|近义词|例句|造句|语法|句型|短语|缩写|全称|拼写|歌词|意味|発音|使い方"
        guard run.range(of: "^的?(?:\(nouns))", options: .regularExpression) != nil, let last = words.last else { return false }
        return !determiners.contains(last.lowercased())
    }

    // MARK: Words

    private static let determiners: Set<String> = ["a", "an", "the", "my", "your", "his", "her", "its", "our", "their", "this", "that", "these", "those"]
    /// Words few names have in them, and every other English sentence.
    private static let sentenceWords = determiners.union([
        "i", "you", "he", "she", "it", "we", "they", "me", "him", "us", "them", "someone", "somebody", "everyone", "everybody",
        "is", "are", "am", "was", "were", "been", "has", "have", "had", "does", "did", "will", "would", "can", "could", "should",
        "must", "who", "what", "where", "when", "why", "how", "which", "let",
    ])

    /// Whether some of the words make an English sentence or phrase with the characters for its nouns.
    private var hasEnglishClause: Bool {
        stretches.indices.contains { index in
            guard case .words(let run) = stretches[index], !Self.isTitle(run),
                  run.count > 1 || run[0].contains(where: { "'’".contains($0) }) else { return false }
            let next: String? = if index + 1 < stretches.count, case .characters(let run) = stretches[index + 1] { run } else { nil }
            if let next, Self.leadsTo(next, from: run) { return true }
            // Any noun will do for the characters around the words.
            let isBehindCharacters = index > 0
            let sentence = (isBehindCharacters ? "London " : "") + run.joined(separator: " ") + (next == nil ? "" : " London")
            let tags = Self.lexicalClasses(in: sentence, language: .english)
            guard tags.contains(where: { $0.tag == .verb }) else { return false }
            if endsWithFullStop { return true }   // Chinese ends with "。"
            // "Do people still use 粮票?", not "Do Not Disturb"
            if endsSentence, index == 0, run.count > 1, ["Do", "Have", "May", "Shall"].contains(run[0]), run[1].first?.isLowercase == true { return true }
            if run.indices.contains(where: { Self.isSentenceWord(at: $0, in: run) }) { return true }
            // "Alice loves …" and "… means overdoing", not "npm install …" or "Python programming …".
            func isFinite(_ word: (word: String, tag: NLTag, lemma: String?)) -> Bool {
                word.tag == .verb && word.lemma != nil && word.lemma != word.word.lowercased() && !word.word.hasSuffix("ing")
            }
            return isBehindCharacters ? tags.dropFirst().first.map(isFinite) == true
                : run[0].first?.isUppercase == true && tags.contains(where: isFinite)
        }
    }

    /// Not "IT", "US" or "WHO", nor the letters of "Vitamin A" and "Type I".
    private static func isSentenceWord(at index: Int, in run: [Substring]) -> Bool {
        if run[index].range(of: "n['’]t$", options: .regularExpression) != nil { return true }
        let letters = run[index].drop { !$0.isLetter }.prefix(while: \.isLetter)
        guard sentenceWords.contains(letters.lowercased()) else { return false }
        if letters.count > 1 { return letters != letters.uppercased() }
        return letters == "a" || letters == "i" || letters.count < run[index].count
            || (index + 1 < run.count && run[index + 1].first?.isLowercase == true)
    }

    /// Whether the last word needs the characters after it: "Please see the 附件" and "Welcome to 北京", not "sign in 按钮".
    private static func leadsTo(_ next: String, from run: [Substring]) -> Bool {
        guard run.count > 1, !goesOn(next), let last = run.last.map(String.init) else { return false }
        return determiners.contains(last)
            || (["to", "of", "from", "with", "at", "about"].contains(last) && run[0].first?.isUppercase == true)
    }

    /// "My favourite 火锅", not "The Beatles", "A level 考试" or "my flight 晚点了", where the characters say something of it.
    private var opensWithANounPhrase: Bool {
        guard case .words(let run) = stretches.first, run.count > 1, Self.determiners.contains(run[0].lowercased()),
              run[1].first?.isLowercase == true, run[0] != "A" || run.count > 2 else { return false }
        return !Self.lexicalClasses(in: characters, language: .simplifiedChinese).contains { $0.tag == .verb }
    }

    /// Whether every word but the small ones has a capital, as in "Lord of the Rings" and "Do Not Disturb"; not "I am in London".
    private static func isTitle(_ run: [Substring]) -> Bool {
        run.count > 1 && [run[0], run[run.count - 1]].allSatisfy { $0.first?.isLowercase == false }
            && run.allSatisfy { $0.first?.isLowercase == false || smallWords.contains(String($0)) }
    }

    /// The words titles leave without a capital.
    private static let smallWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "of", "to", "in", "on", "at", "by", "for", "from", "with", "as", "vs", "de", "la", "le", "von", "van",
    ]

    private var opensWithASentence: Bool {
        guard case .words(let run) = stretches.first, run.count > 1 else { return false }
        return run.last?.last.map { ".!?".contains($0) } == true
    }

    /// "Je suis 王小明", "Ich liebe 火锅": the recogniser knows these languages from their words.
    private var opensInAnotherLanguage: Bool {
        guard case .words(let run) = stretches.first else { return false }
        // Not "L'Oréal" or "ES module"
        if run[0].range(of: "^(?:[JCLDjcld]|[Qq]u)['’]\\p{Ll}", options: .regularExpression) != nil { return true }
        return run.count > 1 && run[1].first?.isLowercase == true && run[0] != run[0].uppercased()
            && ["je", "tu", "il", "elle", "nous", "vous", "ich", "du", "er", "sie", "wir", "es", "yo"].contains(run[0].lowercased())
    }

    private static func lexicalClasses(in text: String, language: NLLanguage) -> [(word: String, tag: NLTag, lemma: String?)] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass, .lemma])
        tagger.string = text
        let range = text.startIndex..<text.endIndex
        tagger.setLanguage(language, range: range)
        var words: [(word: String, tag: NLTag, lemma: String?)] = []
        tagger.enumerateTags(in: range, unit: .word, scheme: .lexicalClass, options: [.omitWhitespace, .omitPunctuation]) { tag, range in
            let lemma = tag == .verb ? tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue : nil
            words.append((String(text[range]), tag ?? .otherWord, lemma))
            return true
        }
        return words
    }
}
