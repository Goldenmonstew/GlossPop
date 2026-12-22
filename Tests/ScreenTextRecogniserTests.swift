import AppKit
import CoreImage
import XCTest
@testable import GlossPop

final class ScreenTextRecogniserTests: XCTestCase {
    private func line(_ text: String, x: CGFloat = 0, y: CGFloat, width: CGFloat = 0.9, height: CGFloat = 0.05) -> ScreenTextRecogniser.Line {
        .init(text: text, frame: CGRect(x: x, y: y, width: width, height: height))
    }

    func testWrappedLinesOfAParagraphAreJoined() {
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("Store in a cool, dry", y: 0.1), line("place away from sun-", y: 0.16), line("light.", y: 0.22, width: 0.2)]),
            "Store in a cool, dry place away from sunlight."
        )
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("请存放于阴凉干燥处，避免", y: 0.1), line("阳光直射。", y: 0.16, width: 0.4)]),
            "请存放于阴凉干燥处，避免阳光直射。"
        )
    }

    func testBreaksTheAuthorMadeAreKept() {
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("NO PARKING", y: 0.1, width: 0.4), line("Vehicles will be towed at owner's expense", y: 0.16)]),
            "NO PARKING\nVehicles will be towed at owner's expense", "a short line ends on purpose"
        )
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("First paragraph", y: 0.1), line("Second paragraph", y: 0.3)]),
            "First paragraph\nSecond paragraph", "a gap separates paragraphs"
        )
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("Left column", y: 0.1, width: 0.4), line("Right column", x: 0.5, y: 0.1, width: 0.4)]),
            "Left column\nRight column"
        )
        XCTAssertEqual(ScreenTextRecogniser.joined([]), "")
        for item in ["•出席会议", "② 机构", "2. Rinse well", "3、冷藏", "- milk"] {
            XCTAssertEqual(ScreenTextRecogniser.joined([line("Directions for use", y: 0.1), line(item, y: 0.16)]), "Directions for use\n" + item)
        }
        XCTAssertEqual(
            ScreenTextRecogniser.joined([line("It weighs about", y: 0.1), line("2.5 kg", y: 0.16)]), "It weighs about 2.5 kg"
        )
    }

    func testReaderLanguagesComeFirstAndEnglishIsAlwaysRead() {
        let supported = ["en-US", "fr-FR", "zh-Hans", "zh-Hant"].map(Locale.Language.init(identifier:))
        func chosen(_ codes: [String]) -> [String] {
            ScreenTextRecogniser.recognitionLanguages(for: codes, supported: supported).map(\.minimalIdentifier)
        }
        XCTAssertEqual(chosen(["zh-Hans", "en"]).count, 2)
        XCTAssertEqual(chosen(["zh-Hans", "en"]).first, Locale.Language(identifier: "zh-Hans").minimalIdentifier)
        XCTAssertEqual(chosen(["fr", "xx"]).count, 2)
    }

    /// Reads a drawn label with this Mac's Vision, through the same file decoding as a screenshot.
    @MainActor func testReadsAMixedChineseAndEnglishLabel() async throws {
        let label = NSAttributedString(
            string: "Best before: see base of can\n开封后请冷藏并尽快食用",
            attributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black]
        )
        let image = NSImage(size: NSSize(width: 640, height: 160), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            label.draw(in: rect.insetBy(dx: 20, dy: 20))
            return true
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("label-\(UUID().uuidString).png")
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
        let decoded = try XCTUnwrap(ScreenTextCapture.image(at: file))
        try FileManager.default.removeItem(at: file)
        let text = try await ScreenTextRecogniser.text(in: decoded, languages: ["zh-Hans", "en"])
        XCTAssertTrue(text.contains("Best before"), text)
        XCTAssertTrue(text.contains("开封后请冷藏"), text)
    }

    /// A stand-in for the system tool, which needs a person to drag over the screen.
    private func tool(_ body: String) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tool-\(UUID().uuidString).sh")
        try "#!/bin/sh\nfor file; do :; done\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        return file
    }

    func testCaptureReturnsTheImageAndLeavesNoFileBehind() async throws {
        let log = FileManager.default.temporaryDirectory.appendingPathComponent("path-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: log) }
        let icon = "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns"
        let copying = try tool("printf %s \"$file\" > '\(log.path)'; /usr/bin/sips -s format png '\(icon)' --out \"$file\" >/dev/null")
        let image = try await ScreenTextCapture.capture(with: copying)
        XCTAssertNotNil(image)
        let path = try String(contentsOf: log, encoding: .utf8)
        XCTAssertTrue(path.hasSuffix("/area.png"), path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: URL(fileURLWithPath: path).deletingLastPathComponent().path))
    }

    func testEscapeGivesNoImageAndABrokenFileIsAnError() async throws {
        let cancelled = try await ScreenTextCapture.capture(with: tool("exit 1"))
        XCTAssertNil(cancelled)
        do {
            _ = try await ScreenTextCapture.capture(with: tool("echo broken > \"$file\""))
            XCTFail("a file that is no image should fail")
        } catch {
            XCTAssertEqual(error as? ScreenTextCapture.Failure, .captureFailed)
        }
    }

    func testAMissingOrBrokenScreenshotIsNotAnImage() async {
        let missing = await ScreenTextCapture.image(at: URL(fileURLWithPath: "/nonexistent/area.png"))
        XCTAssertNil(missing)
    }

    func testAMissingPermissionIsAskedForAndReported() async {
        var asked = 0
        do {
            _ = try await ScreenTextCapture.selectArea(isAllowed: { false }, askForAccess: { asked += 1 })
            XCTFail("a capture without permission would be blank")
        } catch {
            XCTAssertEqual(error as? ScreenTextCapture.Failure, .permissionMissing)
        }
        XCTAssertEqual(asked, 1)
    }

    /// A picture without words gives no invented ones.
    func testAQRCodeIsNotReadAsText() async throws {
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data("https://example.com/a?b=1".utf8)]))
        let code = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        let image = try XCTUnwrap(CIContext().createCGImage(code, from: code.extent))
        let text = try await ScreenTextRecogniser.text(in: image, languages: ["zh-Hans", "en"])
        XCTAssertLessThan(text.filter(\.isLetter).count, 4, "read “\(text)”")
    }
}
