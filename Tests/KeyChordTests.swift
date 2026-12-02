import AppKit
import XCTest
import Carbon.HIToolbox
@testable import GlossPop

final class KeyChordTests: XCTestCase {
    func testCarbonModifiersMapping() {
        XCTAssertEqual(KeyChord.carbonModifiers([.control, .command]), UInt32(controlKey | cmdKey))
        XCTAssertEqual(KeyChord.carbonModifiers([.option, .shift]), UInt32(optionKey | shiftKey))
    }

    func testSymbolsOrder() {
        XCTAssertEqual(KeyChord.symbols(carbon: UInt32(controlKey | cmdKey)), "⌃⌘")
        XCTAssertEqual(KeyChord.symbols(carbon: UInt32(optionKey | shiftKey | cmdKey)), "⌥⇧⌘")
    }

    private func event(_ mods: NSEvent.ModifierFlags, _ ch: String, _ code: UInt16) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0,
                         windowNumber: 0, context: nil, characters: ch,
                         charactersIgnoringModifiers: ch, isARepeat: false, keyCode: code)!
    }

    func testCandidateRejectsBareCommandOrShift() {
        // ⌘C and ⇧A must NOT be accepted as a global hotkey (no Control/Option).
        XCTAssertNil(KeyChord.candidate(from: event([.command], "c", 8)))
        XCTAssertNil(KeyChord.candidate(from: event([.shift], "a", 0)))
        XCTAssertNil(KeyChord.candidate(from: event([.command, .shift], "s", 1)))
    }

    func testCandidateAcceptsControlOrOption() {
        let c = KeyChord.candidate(from: event([.control, .command], "t", UInt16(kVK_ANSI_T)))
        XCTAssertNotNil(c)
        XCTAssertEqual(c?.displayKey, "T")
        XCTAssertNotNil(KeyChord.candidate(from: event([.option, .command], "space", UInt16(kVK_Space))))
    }

    func testFunctionKeysUseNamesFromVirtualKeyCodes() {
        let keyCodes = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
        ]
        for (index, keyCode) in keyCodes.enumerated() {
            let keyEvent = event([.option], "\u{F704}", UInt16(keyCode))
            XCTAssertEqual(KeyChord.displayKey(for: keyEvent), "F\(index + 1)")
            XCTAssertNil(KeyChord.menuKeyEquivalent(keyCode: UInt32(keyCode), displayKey: "A"))
        }
    }

    func testSpecialKeysUseStandardLabelsAndHaveNoMenuEquivalent() {
        let keys = [
            (kVK_Space, "Space"), (kVK_Return, "↩"), (kVK_Tab, "⇥"), (kVK_Escape, "⎋"),
            (kVK_LeftArrow, "←"), (kVK_RightArrow, "→"), (kVK_UpArrow, "↑"), (kVK_DownArrow, "↓"),
            (kVK_Delete, "⌫"), (kVK_ForwardDelete, "⌦"), (kVK_Home, "↖"), (kVK_End, "↘"),
            (kVK_PageUp, "⇞"), (kVK_PageDown, "⇟"), (kVK_ANSI_KeypadEnter, "⌅"), (kVK_ANSI_KeypadClear, "⌧"),
        ]
        for (keyCode, label) in keys {
            let keyEvent = event([.option], "\u{7F}", UInt16(keyCode))
            XCTAssertEqual(KeyChord.displayKey(for: keyEvent), label)
            XCTAssertNil(KeyChord.menuKeyEquivalent(keyCode: UInt32(keyCode), displayKey: label))
            XCTAssertNil(KeyChord.menuKeyEquivalent(keyCode: UInt32(keyCode), displayKey: "A"))
        }
    }

    func testUnmappedEventsWithPrivateUseOrControlCharactersUseKeyCode() {
        let keyCode = UInt16(kVK_Help)
        for characters in ["\u{F746}", "\u{0003}"] {
            let keyEvent = event([.option], characters, keyCode)
            XCTAssertEqual(KeyChord.displayKey(for: keyEvent), "Key\(keyCode)")
        }
    }

    func testPersistedDisplayKeyWithUnsupportedScalarsIsReplacedUsingSavedKeyCode() {
        XCTAssertEqual(KeyChord.displayKey(keyCode: UInt32(kVK_F1), characters: "\u{F704}"), "F1")
        XCTAssertEqual(KeyChord.displayKey(keyCode: UInt32(kVK_Delete), characters: "\u{7F}"), "⌫")

        let keyCode = UInt32(kVK_ANSI_A)
        for stored in ["A\u{E000}", "A\u{F8FF}", "A\u{0085}"] {
            XCTAssertEqual(KeyChord.displayKey(keyCode: keyCode, characters: stored), "Key\(keyCode)")
        }
        XCTAssertEqual(KeyChord.displayKey(keyCode: keyCode, characters: "É"), "É")
    }

    func testMenuKeyEquivalentAcceptsSinglePrintableLettersDigitsAndPunctuation() {
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_A), displayKey: "A"), "a")
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_E), displayKey: "É"), "é")
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_3), displayKey: "3"), "3")
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_3), displayKey: "٣"), "٣")
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_Semicolon), displayKey: ";"), ";")
        XCTAssertEqual(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_ANSI_Equal), displayKey: "="), "=")
    }

    func testMenuKeyEquivalentRejectsInvalidDisplayValuesAndUnlabelledSpecialKeys() {
        let keyCode = UInt32(kVK_ANSI_A)
        for displayKey in ["", "AB", " ", "\t", "\u{F704}", "↩", "←", "☺", "1️⃣", "Key114"] {
            XCTAssertNil(KeyChord.menuKeyEquivalent(keyCode: keyCode, displayKey: displayKey))
        }
        XCTAssertNil(KeyChord.menuKeyEquivalent(keyCode: UInt32(kVK_Help), displayKey: "A"))
    }
}
