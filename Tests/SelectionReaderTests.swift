import XCTest
@testable import GlossPop

@MainActor
final class SelectionReaderTests: XCTestCase {
    private func separated(_ whole: String, after lead: Int = 0, _ paragraphs: [String]) -> String {
        var remaining = paragraphs[...]
        return SelectionReader.separatingParagraphs(of: whole, after: lead) { remaining.popFirst() }
    }

    func testParagraphsRunTogetherGetLinesOfTheirOwn() {
        XCTAssertEqual(
            separated("It ends here.The next starts.And a third.", ["It ends here.", "The next starts.", "And a third."]),
            "It ends here.\nThe next starts.\nAnd a third."
        )
        XCTAssertEqual(separated("段落一。段落二。", ["段落一。", "段落二。"]), "段落一。\n段落二。")
    }

    func testTheLastParagraphMayGoOnBeyondTheSelection() {
        XCTAssertEqual(separated("ends here.The next", ["ends here.", "The next starts."]), "ends here.\nThe next")
        XCTAssertEqual(separated("one word", ["one word of a long paragraph."]), "one word")
    }

    func testTextBeforeTheSelectionIsPassedOver() {
        let paragraphs = ["It ends here.", "The next starts.", "And a third."]
        XCTAssertEqual(separated("The next starts.And a third.", after: 13, paragraphs), "The next starts.\nAnd a third.")
        XCTAssertEqual(separated("next starts.And", after: 17, paragraphs), "next starts.\nAnd")
        XCTAssertEqual(separated("Elsewhere.", after: 13, paragraphs), "Elsewhere.")
        XCTAssertEqual(separated("And a third.", after: 500, paragraphs), "And a third.")
    }

    func testParagraphsThatAreSeparateAlreadyStayAsTheyAre() {
        XCTAssertEqual(separated("One.\n\nTwo.", ["One.", "\n\nTwo."]), "One.\n\nTwo.")
        XCTAssertEqual(separated("One.\nTwo.", ["One.\n", "Two."]), "One.\nTwo.")
        XCTAssertEqual(separated("a cell\tthe next", ["a cell", "\tthe next"]), "a cell\tthe next")
    }

    func testAnImageInASentenceDoesNotBreakIt() {
        XCTAssertEqual(separated("see \u{FFFC} here", ["see ", "\u{FFFC}", " here"]), "see \u{FFFC} here")
        XCTAssertEqual(separated("One.\u{FFFC}Two.", ["One.", "\u{FFFC}", "Two."]), "One.\n\u{FFFC}\nTwo.")
    }

    func testTheTextIsLeftAloneWhenTheParagraphsDoNotFitIt() {
        XCTAssertEqual(separated("One.Two.", ["One.", "Something else"]), "One.Two.")
        XCTAssertEqual(separated("One.Two.", []), "One.Two.")
        XCTAssertEqual(separated("One.Two.", ["One.", ""]), "One.Two.")
        XCTAssertEqual(separated("", ["One."]), "")
    }

    func testALongSelectionIsNotAskedForToTheEnd() {
        let line = String(repeating: "a", count: 100) + ".", whole = String(repeating: line, count: 200)
        var asked = 0
        let text = SelectionReader.separatingParagraphs(of: whole) { asked += 1; return line }
        XCTAssertLessThan(asked, 50)
        XCTAssertEqual(text.replacingOccurrences(of: "\n", with: ""), whole)
    }
}
