import AppKit
import SwiftUI

/// A borderless panel refuses key status by default; the search field needs it to receive typing.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The look-up window. Like the result card it never activates GlossPop: it takes the keyboard while it
/// is open and gives it back to the app underneath when it closes. Its event monitors exist only while
/// it is visible.
@MainActor
final class LookUpPanelController {
    let input = LookUpInput()
    var onClose: (() -> Void)?
    var onMove: (() -> Void)?

    private(set) var window: NSPanel?
    private var hosting: NSView?
    private var monitors: [Any] = []

    var isVisible: Bool { window?.isVisible ?? false }

    /// The shortcut opens the window, brings the keyboard back to it, or closes it when it already has it.
    func toggle() {
        if isVisible, window?.isKeyWindow == true { close() } else { show() }
    }

    /// `takesKeyboard` is false only for the demo card, which must not interrupt typing elsewhere.
    func show(takesKeyboard: Bool = true) {
        let window = panelInstance()
        if !isVisible { place(window) }
        window.orderFrontRegardless()
        guard takesKeyboard else { return }
        window.makeKey()
        if input.model.text.isEmpty { input.model.show(input.recents()) }
        installMonitors()
        input.focus(selectingText: true)
    }

    func close() {
        guard isVisible else { return }
        removeMonitors()
        input.reset()
        window?.orderOut(nil)
        onClose?()
    }

    private func panelInstance() -> NSPanel {
        if let window { return window }
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 48),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: LookUpBar(
            model: input.model,
            onSubmit: { [weak input] in input?.submit() },
            onChoose: { [weak input] in input?.lookUp($0) },
            onEdit: { [weak input] in input?.textChanged() },
            // Resizing inside the layout pass that reported the height would re-enter layout.
            onHeightChange: { [weak self] in DispatchQueue.main.async { self?.fitHeight() } }
        ))
        PanelChrome.configure(panel, hosting: host)
        panel.title = String(localized: "Look Up")   // spoken by VoiceOver; a borderless panel shows no title
        hosting = host
        window = panel
        input.window = panel
        return panel
    }

    /// Centred, a little below the top of the screen with the pointer, which leaves room for the card.
    private func place(_ window: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let height = fittingHeight
        guard let visible = screen?.visibleFrame else { return }
        let top = visible.maxY - (visible.height * 0.15).rounded()
        window.setFrame(
            NSRect(x: (visible.midX - 180).rounded(), y: top - height, width: 360, height: height), display: true
        )
    }

    private var fittingHeight: CGFloat {
        hosting?.layoutSubtreeIfNeeded()
        return max(hosting?.fittingSize.height ?? 0, 44)
    }

    /// Keeps the top edge fixed while the text wraps onto more lines.
    private func fitHeight() {
        guard let window, isVisible else { return }
        let height = fittingHeight
        guard abs(height - window.frame.height) > 0.5 else { return }
        window.setFrame(
            NSRect(x: window.frame.minX, y: window.frame.maxY - height, width: 360, height: height), display: true
        )
        onMove?()
    }

    private func installMonitors() {
        removeMonitors()
        // Global monitors see only other apps' events, so clicks in the field and the card do not close it;
        // clicks in GlossPop's own windows arrive at a local one.
        let outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            guard let self, !self.input.isComposing else { return }
            self.close()
        }
        let ownWindowClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            if let self, let window = event.window, !(window is NSPanel), !self.input.isComposing { self.close() }
            return event
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handlesKey(event) ? nil : event
        }
        monitors = [outsideClick, ownWindowClick, keys].compactMap { $0 }
    }

    /// Whether the window acts on a key press itself instead of leaving it to the text field.
    func handlesKey(_ event: NSEvent) -> Bool {
        guard !input.isComposing,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        switch event.keyCode {
        case 53:
            close()
            return true
        case 125, 126:
            return input.handlesArrow(down: event.keyCode == 125)
        default:
            return false
        }
    }

    private func removeMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }
}
