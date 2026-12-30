import XCTest
@testable import GlossPop

@MainActor
final class AccessibilityPermissionTests: XCTestCase {
    private func card(_ major: Int, _ minor: Int, app: String? = "Pages") -> TranslationFlowPolicy.MessageCard {
        AccessibilityPermission.card(
            appName: app, hotKey: "⌥X", on: .init(majorVersion: major, minorVersion: minor, patchVersion: 0)
        )
    }

    func testTheCardNamesThePageOfEachMacOS() {
        let accessibility = String(localized: "System Settings ▸ Privacy & Security ▸ Accessibility")
        let deviceControl = String(localized: "System Settings ▸ Privacy & Security ▸ Device Control and Data Access")
        for (major, minor) in [(15, 0), (15, 7), (26, 0), (26, 4)] { XCTAssertEqual(card(major, minor).detail, accessibility) }
        for minor in 0...2 { XCTAssertEqual(card(27, minor).detail, deviceControl) }
        for (major, minor) in [(27, 3), (27, 4), (28, 0)] {
            XCTAssertFalse([accessibility, deviceControl].contains(card(major, minor).detail))
            XCTAssertEqual(card(major, minor), card(27, 3))
        }
    }

    func testTheCardNamesTheAppWhereAccessIsGivenAppByApp() {
        XCTAssertFalse(card(26, 4).title.contains("Pages"))
        XCTAssertFalse(card(27, 2).title.contains("Pages"))
        XCTAssertTrue(card(27, 3).title.contains("Pages"))
        XCTAssertEqual(card(27, 3, app: nil).title, card(26, 4).title)
    }

    func testTheCardAlwaysOffersTheWayWithoutPermission() {
        for (major, minor) in [(15, 0), (27, 0), (27, 3)] { XCTAssertTrue(card(major, minor).title.contains("⌥X")) }
    }
}
