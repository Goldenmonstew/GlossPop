import AppKit
import SwiftUI
import XCTest
@testable import GlossPop

/// A long source line shows its first two lines behind a toggle; one that fits in three lines is
/// left alone.
@MainActor
final class TokenFlowCollapseTests: XCTestCase {
    private static let words = """
    When the committee finally reconvened after a long and rather contentious break the chair asked \
    everyone to set aside their disagreements at least for the afternoon and to consider the report \
    on its merits before the vote that had been delayed twice already this month
    """.split(separator: " ")

    private func text(wordCount: Int) -> String {
        (0..<wordCount).map { String(Self.words[$0 % Self.words.count]) }.joined(separator: " ")
    }

    private func height(_ text: String, collapse: TokenFlowLayout.Collapse?) throws -> CGFloat {
        let runs = try XCTUnwrap(SentenceTokens.runs(of: text, language: "en"))
        let view = TokenisedTextView(
            side: TokenisedSide(side: .source, language: "en", text: text, runs: runs),
            cardID: UUID(), style: .source, speech: nil, passageText: nil, caption: nil,
            onTap: { _ in }, collapse: collapse
        )
        .frame(width: 332)
        return NSHostingView(rootView: view).fittingSize.height
    }

    /// Plain heights of 1…n words, to find texts that fill an exact number of lines.
    private func lineCounts(upTo maxWords: Int) throws -> [(words: Int, lines: Int, height: CGFloat)] {
        let line = try height(text(wordCount: 1), collapse: nil)
        let spacing = TokenFlowLayout().lineSpacing
        return try (1...maxWords).map { count in
            let plain = try height(text(wordCount: count), collapse: nil)
            return (count, Int(((plain + spacing) / (line + spacing)).rounded()), plain)
        }
    }

    func testExpectedBehaviourSourceThatFitsInThreeLinesIsNotCollapsed() throws {
        let counts = try lineCounts(upTo: 60)
        for lines in 1...3 {
            let sample = try XCTUnwrap(counts.last { $0.lines == lines }, "no \(lines)-line sample")
            let source = text(wordCount: sample.words)
            XCTAssertEqual(try height(source, collapse: .source(isExpanded: false)), sample.height, accuracy: 0.5)
            XCTAssertEqual(try height(source, collapse: .source(isExpanded: true)), sample.height, accuracy: 0.5)
        }
    }

    func testExpectedBehaviourLongerSourceShowsTwoLinesUntilExpanded() throws {
        let counts = try lineCounts(upTo: 60)
        let twoLines = try XCTUnwrap(counts.last { $0.lines == 2 })
        for sample in [counts.first { $0.lines == 4 }, counts.last].compactMap({ $0 }) {
            XCTAssertGreaterThan(sample.lines, 3)
            let source = text(wordCount: sample.words)
            let collapsed = try height(source, collapse: .source(isExpanded: false))
            XCTAssertEqual(collapsed, twoLines.height, accuracy: 0.5, "\(sample.words) words")
            let expanded = try height(source, collapse: .source(isExpanded: true))
            XCTAssertGreaterThanOrEqual(expanded, sample.height - 0.5, "\(sample.words) words")
            XCTAssertGreaterThan(expanded, collapsed)
        }
    }
}
