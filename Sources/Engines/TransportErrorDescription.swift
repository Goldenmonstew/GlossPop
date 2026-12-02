import Foundation

/// User-facing text for request errors. The system's description of an App Transport Security refusal
/// does not tell the user what to change, so that case gets an actionable sentence.
enum TransportErrorDescription {
    static func message(for error: Error) -> String {
        if isAppTransportSecurityRefusal(error) {
            return String(localized: "macOS blocked the unencrypted http:// connection — use https:// instead.")
        }
        return error.localizedDescription
    }

    static func isAppTransportSecurityRefusal(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return urlError.code == .appTransportSecurityRequiresSecureConnection
        }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
            && nsError.code == NSURLErrorAppTransportSecurityRequiresSecureConnection
    }
}
