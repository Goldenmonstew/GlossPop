import AppKit
import ApplicationServices

// Result of an on-demand capture. Tier-1 is AX-first (zero clipboard); Tier-2 synthetic-copy is OPT-IN
// (off by default, PLAN §5.1) for apps that don't expose AX selected text.
enum CaptureResult: Equatable {
    case text(String, synthetic: Bool)  // synthetic=true → Tier-2 used ⌘C (clipboard restored), not zero side-effect
    case accessibilityDenied  // TCC not granted (kAXErrorAPIDisabled is authoritative)
    case empty                // a real element, but nothing selected
    case unreadable           // app exposes no AXSelectedText (Safari/Electron/secure fields)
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
        guard AXIsProcessTrusted() else { return .accessibilityDenied }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let systemWide = AXUIElementCreateSystemWide()
        _ = AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)

        var focused: CFTypeRef?
        let focusErr = AXUIElementCopyAttributeValue(
            systemWide, kAXFocusedUIElementAttribute as CFString, &focused)
        if focusErr == .apiDisabled { return .accessibilityDenied }
        guard focusErr == .success, let ref = focused,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else { return tier2Fallback() }
        let element = ref as! AXUIElement
        _ = AXUIElementSetMessagingTimeout(element, messagingTimeout)

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success else { return .unreadable }
        if pid == selfPID { return .unreadable } // our own panel/window got focus — not a real source

        var selected: CFTypeRef?
        let selErr = AXUIElementCopyAttributeValue(
            element, kAXSelectedTextAttribute as CFString, &selected)
        switch selErr {
        case .success:
            // Whitespace-only selection → treat as empty (else the card shows a blank result).
            if let string = selected as? String,
               !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .text(string, synthetic: false) }
            return .empty                      // real element, genuinely nothing selected
        case .apiDisabled:
            return .accessibilityDenied
        default:
            return tier2Fallback()             // Safari/Electron/secure: AX has no selected text → try Tier-2
        }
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

    /// Opt-in synthetic-⌘C fallback (clipboard fully restored). Default stays .unreadable (zero clipboard).
    private static func tier2Fallback() -> CaptureResult {
        guard CaptureConfig.syntheticCopyEnabled, let text = SyntheticCopyCapture.capture() else { return .unreadable }
        return .text(text, synthetic: true)
    }
}
