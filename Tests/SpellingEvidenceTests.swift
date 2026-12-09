import XCTest
@testable import GlossPop

@MainActor
final class FakeSpellingService: SpellingService {
    enum Checker: Sendable {
        case knows(Set<String>)
        case acceptsAnything
    }

    struct Ask: Equatable, Sendable {
        let word: String
        let language: String
    }

    static let sampleCheckers: [String: Checker] = [
        "en": .knows(["zimmer", "problem", "Merriam", "Zimmer", "Problem"]),
        "en_GB": .knows(["zimmer", "Merriam", "Zimmer"]),
        "pt_PT": .knows(["pereira", "bacalhau", "de", "Merriam"]),
        "pt_BR": .knows(["pereira", "caipirinha", "pão", "de", "queijo", "Merriam"]),
        "de": .knows(["Zimmer", "Bahnhof", "kein", "Problem", "Merriam", "Zhang", "Wei"]),
        "it": .knows(["prezzo", "moretti"]),
        "es": .knows(["zapato"]),
        "ro": .acceptsAnything,
    ]

    var checkers: [String: Checker]
    var learned: Set<String>
    private(set) var asks: [Ask] = []

    init(checkers: [String: Checker] = FakeSpellingService.sampleCheckers, learned: Set<String> = []) {
        self.checkers = checkers
        self.learned = learned
    }

    var availableLanguages: [String] { checkers.keys.sorted() }

    func accepts(_ word: String, language: String) -> Bool {
        asks.append(Ask(word: word, language: language))
        if learned.contains(word) { return true }
        guard let checker = checkers[language] else { return false }
        switch checker {
        case .knows(let words): return words.contains(word)
        case .acceptsAnything: return true
        }
    }

    func hasLearned(_ word: String) -> Bool {
        learned.contains(word)
    }
}

@MainActor
final class SpellingEvidenceTests: XCTestCase {
    func testExpectedBehaviourAWorkingCheckerKnowsEveryWordInLowerCase() {
        let evidence = SpellingEvidence(service: FakeSpellingService())
        XCTAssertEqual(evidence.knowsEveryWord(of: "Pereira", in: "pt", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "caipirinha", in: "pt", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "pão de queijo", in: "pt", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Moretti", in: "it", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "pão de nata", in: "pt", nounsAsWritten: true), false)
        // Most names on the shared list are accepted only as written, so lower-case checks reject them.
        XCTAssertEqual(evidence.knowsEveryWord(of: "Merriam", in: "pt", nounsAsWritten: true), false)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Merriam", in: "en", nounsAsWritten: false), false)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Zimmer", in: "en", nounsAsWritten: false), true)
    }

    func testExpectedBehaviourGermanNounsCountAsWrittenOnlyWhenAsked() {
        let evidence = SpellingEvidence(service: FakeSpellingService())
        XCTAssertEqual(evidence.knowsEveryWord(of: "Zimmer", in: "de", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "kein Problem", in: "de", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "zimmer", in: "de", nounsAsWritten: true), false)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Zimmer", in: "de", nounsAsWritten: false), false)
    }

    func testExpectedBehaviourGermanCompoundsSplitIntoAcceptedParts() {
        let service = FakeSpellingService(checkers: [
            "de": .knows(["Gulasch", "Suppe", "Wagenstand", "Anzeiger"]),
        ])
        let evidence = SpellingEvidence(service: service)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Gulaschsuppe", in: "de", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Gulaschsuppe", in: "de", nounsAsWritten: false), false)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Wagenstandsanzeiger", in: "de", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Auchtermuchty", in: "de", nounsAsWritten: true), false)

        // A capital inside the word is not a German compound.
        let brands = SpellingEvidence(service: FakeSpellingService(checkers: ["de": .knows(["Code", "Base"])]))
        XCTAssertEqual(brands.knowsEveryWord(of: "Codebase", in: "de", nounsAsWritten: true), true)
        XCTAssertEqual(brands.knowsEveryWord(of: "CodeBase", in: "de", nounsAsWritten: true), false)
    }

    func testExpectedBehaviourAcceptsAsGivenMatchesExactSpelling() {
        let service = FakeSpellingService(checkers: [
            "de": .knows(["usw."]),
            "ro": .acceptsAnything,
        ])
        let evidence = SpellingEvidence(service: service)
        XCTAssertEqual(evidence.acceptsAsGiven("usw.", in: "de"), true)
        XCTAssertEqual(evidence.acceptsAsGiven("usw", in: "de"), false)
        XCTAssertNil(evidence.acceptsAsGiven("usw.", in: "ro"))
        XCTAssertNil(evidence.acceptsAsGiven("usw.", in: "ca"))
    }

    func testExpectedBehaviourTurkishLowerCaseUsesCheckerLocale() {
        let service = FakeSpellingService(checkers: [
            "tr": .knows(["ızgara", "iskender"]),
        ])
        let evidence = SpellingEvidence(service: service)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Izgara", in: "tr", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Iskender", in: "tr", nounsAsWritten: true), true)
        XCTAssertEqual(evidence.knowsEveryWord(of: "Birinci", in: "tr", nounsAsWritten: true), false)
    }

    func testEdgeCaseNoWorkingCheckerOrNoWordGivesNoEvidence() {
        let evidence = SpellingEvidence(service: FakeSpellingService())
        XCTAssertNil(evidence.knowsEveryWord(of: "Zizzi", in: "ro", nounsAsWritten: true))
        XCTAssertNil(evidence.knowsEveryWord(of: "paella", in: "ca", nounsAsWritten: true))
        XCTAssertNil(evidence.knowsEveryWord(of: " - ", in: "pt", nounsAsWritten: true))
    }

    func testEdgeCaseAWordTheUserTaughtTheCheckersIsNotEvidence() {
        let pereira = SpellingEvidence(service: FakeSpellingService(learned: ["Pereira"]))
        XCTAssertNil(pereira.knowsEveryWord(of: "Pereira", in: "pt", nounsAsWritten: true))
        XCTAssertEqual(pereira.knowsEveryWord(of: "Pereira zapato", in: "pt", nounsAsWritten: true), false)
        XCTAssertNil(pereira.knowsEveryWord(of: "Pereira bacalhau", in: "pt", nounsAsWritten: true))

        let merriam = SpellingEvidence(service: FakeSpellingService(learned: ["merriam"]))
        XCTAssertNil(merriam.knowsEveryWord(of: "Merriam", in: "pt", nounsAsWritten: true))
    }

    func testEdgeCaseLowerCaseCheckerMatchConfirmsAName() {
        // Known limit: a checker that accepts a name in lower case through its own compounding or suffix
        // rules reports it as known.
        let evidence = SpellingEvidence(service: FakeSpellingService(checkers: ["nl": .knows(["meera"])]))
        XCTAssertEqual(evidence.knowsEveryWord(of: "Meera", in: "nl", nounsAsWritten: true), true)
    }

    func testExpectedBehaviourControlWordsAreAskedOncePerChecker() {
        let service = FakeSpellingService()
        let evidence = SpellingEvidence(service: service)
        let control = Set(SpellingEvidence.controlWords)

        XCTAssertEqual(evidence.knowsEveryWord(of: "Pereira", in: "pt", nounsAsWritten: true), true)
        let ptControlAsks = service.asks.filter { control.contains($0.word) }.count
        XCTAssertEqual(ptControlAsks, SpellingEvidence.controlWords.count * 2)

        XCTAssertEqual(evidence.knowsEveryWord(of: "bacalhau", in: "pt", nounsAsWritten: true), true)
        XCTAssertEqual(service.asks.filter { control.contains($0.word) }.count, ptControlAsks)

        // A checker that accepts control words is cached as non-working too.
        XCTAssertNil(evidence.knowsEveryWord(of: "Zizzi", in: "ro", nounsAsWritten: true))
        let roControlAsks = service.asks.filter { $0.language == "ro" && control.contains($0.word) }.count
        XCTAssertGreaterThan(roControlAsks, 0)
        XCTAssertNil(evidence.knowsEveryWord(of: "Zizzi", in: "ro", nounsAsWritten: true))
        XCTAssertEqual(service.asks.filter { $0.language == "ro" && control.contains($0.word) }.count, roControlAsks)
    }

    func testExpectedBehaviourCheckerLanguages() {
        XCTAssertEqual(
            SpellingEvidence.checkerLanguages(for: "pt", in: ["en", "pt_BR", "pt_PT", "ptx"]),
            ["pt_BR", "pt_PT"]
        )
    }
}
