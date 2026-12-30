import AppKit
import Carbon.HIToolbox

// Global hotkeys via Carbon RegisterEventHotKey (PLAN §5.1) — NO CGEventTap, NO global keyboard monitor.
// Verified permission-free in m0-spike. Fires on the main run loop.
@MainActor
final class HotKey {
    private struct WeakReference { weak var hotKey: HotKey? }

    // nonisolated(unsafe): touched from the (nonisolated) deinit; only ever mutated on the main actor.
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private let onKeyDown: () -> Void

    private static let signature = OSType(0x474C5350) // 'GLSP'
    static let escapeID: UInt32 = 100   // clear of HotKeyAction's
    // Carbon's C callback can capture no context, so one app-level handler finds the instance by its
    // number. Weak, so each instance's lifetime is governed by its owner and deinit can run.
    private static var registered: [UInt32: WeakReference] = [:]
    private static var handlerInstalled = false

    /// Returns nil if the OS rejected the registration (e.g. chord already taken). Release the previous
    /// hotkey of the same action first.
    convenience init?(action: HotKeyAction, keyCode: UInt32, modifiers: UInt32, onKeyDown: @escaping () -> Void) {
        self.init(id: action.rawValue, keyCode: keyCode, modifiers: modifiers, onKeyDown: onKeyDown)
    }

    /// Esc on its own, in any app. That app does not get it, so hold this only while there is something to close.
    convenience init?(escape onKeyDown: @escaping () -> Void) {
        self.init(id: Self.escapeID, keyCode: UInt32(kVK_Escape), modifiers: 0, onKeyDown: onKeyDown)
    }

    private init?(id: UInt32, keyCode: UInt32, modifiers: UInt32, onKeyDown: @escaping () -> Void) {
        self.onKeyDown = onKeyDown
        guard Self.installHandler() else { return nil }
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: id)
        guard RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr else {
            return nil
        }
        Self.registered[id] = WeakReference(hotKey: self)
    }

    /// The handler stays installed for the life of the app; it does nothing while no hotkey is registered.
    private static func installHandler() -> Bool {
        if handlerInstalled { return true }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: OSType(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == OSType(0x474C5350) else { return OSStatus(eventNotHandledErr) }
            let number = id.id
            // Carbon hot-key events are delivered on the main run loop.
            return MainActor.assumeIsolated {
                guard let hotKey = HotKey.registered[number]?.hotKey else { return OSStatus(eventNotHandledErr) }
                hotKey.onKeyDown()
                return noErr
            }
        }, 1, &spec, nil, nil)
        handlerInstalled = status == noErr
        return handlerInstalled
    }

    deinit {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
    }
}
