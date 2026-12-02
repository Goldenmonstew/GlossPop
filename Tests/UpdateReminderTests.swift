import AppKit
import XCTest
@testable import GlossPop

final class UpdateReminderTests: XCTestCase {
    private func scheduledUpdateDeferredToApp(_ version: String = "1.3.0") -> UpdateReminderState.Event {
        .willShowUpdate(handledByStandardDriver: false, userInitiated: false, displayVersion: version)
    }

    func testExpectedBehaviourSparkleShowsScheduledUpdateOnlyInImmediateFocus() {
        XCTAssertTrue(UpdateReminderState.standardDriverShouldShowScheduledUpdate(inImmediateFocus: true))
        XCTAssertFalse(UpdateReminderState.standardDriverShouldShowScheduledUpdate(inImmediateFocus: false))
    }

    func testExpectedBehaviourNoReminderBeforeAnyUpdateIsFound() {
        let state = UpdateReminderState()
        XCTAssertFalse(state.isBadged)
        XCTAssertNil(state.pendingVersion)
        XCTAssertNil(state.menuTitle)
    }

    func testExpectedBehaviourDeferredScheduledUpdateShowsBadgeAndMenuItemWithVersion() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp("1.3.0"))
        XCTAssertTrue(state.isBadged)
        XCTAssertEqual(state.pendingVersion, "1.3.0")
        XCTAssertEqual(state.menuTitle, String(localized: "Update Available: \("1.3.0")…"))
        XCTAssertTrue(state.menuTitle?.contains("1.3.0") ?? false)
    }

    func testExpectedBehaviourUpdateShownByStandardDriverInFocusAddsNoReminder() {
        var state = UpdateReminderState()
        state.handle(.willShowUpdate(handledByStandardDriver: true, userInitiated: false, displayVersion: "1.3.0"))
        XCTAssertFalse(state.isBadged)
        XCTAssertNil(state.menuTitle)
    }

    func testExpectedBehaviourUserInitiatedCheckAddsNoReminder() {
        var state = UpdateReminderState()
        state.handle(.willShowUpdate(handledByStandardDriver: true, userInitiated: true, displayVersion: "1.3.0"))
        XCTAssertFalse(state.isBadged)
    }

    func testExpectedBehaviourUserInitiatedCheckClearsAnEarlierReminder() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp())
        state.handle(.willShowUpdate(handledByStandardDriver: true, userInitiated: true, displayVersion: "1.3.0"))
        XCTAssertFalse(state.isBadged)
    }

    func testExpectedBehaviourUserAttentionClearsReminder() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp())
        state.handle(.didReceiveUserAttention)
        XCTAssertFalse(state.isBadged)
        XCTAssertNil(state.menuTitle)
    }

    func testExpectedBehaviourSessionFinishAfterSkipOrDismissClearsReminder() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp())
        state.handle(.willFinishUpdateSession)
        XCTAssertFalse(state.isBadged)
        XCTAssertNil(state.menuTitle)
    }

    func testExpectedBehaviourLaterScheduledUpdateReplacesReminderVersion() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp("1.3.0"))
        state.handle(scheduledUpdateDeferredToApp("1.4.0"))
        XCTAssertEqual(state.pendingVersion, "1.4.0")
    }

    func testExpectedBehaviourReminderVersionIsTrimmed() {
        var state = UpdateReminderState()
        state.handle(scheduledUpdateDeferredToApp(" 1.3.0\n"))
        XCTAssertEqual(state.pendingVersion, "1.3.0")
    }

    @MainActor
    func testExpectedBehaviourControllerDeclaresGentleRemindersAndNotifiesOnlyOnChange() {
        let controller = UpdateReminderController()
        XCTAssertTrue(controller.supportsGentleScheduledUpdateReminders)
        var changes = 0
        controller.onChange = { changes += 1 }

        controller.receive(.willFinishUpdateSession)   // nothing pending → no change
        XCTAssertEqual(changes, 0)
        controller.receive(scheduledUpdateDeferredToApp())
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(controller.reminder.isBadged)
        controller.receive(.didReceiveUserAttention)
        XCTAssertEqual(changes, 2)
        XCTAssertFalse(controller.reminder.isBadged)
        controller.receive(.willFinishUpdateSession)
        XCTAssertEqual(changes, 2)
    }

    @MainActor
    func testExpectedBehaviourStatusIconStaysTemplateWithAndWithoutBadge() throws {
        let plain = try XCTUnwrap(StatusBarIcon.image(badged: false))
        let badged = try XCTUnwrap(StatusBarIcon.image(badged: true))
        XCTAssertTrue(plain.isTemplate)
        XCTAssertTrue(badged.isTemplate)
        XCTAssertEqual(badged.size, plain.size)
    }

    @MainActor
    func testExpectedBehaviourBadgedStatusIconDrawsOpaqueDotInTopRightCorner() throws {
        let badged = try XCTUnwrap(StatusBarIcon.image(badged: true))
        let scale = 2
        let width = Int(badged.size.width.rounded(.up)) * scale
        let height = Int(badged.size.height.rounded(.up)) * scale
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = badged.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        badged.draw(in: NSRect(origin: .zero, size: badged.size))
        NSGraphicsContext.restoreGraphicsState()

        let dot = StatusBarIcon.badgeRect(in: NSRect(origin: .zero, size: badged.size))
        // Bitmap rows run top-down; image coordinates run bottom-up.
        let x = Int(dot.midX * CGFloat(scale))
        let y = height - 1 - Int(dot.midY * CGFloat(scale))
        let alpha = try XCTUnwrap(rep.colorAt(x: x, y: y)).alphaComponent
        XCTAssertGreaterThan(alpha, 0.9)
    }
}
