import AppKit
import XCTest
@testable import GlossPop

/// Reads a selection through a clipboard of its own; no key is pressed and the user's clipboard is not touched.
@MainActor
final class SyntheticCopyCaptureTests: XCTestCase {
    private var pasteboard: NSPasteboard!
    private let custom = NSPasteboard.PasteboardType("com.example.custom")

    override func setUp() async throws { pasteboard = .withUniqueName() }
    override func tearDown() async throws { pasteboard.releaseGlobally() }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func testTheSelectionIsReadAndEveryTypeOfTheClipboardComesBack() {
        let first = NSPasteboardItem(), second = NSPasteboardItem()
        first.setString("what the user copied", forType: .string)
        first.setData(Data([1, 2, 3]), forType: custom)
        first.setData(Data("{\\rtf1 x}".utf8), forType: .rtf)
        second.setString("a second item", forType: .string)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        XCTAssertEqual(SyntheticCopyCapture.capture(pasteboard: pasteboard) { copy("hedge") }, "hedge")
        let items = pasteboard.pasteboardItems ?? []
        XCTAssertEqual(items.map { $0.string(forType: .string) }, ["what the user copied", "a second item"])
        XCTAssertEqual(items.first?.data(forType: custom), Data([1, 2, 3]))
        XCTAssertEqual(items.first?.data(forType: .rtf), Data("{\\rtf1 x}".utf8))
    }

    func testTheSelectionIsReadFromAnAppThatClearsTheClipboardWellBeforeItWrites() {
        copy("what the user copied")
        let name = pasteboard.name.rawValue
        let text = SyntheticCopyCapture.capture(pasteboard: pasteboard) {
            pasteboard.clearContents()
            RunLoop.current.add(Timer(timeInterval: 0.15, repeats: false) { _ in
                NSPasteboard(name: .init(name)).setString("hedge", forType: .string)
            }, forMode: .default)
        }
        XCTAssertEqual(text, "hedge")
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied")
    }

    func testACopyWithoutTextIsNothingAndTheClipboardComesBack() {
        copy("what the user copied")
        XCTAssertNil(SyntheticCopyCapture.capture(timeout: 0.1, pasteboard: pasteboard) {
            pasteboard.clearContents()
            pasteboard.setData(Data([1, 2, 3]), forType: .png)
        })
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied")
        XCTAssertNil(pasteboard.data(forType: .png))
    }

    func testWithNothingSelectedTheOldTextIsNotLookedUpAndTheClipboardIsLeftAlone() {
        copy("copied a while ago")
        let before = pasteboard.changeCount
        XCTAssertNil(SyntheticCopyCapture.capture(timeout: 0.05, pasteboard: pasteboard) {})
        XCTAssertEqual(pasteboard.string(forType: .string), "copied a while ago")
        XCTAssertEqual(pasteboard.changeCount, before, "rewriting it would show up in clipboard managers")
    }

    func testACopyThatArrivesLateIsUndone() async throws {
        copy("what the user copied")
        XCTAssertNil(SyntheticCopyCapture.capture(timeout: 0.05, pasteboard: pasteboard) {})
        copy("hedge")   // the slow app answers now
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied")
    }

    func testPressingAgainAfterALateCopyDoesNotTakeTheOldClipboardForTheSelection() async throws {
        copy("what the user copied")
        XCTAssertNil(SyntheticCopyCapture.capture(timeout: 0.05, pasteboard: pasteboard) {})
        copy("hedge")   // the slow app answers now, and the user presses again
        XCTAssertNil(SyntheticCopyCapture.capture(timeout: 0.7, pasteboard: pasteboard) {})
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied")
        XCTAssertEqual(SyntheticCopyCapture.capture(pasteboard: pasteboard) { copy("hedge") }, "hedge")
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(pasteboard.string(forType: .string), "what the user copied")
    }

    func testAnEmptyClipboardStaysEmptyAndBlankSelectionsAreNothing() {
        pasteboard.clearContents()
        XCTAssertEqual(SyntheticCopyCapture.capture(pasteboard: pasteboard) { copy("hedge") }, "hedge")
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertNil(SyntheticCopyCapture.capture(pasteboard: pasteboard) { copy(" \n") })
    }
}
