import AppKit
import SwiftUI
import XCTest
@testable import GlossPop

@MainActor
final class WordCardViewportTests: XCTestCase {
    func testExpectedBehaviourKeepsHeadwordPinnedWhenThereIsEnoughRoom() {
        let cases: [(target: CGFloat, ideal: CGFloat, headword: CGFloat, content: CGFloat, pinned: Bool)] = [
            (496, 496, 30, 600, true),
            (500, 496, 30, 600, true),
            (170, 496, 30, 600, true),
            (152, 496, 30, 600, true),
            (170, 496, 102, 600, false),
            (132, 132, 30, 40, true),
            (122, 132, 30, 40, false),
            (496, 496, 390, 600, true),
        ]

        for (target, ideal, headword, content, pinned) in cases {
            XCTAssertEqual(
                ResultCardHeight.keepsHeadwordPinned(
                    targetPanelHeight: target, idealPanelHeight: ideal,
                    headwordHeight: headword, scrollContentHeight: content
                ),
                pinned,
                "Panel \(target)/\(ideal) pt, headword \(headword) pt, content \(content) pt"
            )
        }
    }

    func testExpectedBehaviourKeepsTheFooterInsideAShortPanel() throws {
        let panelHeights: [CGFloat] = [88, 130, 170, 250]
        let headwordHeights: [CGFloat] = [30, 102]
        for panelHeight in panelHeights {
            for headwordHeight in headwordHeights {
                try checkLayout(panelHeight: panelHeight, headwordHeight: headwordHeight)
            }
        }
    }

    private func checkLayout(panelHeight: CGFloat, headwordHeight: CGFloat) throws {
        var frames: [CardPart: CGRect] = [:]
        let host = NSHostingView(rootView: ViewportFixture(headwordHeight: headwordHeight)
            .onPreferenceChange(CardFrames.self) { frames = $0 })
        host.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: panelHeight),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        host.layoutSubtreeIfNeeded()
        while clock.now < deadline {
            let previousFrames = frames
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            host.layoutSubtreeIfNeeded()
            if frames.count == 4, frames == previousFrames {
                break
            }
        }

        let context = "Panel \(panelHeight) pt, headword \(headwordHeight) pt"
        let viewport = try XCTUnwrap(frames[.viewport], context)
        let headword = try XCTUnwrap(frames[.headword], context)
        let scroll = try XCTUnwrap(frames[.scroll], context)
        let footer = try XCTUnwrap(frames[.footer], context)

        XCTAssertFalse(window.isVisible, context)
        XCTAssertEqual(host.bounds.height, panelHeight, accuracy: 0.5, context)
        XCTAssertTrue(host.bounds.contains(footer), context)
        XCTAssertGreaterThanOrEqual(headword.minY, host.bounds.minY, context)
        XCTAssertEqual(headword.height, headwordHeight, accuracy: 0.5, context)
        XCTAssertEqual(viewport.height, panelHeight - 2 * 14 - 8 - 20, accuracy: 0.5, context)
        XCTAssertEqual(scroll.height, max(0, viewport.height - headwordHeight - 6), accuracy: 0.5, context)
    }
}

private enum CardPart {
    case viewport, headword, scroll, footer
}

private struct CardFrames: PreferenceKey {
    static let defaultValue: [CardPart: CGRect] = [:]

    static func reduce(value: inout [CardPart: CGRect], nextValue: () -> [CardPart: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

private struct ViewportFixture: View {
    let headwordHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WordCardViewport() {
                Color.clear.frame(width: 332, height: headwordHeight)
                    .background(frameReader(.headword))
                ScrollView {
                    Color.clear.frame(height: 600)
                }
                .scrollIndicators(.never)
                .frame(width: 332)
                .frame(maxHeight: ResultCardHeight.maximumScrollViewport)
                .background(frameReader(.scroll))
            }
            .clipped()
            .background(frameReader(.viewport))

            Color.clear.frame(height: 20)
                .background(frameReader(.footer))
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
    }

    private func frameReader(_ part: CardPart) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: CardFrames.self, value: [part: proxy.frame(in: .global)])
        }
    }
}
