import AppKit

/// Text copied in other apps since the window was last in front. It is asked for only when the user comes to
/// the window, or presses the translate hotkey where GlossPop may not read the selection: nothing reads the
/// clipboard meanwhile, and the clipboard is never changed.
@MainActor
final class CopiedText {
    private let pasteboard: NSPasteboard
    /// The clipboard's change count at the last look; nil until then, so what is there at launch is new.
    private var seen: Int?
    /// The change count when the app now in front came there.
    private var countOnSwitch: Int
    private var countOnArrival: Int?
    private var observations: [NotificationObservation] = []
    private var switches: NotificationObservation?

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        countOnSwitch = pasteboard.changeCount
    }

    /// What is on the clipboard now is not to be looked up: it was copied in GlossPop, or while the window was
    /// in front.
    func markSeen() { seen = pasteboard.changeCount }

    /// Runs `work`, whose own use of the clipboard does not make old text look new.
    func ignoringChanges<Value>(of work: () -> Value) -> Value {
        let count = pasteboard.changeCount
        defer { restoredAgain(after: count) }
        return work()
    }

    /// The clipboard, whose change count was `count`, holds the same as then, but GlossPop had to restore it.
    func restoredAgain(after count: Int) {
        if seen == count { markSeen() }
        if countOnSwitch == count { countOnSwitch = pasteboard.changeCount }
    }

    /// Notes the change count, and nothing else, whenever another app comes to the front.
    func followAppSwitches(center: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        switches = NotificationObservation(
            center: center, name: NSWorkspace.didActivateApplicationNotification, queue: nil
        ) { [weak self] in
            guard let self else { return }
            countOnSwitch = pasteboard.changeCount
        }
    }

    /// Follows the keyboard through GlossPop's own windows, the card included: what is copied while one of them
    /// has it was copied in GlossPop. Delivered at once, before the next window learns that it has the keyboard.
    func followOwnWindows(center: NotificationCenter = .default) {
        observations = [
            NotificationObservation(center: center, name: NSWindow.didBecomeKeyNotification, queue: nil) { [weak self] in
                self?.countOnArrival = self?.pasteboard.changeCount
            },
            NotificationObservation(center: center, name: NSWindow.didResignKeyNotification, queue: nil) { [weak self] in
                guard let self else { return }
                if let countOnArrival, countOnArrival != pasteboard.changeCount { markSeen() }
                countOnArrival = nil
            },
        ]
    }

    /// The text to look up, once for each copy; nil when nothing was copied or it is not something to look up.
    func takeNew() -> String? {
        guard pasteboard.changeCount != seen else { return nil }
        markSeen()
        // The types can be read without the contents, so private items are never read at all.
        guard let types = pasteboard.types, CopiedTextPolicy.isReadable(types),
              let text = pasteboard.string(forType: .string) else { return nil }
        return CopiedTextPolicy.query(text)
    }

    /// The same, but only for text copied since the app in front came there: the user copied anything older for
    /// another purpose, and would take its translation for that of the selection.
    func takeCopiedInFrontApp() -> String? {
        pasteboard.changeCount == countOnSwitch ? nil : takeNew()
    }

    /// What the card says above that text.
    static func note(appName: String) -> String {
        String(localized: "Copied text · GlossPop can't read your selection in “\(appName)”")
    }
}

/// Whether the window looks up copied text by itself. Off until the user turns it on.
enum CopiedTextConfig {
    static let key = "window.looksUpCopiedText"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
    static var explanation: String {
        String(localized: "Copied text is treated like text you select: depending on your settings, it may be sent to your translation model. Private items from password managers are skipped.")
    }
}

/// What counts as copied text to look up, kept free of the clipboard so it can be tested directly. A look-up may
/// send the text to a cloud model without the user seeing it first, so whatever looks like a secret is left
/// out; pasting it into the field still works.
enum CopiedTextPolicy {
    /// Marks password managers and clipboard tools put on items that are not for other apps to pick up
    /// (nspasteboard.org).
    private static let privateTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword",
    ]
    private static let maxWordLength = 40

    static func isReadable(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        // Files copied in Finder also carry their names as text.
        types.contains(.string) && !types.contains(.fileURL)
            && !types.contains { privateTypes.contains($0.rawValue) }
    }

    /// `text` trimmed, or nil when it is nothing to look up: digits and punctuation only, a whole document,
    /// addresses and file names, a lone identifier or password, or text with a password or key in it.
    static func query(_ text: String) -> String? {
        guard let query = LookUpPolicy.query(text), query.count <= RefinePrompt.maxSourceChars,
              query.contains(where: \.isLetter), !containsSecret(query) else { return nil }
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.allSatisfy(isAddress) { return nil }
        // Chinese and Japanese sentences have no spaces, so only a lone Latin token has to be a word.
        guard tokens.count == 1, InputClassifier.isLatinScript(query) else { return query }
        return isWord(query) ? query : nil
    }

    /// A web or mail address, a path or a file name, and nothing else: a Chinese sentence with an address in it
    /// is one token too.
    private static func isAddress(_ token: String) -> Bool {
        ["/", "~/", "./", "../", "www.", "mailto:"].contains { token.hasPrefix($0) }
            || matches(token, #"^[A-Za-z][A-Za-z0-9+.-]*://"#)
            || matches(token, #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#)
            || matches(token, #"^[A-Za-z0-9._-]*[A-Za-z0-9_-]\.(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{2,5}$"#)
            || matches(token, #"(?i)^[^，。、；：！？,;:!?]{1,40}\.(?:pdf|docx?|xlsx?|pptx?|pages|numbers|key|txt|md|csv|png|jpe?g|gif|heic|zip|dmg|mp[34]|mov)$"#)
    }

    /// Letters, joined at most by hyphens, dashes, apostrophes or "&" ("well-known", "don’t", "R&D"), or an
    /// abbreviation with full stops ("e.g.", "U.S.A.", "Ph.D."), in quotation marks or with the punctuation of
    /// the sentence it came from.
    private static func isWord(_ token: String) -> Bool {
        let closing = "\"'”’»›)]},;:!?…"
        let start = token.drop { "\"'“‘’«‹([{¿¡".contains($0) }
        func dropping(_ ending: String) -> Substring {
            var rest = start
            while let last = rest.last, ending.contains(last) { rest.removeLast() }
            return rest
        }
        if matches(String(dropping(closing)), #"^(?:\p{L}{1,2}\.){2,}$"#) { return true }
        let word = dropping(closing + ".")
        guard word.count <= maxWordLength else { return false }
        let parts = word.split(omittingEmptySubsequences: false) { "-‐‑–—'’&".contains($0) }
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isLetter) }) else { return false }
        // Passwords made of letters alone: several whole words in a row ("correct-horse-battery-staple", but not
        // "state-of-the-art"), capitals scattered about (but not "JavaScript" or "McDonald’s"), no vowel.
        if parts.count >= 4, parts.allSatisfy({ $0.count >= 4 }) { return false }
        let innerCapitals = parts.reduce(0) { sum, part in
            sum + zip(part, part.dropFirst()).count { $0.isLowercase && $1.isUppercase }
        }
        if innerCapitals > (parts.count < 3 ? 1 : 0) { return false }
        return word.count < 6 || matches(String(word), #"(?i)[aeiouy]|[^\x00-\x7F]"#)
    }

    /// A private key, an access key, a setting such as "DB_HOST=…", or a password with its label.
    private static func containsSecret(_ text: String) -> Bool {
        if text.contains("-----BEGIN") || matches(text, #"(?m)^\s*(?:export\s+)?[A-Z][A-Z0-9_]{2,}=\S"#)
            || matches(text, #"(?i)\bauthorization:\s"#) || matches(text, #"://[^/\s:@]+:[^/\s@]+@"#) { return true }
        // A long run of letters and digits mixed; web addresses have those too.
        let hasKey = text.split(whereSeparator: \.isWhitespace).contains { token in
            !token.contains("://") && token.split { !$0.isASCII || !($0.isLetter || $0.isNumber || "+/=_-".contains($0)) }
                .contains { $0.count >= 24 && $0.contains(where: \.isLetter) && $0.contains(where: \.isNumber) }
        }
        if hasKey { return true }
        // "Password: hunter2" and {"password": "hunter2"}, but not "Password: at least 8 characters".
        let label = #"(?i)(?:password|passwd|passphrase|passcode|pwd|secret|token|(?:api|access)[ _-]?key|密码|密碼|口令|密钥)["']?\s*[:=：＝]\s*["']?([\x21-\x7E]+)"#
        guard let expression = try? NSRegularExpression(pattern: label) else { return false }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).contains { match in
            guard let range = Range(match.range(at: 1), in: text) else { return false }
            let value = String(text[range])
            return value.contains(where: \.isLetter) ? !isWord(value) : value.count(where: \.isNumber) >= 4
        }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}
