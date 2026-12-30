import Foundation

// Input-aware output DTOs (PLAN §2.5). Plain Sendable structs (always compile on macOS 15); built
// tolerantly from BYOK JSON or from Foundation Models @Generable mirrors (macOS 26). Defaults make
// partial data safe to render.
enum InputKind: String, Sendable {
    case word, phrase, sentence
    /// A structured request only, never a card's kind: ways to say a sentence of the reader's own language
    /// in the language they are writing. The result is a `SentenceAnalysis` with `alternatives`.
    case expression
    /// Likewise: the words of the other language that a word of the reader's own can mean, compared.
    case comparison
}

struct DictionaryEntry: Sendable {
    var headword: String = ""
    var pronunciation: String = ""      // best-effort; may be empty (no clean Apple phonetic API)
    var senses: [Sense] = []
    var idioms: [Idiom] = []
    var isEmpty: Bool { senses.isEmpty && idioms.isEmpty }
}
struct Sense: Sendable {
    var partOfSpeech: String = ""
    var definition: String = ""
    var translation: String = ""
    var examples: [Example] = []
    var synonyms: [String] = []
    var register: String = ""
}
struct Example: Sendable {
    var source: String
    var target: String

    /// A sentence given back as its own translation is shown once.
    init(source: String = "", target: String = "") {
        let isSameSentence = target.trimmingCharacters(in: .whitespacesAndNewlines)
            == source.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source
        self.target = isSameSentence ? "" : target
    }
}
struct Idiom: Sendable { var phrase: String = ""; var meaning: String = "" }

struct SentenceAnalysis: Sendable {
    var refinedTranslation: String = ""
    var literalTranslation: String = ""
    var syntax: SyntaxBreakdown = .init()
    var notes: [String] = []
    var alternatives: [Wording] = []
    var isEmpty: Bool { refinedTranslation.isEmpty && syntax.isEmpty && alternatives.isEmpty }
}
/// One way to say the source in the target language, or one word for it.
struct Wording: Equatable, Sendable {
    var text: String = ""
    var register: String = ""      // e.g. "casual", in the reader's language
    var usage: String = ""         // when it fits and how it differs, in the reader's language
    var example: String = ""       // a sentence using it, in the target language; comparisons only
}
struct SyntaxBreakdown: Sendable {
    var clauses: [Clause] = []
    var subject: String = ""
    var predicate: String = ""
    var objects: [String] = []
    var grammarPoints: [GrammarPoint] = []
    var tokenGloss: [Token] = []
    var isEmpty: Bool {
        clauses.isEmpty && subject.isEmpty && predicate.isEmpty && grammarPoints.isEmpty && tokenGloss.isEmpty
    }
}
struct Clause: Sendable { var text: String = ""; var role: String = "" }
struct GrammarPoint: Sendable { var point: String = ""; var explanation: String = "" }
struct Token: Sendable { var surface: String = ""; var lemma: String = ""; var pos: String = ""; var gloss: String = "" }
