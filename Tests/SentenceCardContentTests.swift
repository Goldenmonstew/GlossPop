import XCTest
@testable import GlossPop

final class SentenceCardContentTests: XCTestCase {
    private func points(_ count: Int) -> [GrammarPoint] {
        (1...count).map { GrammarPoint(point: "point \($0)", explanation: "explanation \($0)") }
    }

    func testExpectedBehaviourShowsEveryGrammarPointOfADensePassage() {
        let displayed = SentenceCardContent.displayedGrammarPoints(points(9))

        XCTAssertEqual(displayed.map(\.point), (1...9).map { "point \($0)" })
    }

    func testExpectedBehaviourDropsOnlyGrammarPointsWithNeitherLabelNorExplanation() {
        let input = [
            GrammarPoint(point: "a", explanation: ""),
            GrammarPoint(point: "", explanation: ""),
            GrammarPoint(point: "", explanation: "only an explanation"),
            GrammarPoint(point: "b", explanation: "both"),
            GrammarPoint(point: "c", explanation: "third"),
            GrammarPoint(point: "d", explanation: "fourth"),
        ]

        let displayed = SentenceCardContent.displayedGrammarPoints(input)

        XCTAssertEqual(displayed.map(\.point), ["a", "", "b", "c", "d"])
        XCTAssertEqual(displayed[1].explanation, "only an explanation")
    }

    func testExpectedBehaviourBoundsPathologicalGrammarPointOutput() {
        let limit = SentenceCardContent.maxGrammarPoints
        XCTAssertGreaterThanOrEqual(limit, 20)

        XCTAssertEqual(SentenceCardContent.displayedGrammarPoints(points(limit)).count, limit)
        let displayed = SentenceCardContent.displayedGrammarPoints(points(limit + 25))
        XCTAssertEqual(displayed.count, limit)
        XCTAssertEqual(displayed.last?.point, "point \(limit)")
    }
}
