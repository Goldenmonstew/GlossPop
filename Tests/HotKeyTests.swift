import Carbon.HIToolbox
import XCTest
@testable import GlossPop

/// Hands hotkey events to the app's own event target, so no key is pressed on this Mac. The chords are ones
/// nobody uses and are registered only while a test runs.
@MainActor
final class HotKeyTests: XCTestCase {
    private let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)

    private func press(_ id: UInt32) throws -> OSStatus {
        var event: EventRef?
        XCTAssertEqual(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event), noErr)
        let press = try XCTUnwrap(event)
        defer { ReleaseEvent(press) }
        var hotKey = EventHotKeyID(signature: OSType(0x474C5350), id: id)
        SetEventParameter(press, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &hotKey)
        return SendEventToEventTarget(press, GetApplicationEventTarget())
    }

    func testEachChordRunsItsOwnActionUntilReleased() throws {
        var fired: [HotKeyAction] = []
        let keys: [HotKeyAction: Int] = [.translateSelection: kVK_F17, .lookUp: kVK_F18, .readScreen: kVK_F19]
        var registered = try HotKeyAction.allCases.map { action in
            try XCTUnwrap(HotKey(action: action, keyCode: UInt32(keys[action]!), modifiers: modifiers) { fired.append(action) })
        }
        for action in [HotKeyAction.readScreen, .translateSelection, .lookUp] {
            XCTAssertEqual(try press(action.rawValue), noErr)
        }
        XCTAssertEqual(fired, [.readScreen, .translateSelection, .lookUp])

        registered.removeAll()
        XCTAssertNotEqual(try press(HotKeyAction.lookUp.rawValue), noErr)
        XCTAssertEqual(fired.count, 3)
    }

    /// The real key, held for an instant.
    func testEscIsHeldOnlyWhileThereIsSomethingToClose() throws {
        var closed = 0
        var escape: HotKey?
        escape = HotKey(escape: {
            closed += 1
            escape = nil   // closing the card releases the key that closed it
        })
        XCTAssertNotNil(escape)
        XCTAssertEqual(try press(HotKey.escapeID), noErr)
        XCTAssertNotEqual(try press(HotKey.escapeID), noErr)
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(HotKeyAction.allCases.map(\.rawValue).contains(HotKey.escapeID))
    }
}
