import ApplicationServices

/// The Copy command in another app's menus: the item with ⌘C, whatever the language. Choosing it takes access to that
/// app and nothing more, whereas a simulated ⌘C would need access to all of them.
@MainActor
enum CopyMenuItem {
    /// Does nothing when the app has no such item or takes longer than a second to list its menus.
    static func choose(in pid: pid_t) {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        guard let bar = AXUIElementCreateApplication(pid).attribute(kAXMenuBarAttribute).value,
              CFGetTypeID(bar) == AXUIElementGetTypeID() else { return }
        for title in children(of: bar as! AXUIElement) {
            for item in children(of: title).flatMap(children) {
                guard clock.now < deadline else { return }
                guard isCopy(item) else { continue }
                AXUIElementPerformAction(item, kAXPressAction as CFString)
                return
            }
        }
    }

    private static func isCopy(_ item: AXUIElement) -> Bool {
        let names = [kAXMenuItemCmdCharAttribute, kAXMenuItemCmdModifiersAttribute] as CFArray
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(item, names, [], &values) == .success,
              let shortcut = values as? [Any], shortcut.count == 2 else { return false }
        // Modifiers count from ⌘ alone, so ⌥⌘C ("Copy Style") is not 0.
        return (shortcut[0] as? String)?.uppercased() == "C" && (shortcut[1] as? Int) == 0
    }

    private static func children(of element: AXUIElement) -> [AXUIElement] {
        element.attribute(kAXChildrenAttribute).value as? [AXUIElement] ?? []
    }
}
