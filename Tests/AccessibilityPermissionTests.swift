import XCTest
@testable import GlossPop

@MainActor
final class AccessibilityPermissionTests: XCTestCase {
    private func card(
        _ major: Int, _ minor: Int, app: String? = "Pages", hasChosenApps: Bool = false
    ) -> TranslationFlowPolicy.MessageCard {
        AccessibilityPermission.card(
            appName: app, hasChosenApps: hasChosenApps, hotKey: "⌥X",
            on: .init(majorVersion: major, minorVersion: minor, patchVersion: 0)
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

    func testTheCardSaysHowToAddAnAppOnceOthersAreChosen() {
        let first = card(27, 3), later = card(27, 3, hasChosenApps: true)
        XCTAssertEqual(later.title, first.title)
        XCTAssertNotEqual(later.detail, first.detail)
        XCTAssertTrue(later.detail.contains("Pages"))
        XCTAssertFalse(first.detail.contains("Pages"))
        // Without a name there is nothing to say which app to add; older systems have no such list.
        XCTAssertEqual(card(27, 3, app: nil, hasChosenApps: true), card(27, 3, app: nil))
        XCTAssertEqual(card(27, 2, hasChosenApps: true), card(27, 2))
        XCTAssertEqual(card(26, 4, hasChosenApps: true), card(26, 4))
    }

    func testTheCardAlwaysOffersTheWayWithoutPermission() {
        for (major, minor) in [(15, 0), (27, 0), (27, 3)] { XCTAssertTrue(card(major, minor).title.contains("⌥X")) }
    }
}
