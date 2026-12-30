import AppKit
import ApplicationServices

// Result of an on-demand capture. Tier-1 is AX-first (zero clipboard, SelectionReader); Tier-2 synthetic-copy is
// OPT-IN (off by default, PLAN §5.1) for apps that don't tell their selection.
enum CaptureResult: Equatable {
    case text(String, synthetic: Bool)  // synthetic=true → Tier-2 had the app copy it (clipboard restored), not zero side-effect
    case accessibilityDenied  // TCC not granted, or not for this app (kAXErrorAPIDisabled is authoritative)
    case empty                // a real element, but nothing selected
    case unreadable           // the app doesn't tell (WeChat, editors that draw their own text, password fields)
}

// AX-first selected-text capture (PLAN §5.1). Never touches the clipboard; never reads our own app.
@MainActor
enum TextCapture {
    // Bound synchronous queries on the main thread when the focused app is unresponsive.
    private static let messagingTimeout: Float = 1

    /// GlossPop's own window while the user works in it; the card and the look-up field are panels.
    static var ownWindow: NSWindow? {
        guard NSApp.isActive, let window = NSApp.keyWindow, !(window is NSPanel) else { return nil }
        return window
    }

    static func capture() -> CaptureResult {
        if let ownWindow { return selection(in: ownWindow).map { .text($0, synthetic: false) } ?? .empty }
        let front = NSWorkspace.shared.frontmostApplication
        let access = AccessibilityPermission.access(to: front)
        guard access != .none else { return .accessibilityDenied }

        let systemWide = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)   // for every element
        // Access to chosen apps covers those apps, so ask the app itself; also when the system names no element.
        let app = front.map { AXUIElementCreateApplication($0.processIdentifier) }
        var focus = access == .allApps ? systemWide.focusedElement : (.noValue, nil)
        if focus.value == nil, focus.status != .apiDisabled, let app { focus = app.focusedElement }
        if focus.status == .apiDisabled { return .accessibilityDenied }
        if let element = focus.value {
            var pid: pid_t = 0
            guard AXUIElementGetPid(element, &pid) == .success else { return .unreadable }
            // Our own panel has the keyboard, which is not a real source.
            if pid == ProcessInfo.processInfo.processIdentifier { return .unreadable }
            if let answer = SelectionReader.selection(of: element) { return answer }
        }
        if let front, let answer = SelectionReader.selectionOnRequest(in: front) { return answer }

        // Opt-in: have the app copy the selection (clipboard fully restored). Default stays .unreadable (zero clipboard).
        guard CaptureConfig.syntheticCopyEnabled, let front else { return .unreadable }
        let copied = SyntheticCopyCapture.capture { CopyMenuItem.choose(in: front.processIdentifier) }
        return copied.map { .text($0, synthetic: true) } ?? .unreadable
    }

    /// The selection in one of GlossPop's own windows, asked of the view that has it, as the Services menu
    /// does. An Accessibility request would be waiting for the thread that makes it. The text travels on a
    /// pasteboard of its own, so the clipboard is not involved.
    static func selection(in window: NSWindow) -> String? {
        let text: String?
        if let editor = window.firstResponder as? NSTextView {
            // A password field refuses to copy.
            let copy = NSMenuItem(title: "", action: #selector(NSText.copy(_:)), keyEquivalent: "")
            text = editor.validateUserInterfaceItem(copy)
                ? (editor.string as NSString).substring(with: editor.selectedRange()) : nil
        } else {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let view = window.firstResponder?.validRequestor(forSendType: .string, returnType: nil)
                as? NSServicesMenuRequestor
            text = view?.writeSelection?(to: pasteboard, types: [.string]) == true
                ? pasteboard.string(forType: .string) : nil
        }
        return text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }
}
