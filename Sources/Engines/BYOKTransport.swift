import Foundation

/// Sends every BYOK request. URLSession follows redirects on its own, and a followed redirect to another
/// origin would carry the API key header and, for 307/308, the request body (the user's selected text)
/// to a host the user never entered or confirmed. Redirects are therefore followed only within the
/// request's origin (lower-cased scheme + host + effective port, as in `BYOKConfig.endpointIdentity`).
enum BYOKTransport {
    /// The session BYOK requests use by default: the default configuration with the redirect policy as
    /// its delegate, so even a direct call that bypasses `data(for:session:)` cannot leave the origin.
    static let session: URLSession = makeSession()

    /// Builds a session with the same redirect policy; tests pass stub `protocolClasses`.
    static func makeSession(configuration: URLSessionConfiguration = .default) -> URLSession {
        URLSession(configuration: configuration, delegate: BYOKRedirectPolicy(), delegateQueue: nil)
    }

    /// The origin a redirect must keep; nil for anything that is not an http(s) URL with a host.
    /// The scheme and host are checked on the URL itself first: the endpoint normaliser prepends
    /// `https://` to strings without `://`, which would turn `mailto:user@host` into `https://host`.
    static func origin(of url: URL?) -> String? {
        guard let url,
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return nil }
        return BYOKConfig.endpointIdentity(url.absoluteString)
    }

    static func isSameOrigin(_ redirected: URL?, as original: URL?) -> Bool {
        guard let from = origin(of: original), let to = origin(of: redirected) else { return false }
        return from == to
    }

    /// `session.data(for:)` with a per-task redirect guard, which also covers sessions without the
    /// policy delegate (such as `URLSession.shared`). A refused redirect throws `.redirectRefused`;
    /// `sensitiveValues` (the request's API key) are masked in the target it names.
    static func data(
        for request: URLRequest,
        session: URLSession,
        redacting sensitiveValues: [String] = []
    ) async throws -> (Data, URLResponse) {
        let guardDelegate = BYOKRedirectGuard()
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request, delegate: guardDelegate)
        } catch {
            throw failure(
                after: error,
                refusedTarget: guardDelegate.refusedTarget,
                callerCancelled: Task.isCancelled,
                redacting: sensitiveValues
            )
        }
        if let target = guardDelegate.refusedTarget {
            throw RefineError.redirectRefused(target: displayTarget(target, redacting: sensitiveValues))
        }
        return result
    }

    /// `session.bytes(for:)` with the same guard. The refused redirect's own response is never read.
    static func bytes(
        for request: URLRequest,
        session: URLSession,
        redacting sensitiveValues: [String] = []
    ) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let guardDelegate = BYOKRedirectGuard()
        let result: (URLSession.AsyncBytes, URLResponse)
        do {
            result = try await session.bytes(for: request, delegate: guardDelegate)
        } catch {
            throw failure(
                after: error,
                refusedTarget: guardDelegate.refusedTarget,
                callerCancelled: Task.isCancelled,
                redacting: sensitiveValues
            )
        }
        if let target = guardDelegate.refusedTarget {
            result.0.task.cancel()
            throw RefineError.redirectRefused(target: displayTarget(target, redacting: sensitiveValues))
        }
        return result
    }

    /// The error a failed guarded call reports. The guard cancels the task once it refuses a redirect,
    /// so a cancellation or a broken redirect body after a refusal is the refusal itself, unless the
    /// caller's own task was cancelled.
    static func failure(
        after error: Error,
        refusedTarget: URL?,
        callerCancelled: Bool,
        redacting sensitiveValues: [String]
    ) -> Error {
        if callerCancelled { return error }
        guard let refusedTarget else { return error }
        return RefineError.redirectRefused(target: displayTarget(refusedTarget, redacting: sensitiveValues))
    }

    /// Scheme, host and any explicit port of the refused target, so an https → http downgrade or a
    /// port change is visible to the user; user info, path and query are left out. A host-less target
    /// shows only its scheme. Sensitive values are masked: the endpoint that sent the redirect knows
    /// the key it received and could place it in the target.
    static func displayTarget(_ url: URL, redacting sensitiveValues: [String] = []) -> String {
        let scheme = url.scheme?.lowercased()
        let label: String
        if let host = url.host, !host.isEmpty {
            let shownHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
            let port = url.port.map { ":\($0)" } ?? ""
            label = scheme.map { "\($0)://\(shownHost)\(port)" } ?? "\(shownHost)\(port)"
        } else {
            label = scheme.map { "\($0):" } ?? "?"
        }
        return UpstreamErrorDetail.sanitized(label, redacting: sensitiveValues) ?? "?"
    }

    /// Shared decision for the session delegate and the per-task guard.
    fileprivate static func redirectDecision(
        task: URLSessionTask,
        newRequest: URLRequest
    ) -> URLRequest? {
        let original = task.originalRequest?.url ?? task.currentRequest?.url
        return isSameOrigin(newRequest.url, as: original) ? newRequest : nil
    }
}

/// Session-level redirect policy of `BYOKTransport.session`.
final class BYOKRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(BYOKTransport.redirectDecision(task: task, newRequest: request))
    }
}

/// Per-task redirect policy that records the refused target for the error message and then cancels
/// the task, so nothing waits on the redirect response's body.
final class BYOKRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var refused: URL?

    var refusedTarget: URL? {
        lock.lock()
        defer { lock.unlock() }
        return refused
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        let decision = BYOKTransport.redirectDecision(task: task, newRequest: request)
        guard decision == nil else {
            completionHandler(decision)
            return
        }
        lock.lock()
        refused = request.url ?? URL(string: "unknown:")!
        lock.unlock()
        completionHandler(nil)
        task.cancel()
    }
}
