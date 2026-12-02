import Foundation
import Observation

// App-wide observable state exposing the version string shown in the menu.
@MainActor
@Observable
final class AppState {
    var versionString: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        return "v\(v)"
    }
}
