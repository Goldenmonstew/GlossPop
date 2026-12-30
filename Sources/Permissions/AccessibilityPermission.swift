import AppKit
import ApplicationServices

// The ONE permission GlossPop needs to read selections (TCC, no entitlement). Since macOS 27.3 the user can give it
// for chosen apps only.
@MainActor
enum AccessibilityPermission {
    enum Access: Equatable {
        case none
        /// All that GlossPop needs: it may read this app and use its menus.
        case chosenApp
        case allApps
    }

    /// What GlossPop may do in `app` now. Never prompts; the user can change it at any moment, so it is not kept.
    static func access(to app: NSRunningApplication?) -> Access {
        guard let options = perAppOptions else { return AXIsProcessTrusted() ? .allApps : .none }
        if isTrusted(for: options.allApps) { return .allApps }
        return app?.bundleIdentifier.map(isTrusted) == true ? .chosenApp : .none
    }

    /// Whether the user has chosen apps for GlossPop before, so that only the one in front is missing. macOS doesn't
    /// say, so this tries the apps that are running. Never prompts.
    static var hasChosenApps: Bool {
        NSWorkspace.shared.runningApplications.contains {
            $0.activationPolicy == .regular && $0.bundleIdentifier.map(isTrusted) == true
        }
    }

    private static func isTrusted(for target: String) -> Bool {
        guard let options = perAppOptions else { return false }
        return AXIsProcessTrustedWithOptions([options.target: target] as CFDictionary)
    }

    /// Asks for the permission. Before macOS 27.3 the system shows its dialog. Since then GlossPop asks for `app` alone,
    /// never for all of them; the system shows no dialog to an app that has no access yet and only notes the request,
    /// and once the user has chosen apps it ignores requests for any other, so the card has to lead the way.
    static func request(for app: NSRunningApplication?) {
        var options: [String: Any] = ["AXTrustedCheckOptionPrompt": true]
        if let target = perAppOptions?.target {
            guard let identifier = app?.bundleIdentifier else { return }
            options[target] = identifier
        }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// The options macOS 27.3 added, nil on older systems. Found by name, so that GlossPop still builds with the
    /// macOS 26 SDK.
    private static let perAppOptions: (target: String, allApps: String)? = {
        func constant(_ name: String) -> String? {
            let everyLibrary = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
            return dlsym(everyLibrary, name).map { $0.assumingMemoryBound(to: CFString.self).pointee as String }
        }
        guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
              let allApps = constant("kAXTrustedCheckTargetAllApplications") else { return nil }
        return (target, allApps)
    }()

    /// What the card says when GlossPop may not read the selection in `appName`. The page in System Settings was
    /// renamed in macOS 27.0, and in 27.3 it became a list that apps have to be added to, each with a list of the apps
    /// it may read.
    static func card(
        appName: String?, hasChosenApps: Bool, hotKey: String,
        on version: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion
    ) -> TranslationFlowPolicy.MessageCard {
        var title = String(localized: "GlossPop isn't allowed to read your selection yet.")
        let path: String
        switch (version.majorVersion, version.minorVersion) {
        case (..<27, _):
            path = String(localized: "System Settings ▸ Privacy & Security ▸ Accessibility")
        case (27, ..<3):
            path = String(localized: "System Settings ▸ Privacy & Security ▸ Device Control and Data Access")
        default:
            if let appName { title = String(localized: "GlossPop isn't allowed to read your selection in “\(appName)” yet.") }
            path = if hasChosenApps, let appName {
                String(localized: "System Settings ▸ Privacy & Security ▸ System & App Protection Override: click ⓘ next to GlossPop, add “\(appName)”, then set it to “Always”.")
            } else {
                String(localized: "System Settings ▸ Privacy & Security ▸ System & App Protection Override: click “+” to add GlossPop, click “Choose Apps”, then set the apps you read in to “Always”.")
            }
        }
        let withoutPermission = String(localized: "Without permission, copy the text (⌘C) and then press \(hotKey).")
        return .init(title: "\(title)\n\(withoutPermission)", detail: path)
    }

    /// Opens that page. The link still leads there on macOS 27.3.
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
