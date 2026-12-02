import AppKit
import Sparkle

/// Gentle reminder state for updates found by Sparkle's scheduled checks.
///
/// GlossPop is a dockless background app: an update alert that Sparkle would not show in
/// immediate focus would open behind other windows and go unnoticed. Instead the app takes over
/// those presentations and shows a badge on the status-bar icon plus a status-menu item that
/// brings the alert to the front. This type holds only the decision logic so it can be tested
/// without a running updater.
struct UpdateReminderState: Equatable {
    enum Event: Equatable {
        /// Sparkle is about to show an update. `handledByStandardDriver` is false when the app
        /// declined to let Sparkle present a scheduled update and must remind the user itself.
        case willShowUpdate(handledByStandardDriver: Bool, userInitiated: Bool, displayVersion: String)
        /// The user brought the alert into focus, or chose to install, dismiss or skip the update.
        case didReceiveUserAttention
        /// The update session is ending (dismissed, skipped, failed or finished).
        case willFinishUpdateSession
    }

    /// Display version of the update waiting for the user's attention, if any.
    private(set) var pendingVersion: String?

    var isBadged: Bool { pendingVersion != nil }

    /// Title for the status-menu item that brings the waiting update into focus.
    var menuTitle: String? {
        pendingVersion.map { String(localized: "Update Available: \($0)…") }
    }

    /// Let Sparkle present a scheduled update only when it would do so in immediate focus;
    /// otherwise its alert would appear unattended behind other windows.
    static func standardDriverShouldShowScheduledUpdate(inImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    mutating func handle(_ event: Event) {
        switch event {
        case let .willShowUpdate(handledByStandardDriver, userInitiated, displayVersion):
            if handledByStandardDriver || userInitiated {
                // Sparkle shows this alert itself, so a reminder would be redundant.
                pendingVersion = nil
            } else {
                let trimmed = displayVersion.trimmingCharacters(in: .whitespacesAndNewlines)
                pendingVersion = trimmed.isEmpty ? displayVersion : trimmed
            }
        case .didReceiveUserAttention, .willFinishUpdateSession:
            pendingVersion = nil
        }
    }
}

/// Sparkle standard user driver delegate that implements gentle scheduled update reminders.
@MainActor
final class UpdateReminderController: NSObject {
    private(set) var reminder = UpdateReminderState()

    /// Called on the main actor whenever the reminder appears or clears.
    var onChange: (() -> Void)?

    func receive(_ event: UpdateReminderState.Event) {
        let previous = reminder
        reminder.handle(event)
        if reminder != previous { onChange?() }
    }
}

// Sparkle invokes its user driver delegate on the main thread.
extension UpdateReminderController: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        UpdateReminderState.standardDriverShouldShowScheduledUpdate(inImmediateFocus: immediateFocus)
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        receive(.willShowUpdate(
            handledByStandardDriver: handleShowingUpdate,
            userInitiated: state.userInitiated,
            displayVersion: update.displayVersionString
        ))
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        receive(.didReceiveUserAttention)
    }

    func standardUserDriverWillFinishUpdateSession() {
        receive(.willFinishUpdateSession)
    }
}

/// The status-bar icon, optionally badged to signal a waiting update.
enum StatusBarIcon {
    static func image(badged: Bool) -> NSImage? {
        guard let base = NSImage(systemSymbolName: "character.bubble", accessibilityDescription: "GlossPop")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)) else {
            return nil
        }
        guard badged else { return base }
        let size = base.size
        let badge = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            guard let context = NSGraphicsContext.current?.cgContext else { return true }
            let dot = badgeRect(in: rect)
            // Knock a ring out of the glyph so the dot stays distinct when the image is drawn as a
            // single-colour template.
            context.setBlendMode(.clear)
            context.fillEllipse(in: dot.insetBy(dx: -1.5, dy: -1.5))
            context.setBlendMode(.normal)
            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: dot)
            return true
        }
        // Template rendering keeps the icon correct on light, dark and tinted menu bars.
        badge.isTemplate = true
        badge.accessibilityDescription = base.accessibilityDescription
        return badge
    }

    /// The badge dot in the top-right corner of the icon (image coordinates, origin bottom-left).
    static func badgeRect(in bounds: NSRect) -> NSRect {
        let diameter = (min(bounds.width, bounds.height) * 0.42).rounded()
        return NSRect(x: bounds.maxX - diameter, y: bounds.maxY - diameter, width: diameter, height: diameter)
    }
}
