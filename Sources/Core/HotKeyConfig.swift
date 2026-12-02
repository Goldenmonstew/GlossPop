import AppKit
import Carbon.HIToolbox

// Persisted user hotkey (default ⌃⌘T). Stores Carbon keyCode + modifiers + a display key string.
enum HotKeyConfig {
    private static let kCode = "hotkey.keyCode"
    private static let kMods = "hotkey.modifiers"
    private static let kKey = "hotkey.displayKey"

    static var keyCode: UInt32 {
        get { (UserDefaults.standard.object(forKey: kCode) as? Int).map(UInt32.init) ?? UInt32(kVK_ANSI_T) }
        set { UserDefaults.standard.set(Int(newValue), forKey: kCode) }
    }
    static var modifiers: UInt32 {
        get { (UserDefaults.standard.object(forKey: kMods) as? Int).map(UInt32.init) ?? UInt32(controlKey | cmdKey) }
        set { UserDefaults.standard.set(Int(newValue), forKey: kMods) }
    }
    static var displayKey: String {
        get {
            guard let stored = UserDefaults.standard.string(forKey: kKey) else { return "T" }
            return KeyChord.displayKey(keyCode: keyCode, characters: stored)
        }
        set { UserDefaults.standard.set(newValue, forKey: kKey) }
    }
    static var displayString: String { KeyChord.symbols(carbon: modifiers) + displayKey }
}

enum KeyChord {
    struct Candidate { let keyCode: UInt32; let modifiers: UInt32; let displayKey: String }

    /// A valid global-hotkey chord from a key event, or nil. Requires Control or Option so we don't
    /// let the user capture ordinary typing / menu shortcuts (⌘C, ⇧A, ⌘Space …) as the global hotkey.
    static func candidate(from event: NSEvent) -> Candidate? {
        let carbon = carbonModifiers(event.modifierFlags)
        guard carbon & UInt32(controlKey) != 0 || carbon & UInt32(optionKey) != 0 else { return nil }
        return Candidate(keyCode: UInt32(event.keyCode), modifiers: carbon, displayKey: displayKey(for: event))
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.option)  { m |= UInt32(optionKey) }
        if flags.contains(.shift)   { m |= UInt32(shiftKey) }
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    static func symbols(carbon: UInt32) -> String {
        var s = ""
        if carbon & UInt32(controlKey) != 0 { s += "⌃" }
        if carbon & UInt32(optionKey)  != 0 { s += "⌥" }
        if carbon & UInt32(shiftKey)   != 0 { s += "⇧" }
        if carbon & UInt32(cmdKey)     != 0 { s += "⌘" }
        return s
    }

    static func displayKey(for event: NSEvent) -> String {
        displayKey(
            keyCode: UInt32(event.keyCode),
            characters: event.charactersIgnoringModifiers?.uppercased() ?? ""
        )
    }

    static func displayKey(keyCode: UInt32, characters: String) -> String {
        if let special = specialKeys[keyCode] { return special }
        guard !characters.isEmpty, !containsUnsupportedScalars(characters) else {
            return "Key\(keyCode)"
        }
        return characters
    }

    static func menuKeyEquivalent(keyCode: UInt32, displayKey: String) -> String? {
        guard specialKeys[keyCode] == nil, !unnamedSpecialKeys.contains(keyCode),
              displayKey.count == 1, let key = displayKey.first,
              !containsUnsupportedScalars(displayKey) else { return nil }

        // Include keyboard punctuation such as '=' that Unicode classifies as symbols.
        let isPrintableASCII = key.asciiValue.map { (0x21...0x7E).contains($0) } == true
        let isPunctuationOrDigit = key.unicodeScalars.count == 1
            && (key.isPunctuation || key.unicodeScalars.first?.properties.generalCategory == .decimalNumber)
        guard isPrintableASCII || key.isLetter || isPunctuationOrDigit else { return nil }
        return key.lowercased()
    }

    private static func containsUnsupportedScalars(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            scalar.properties.generalCategory == .privateUse || CharacterSet.controlCharacters.contains(scalar)
        }
    }

    private static let specialKeys: [UInt32: String] = [
        UInt32(kVK_Space): "Space", UInt32(kVK_Return): "↩", UInt32(kVK_Tab): "⇥",
        UInt32(kVK_Escape): "⎋", UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
        UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
        UInt32(kVK_Delete): "⌫", UInt32(kVK_ForwardDelete): "⌦",
        UInt32(kVK_Home): "↖", UInt32(kVK_End): "↘",
        UInt32(kVK_PageUp): "⇞", UInt32(kVK_PageDown): "⇟",
        UInt32(kVK_ANSI_KeypadEnter): "⌅", UInt32(kVK_ANSI_KeypadClear): "⌧",
        UInt32(kVK_F1): "F1", UInt32(kVK_F2): "F2", UInt32(kVK_F3): "F3", UInt32(kVK_F4): "F4",
        UInt32(kVK_F5): "F5", UInt32(kVK_F6): "F6", UInt32(kVK_F7): "F7", UInt32(kVK_F8): "F8",
        UInt32(kVK_F9): "F9", UInt32(kVK_F10): "F10", UInt32(kVK_F11): "F11", UInt32(kVK_F12): "F12",
        UInt32(kVK_F13): "F13", UInt32(kVK_F14): "F14", UInt32(kVK_F15): "F15", UInt32(kVK_F16): "F16",
        UInt32(kVK_F17): "F17", UInt32(kVK_F18): "F18", UInt32(kVK_F19): "F19", UInt32(kVK_F20): "F20",
    ]

    private static let unnamedSpecialKeys: Set<UInt32> = [
        UInt32(kVK_Help), UInt32(kVK_ContextualMenu), UInt32(kVK_CapsLock), UInt32(kVK_Function),
        UInt32(kVK_Command), UInt32(kVK_RightCommand), UInt32(kVK_Control), UInt32(kVK_RightControl),
        UInt32(kVK_Option), UInt32(kVK_RightOption), UInt32(kVK_Shift), UInt32(kVK_RightShift),
        UInt32(kVK_VolumeUp), UInt32(kVK_VolumeDown), UInt32(kVK_Mute),
        UInt32(kVK_JIS_Eisu), UInt32(kVK_JIS_Kana),
    ]
}
