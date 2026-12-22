import AppKit
import XCTest
@testable import GlossPop

/// Drives the real field editor with events handed to the window directly, so nothing is typed on this Mac
/// and the window never takes the keyboard.
@MainActor
final class LookUpPanelTests: XCTestCase {
    private var controller: LookUpPanelController!
    private var lookedUp: [String] = []
    private var closed = 0
    private var edits = 0

    private final class NoSuggestions: LookUpSuggestionSource {
        func completions(of prefix: String, language: String) -> [String] { ["\(prefix)ward", "\(prefix)wardly"] }
        func corrections(of word: String, language: String) -> [String]? { nil }
        func headwords(startingWith prefix: String) -> [String] { [] }
    }

    override func setUp() async throws {
        lookedUp = []; closed = 0; edits = 0
        controller = LookUpPanelController()
        controller.input.suggestionSource = NoSuggestions()
        controller.input.languages = { ["en"] }
        controller.input.recents = { [LookUpSuggestion(text: "尴尬", kind: .recent)] }
        controller.input.onSubmit = { [unowned self] in lookedUp.append($0) }
        controller.onClose = { [unowned self] in closed += 1 }
        controller.input.onEdit = { [unowned self] in edits += 1 }
        controller.show(takesKeyboard: false)
        try await settle()
    }

    override func tearDown() async throws {
        controller.close()
        controller = nil
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }

    private func editor() throws -> NSTextView {
        try XCTUnwrap(controller.window?.firstResponder as? NSTextView, "the field should have the insertion point")
    }

    private func press(_ code: UInt16, _ characters: String) throws {
        let window = try XCTUnwrap(controller.window)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
        ))
        if !controller.handlesKey(event) { window.sendEvent(event) }
    }
    private func pressReturn() throws { try press(36, "\r") }
    private func pressDown() throws { try press(125, "\u{F701}") }
    private func pressEscape() throws { try press(53, "\u{1B}") }

    private func type(_ text: String) async throws {
        try editor().insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
    }

    func testReturnLooksUpTheTypedText() async throws {
        try await type("awk")
        XCTAssertEqual(controller.input.model.suggestions.map(\.text), ["awkward", "awkwardly"])
        try pressReturn()
        try await settle()
        XCTAssertEqual(lookedUp, ["awk"])
        XCTAssertEqual(controller.input.model.text, "awk", "Return must not add a line break")
        XCTAssertTrue(controller.input.model.suggestions.isEmpty)
    }

    func testArrowThenReturnLooksUpTheSuggestion() async throws {
        try await type("awk")
        try pressDown()
        try pressDown()
        try pressReturn()
        try await settle()
        XCTAssertEqual(lookedUp, ["awkwardly"])
        XCTAssertEqual(try editor().string, "awkwardly")
        XCTAssertTrue(controller.input.model.suggestions.isEmpty, "filling the field in is not typing")
        let editsBefore = edits
        try await type("s")
        XCTAssertEqual(edits, editsBefore + 1, "typing on removes the old card")
    }

    func testDownInAnEmptyFieldChoosesARecentLookUp() async throws {
        try pressDown()
        XCTAssertEqual(controller.input.model.suggestions.map(\.kind), [.recent])
        try pressDown()
        try pressReturn()
        try await settle()
        XCTAssertEqual(lookedUp, ["尴尬"])
    }

    func testKeysBelongToTheInputMethodWhileItComposes() async throws {
        try editor().setMarkedText("gan ga", selectedRange: NSRange(location: 6, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
        XCTAssertTrue(try editor().hasMarkedText())
        XCTAssertTrue(controller.input.model.suggestions.isEmpty, "pinyin letters get no suggestions")
        try pressDown()
        XCTAssertTrue(controller.input.model.suggestions.isEmpty)
        controller.input.submit()
        try pressEscape()
        XCTAssertEqual(lookedUp, [])
        XCTAssertEqual(closed, 0, "Esc cancels the composition, not the window")

        try await type("尴尬")   // the chosen candidate replaces the marked text
        XCTAssertFalse(try editor().hasMarkedText())
        try pressReturn()
        try await settle()
        XCTAssertEqual(lookedUp.last?.hasSuffix("尴尬"), true)
    }

    func testEscapeClosesTheWindow() async throws {
        try await type("awk")
        try pressEscape()
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(controller.isVisible)
        XCTAssertEqual(controller.input.model.text, "awk", "the text is kept for the next time")
    }

    /// Letter by letter, the list follows the text and nothing is looked up.
    func testTypingUpdatesTheSuggestionsWithoutLookingAnythingUp() async throws {
        for (letters, first) in [("he", "heward"), ("l", "helward"), ("d", "heldward")] {
            try await type(letters)
            XCTAssertEqual(controller.input.model.suggestions.first?.text, first)
        }
        XCTAssertEqual(lookedUp, [])
    }

    func testFastTypingAsksForSuggestionsOnce() async throws {
        let counting = CountingSuggestions()
        controller.input.suggestionSource = counting
        for letter in ["h", "e", "l", "d"] {
            try editor().insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        try await settle()
        XCTAssertEqual(counting.asked, ["held"])
    }

    private final class CountingSuggestions: LookUpSuggestionSource {
        private(set) var asked: [String] = []
        func completions(of prefix: String, language: String) -> [String] { asked.append(prefix); return ["\(prefix)ward"] }
        func corrections(of word: String, language: String) -> [String]? { nil }
        func headwords(startingWith prefix: String) -> [String] { [] }
    }
}
