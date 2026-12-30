import AppKit
import XCTest
@testable import GlossPop

/// The rendering aid draws every fixture offscreen. Set `GLOSSPOP_RENDER_DIR` (passed to the test host
/// as `TEST_RUNNER_GLOSSPOP_RENDER_DIR`) to keep the PNG files for inspection.
@MainActor
final class CardRenderAidTests: XCTestCase {
    func testExpectedBehaviourEveryFixtureRendersToAPNG() async throws {
        let kept = ProcessInfo.processInfo.environment["GLOSSPOP_RENDER_DIR"]
        let directory = kept ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("glosspop-render-\(UUID().uuidString)").path
        defer {
            if kept == nil { try? FileManager.default.removeItem(atPath: directory) }
        }
        let files = await CardRenderAid.renderAll(into: directory)
        // In light and dark: 22 word fixtures, 10 sentence fixtures and 2 footers; the four word fixtures
        // without a system entry, two sentence fixtures and the footers also at the compact setting. And the
        // permission card.
        let words = 18 * 2 + 4 * 2 * 2
        let sentences = 8 * 2 + 2 * 2 * 2
        let footers = 2 * 2 * 2
        let systemTranslation = ["sentence-system-translation-light.png", "sentence-system-translation-dark.png"]
        let localTranslation = ["sentence-local-translation-light.png", "sentence-local-translation-dark.png"]
        let permission = ["permission-light.png", "permission-dark.png"]
        XCTAssertEqual(
            files.count,
            words + sentences + footers + permission.count + systemTranslation.count + localTranslation.count
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-system-and-ai-") },
            ["word-system-and-ai-light.png", "word-system-and-ai-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-redirect-") && !$0.hasPrefix("word-redirect-ai-") && !$0.hasPrefix("word-redirect-inflection-") },
            ["word-redirect-light.png", "word-redirect-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-redirect-ai-") },
            ["word-redirect-ai-light.png", "word-redirect-ai-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-record-american-only-") },
            ["word-record-american-only-light.png", "word-record-american-only-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-present-british-only-") },
            ["word-present-british-only-light.png", "word-present-british-only-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-offline-miss-") },
            ["word-offline-miss-light.png", "word-offline-miss-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("word-quick-loading") },
            ["word-quick-loading-light.png", "word-quick-loading-compact-light.png",
             "word-quick-loading-dark.png", "word-quick-loading-compact-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("sentence-en-source-translating-") },
            ["sentence-en-source-translating-light.png", "sentence-en-source-translating-dark.png"]
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("sentence-system-translation-") },
            systemTranslation
        )
        XCTAssertEqual(
            files.map(\.lastPathComponent).filter { $0.hasPrefix("sentence-local-translation-") },
            localTranslation
        )
        for file in files {
            let data = try Data(contentsOf: file)
            let image = try XCTUnwrap(NSBitmapImageRep(data: data), file.lastPathComponent)
            // The card is drawn at its 360 pt width, at scale 2.
            XCTAssertEqual(image.pixelsWide, 720, file.lastPathComponent)
        }
        func height(_ name: String) throws -> Int {
            let file = try XCTUnwrap(files.first { $0.lastPathComponent == name }, name)
            return try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: file))).pixelsHigh
        }
        // The long source shows its first lines until expanded.
        XCTAssertLessThan(try height("sentence-long-light.png"), try height("sentence-long-expanded-light.png"))
    }
}
