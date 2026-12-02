import Foundation

// BYOK refine via any OpenAI-compatible /v1/chat/completions endpoint: cloud, 中转 relay, or local
// Ollama/LM Studio (PLAN §4). Streams SSE deltas, yielding cumulative snapshots. Holds an immutable
// BYOKSnapshot so the request + provenance stay consistent even if settings change mid-stream.
struct OpenAICompatibleEngine: RefineEngine {
    let snapshot: BYOKSnapshot
    let session: URLSession

    init(snapshot: BYOKSnapshot, session: URLSession = BYOKTransport.session) {
        self.snapshot = snapshot
        self.session = session
    }

    var label: String { snapshot.label }
    var provenance: String { snapshot.provenance }
    func isAvailable() async -> Bool { true } // constructed only from a ready snapshot

    func refine(source: String, draft: String, targetCode: String) -> AsyncThrowingStream<String, Error> {
        let snapshot = self.snapshot
        // Cumulative snapshots → safe to drop intermediate frames if the UI can't keep up.
        return AsyncThrowingStream(String.self, bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task {
                do {
                    guard let url = snapshot.chatURL else {
                        throw RefineError.invalidEndpoint(
                            String(localized: "Invalid endpoint URL (needs http(s) and a host)")
                        )
                    }
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.timeoutInterval = 60 // idle timeout — a stalled relay can't hang the card forever
                    BYOKAuthentication.apply(
                        apiKey: snapshot.apiKey,
                        format: snapshot.apiFormat,
                        header: snapshot.apiKeyHeader,
                        isLocal: snapshot.isLocal,
                        to: &request
                    )
                    var body: [String: Any] = [
                        "model": snapshot.model,
                        "stream": true,
                        "messages": RefinePrompt.messages(source: source, draft: draft, targetCode: targetCode,
                                                          customSystem: snapshot.customSystem, customUser: snapshot.customUser),
                    ]
                    if snapshot.reasoningEffort != "default" { body["reasoning_effort"] = snapshot.reasoningEffort }
                    let bytes = try await self.openStream(request, body: body, endpoint: url)

                    var accumulated = ""
                    streaming: for try await line in bytes.lines {
                        switch SSE.parse(line: line) {
                        case .delta(let text), .lengthLimit(let text):
                            if !text.isEmpty { accumulated += text; continuation.yield(accumulated) }
                        case .done: break streaming
                        case .error(let message):
                            throw RefineError.message(
                                UpstreamErrorDetail.sanitized(
                                    message,
                                    redacting: [snapshot.apiKey]
                                ) ?? "upstream error"
                            )
                        case .ignore: continue
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func openStream(
        _ initialRequest: URLRequest,
        body: [String: Any],
        endpoint: URL
    ) async throws -> URLSession.AsyncBytes {
        var request = initialRequest
        var tokenLimit = OpenAITokenLimit(endpoint: endpoint, model: snapshot.model)
        while true {
            try Task.checkCancellation()
            request.httpBody = try tokenLimit.encode(body)
            let (bytes, response) = try await BYOKTransport.bytes(
                for: request,
                session: session,
                redacting: [snapshot.apiKey]
            )
            guard let http = response as? HTTPURLResponse else { return bytes }
            if (200..<300).contains(http.statusCode) {
                tokenLimit.rememberAcceptedParameter()
                return bytes
            }

            let errorBody = try await UpstreamErrorDetail.boundedBody(from: bytes)
            if tokenLimit.switchIfRejected(statusCode: http.statusCode, errorBody: errorBody) {
                continue
            }
            throw RefineError.http(
                statusCode: http.statusCode,
                host: snapshot.host,
                detail: errorBody.flatMap { UpstreamErrorDetail.detail(from: $0, apiKey: snapshot.apiKey) }
            )
        }
    }
}

enum RefineError: LocalizedError {
    case message(String)
    case invalidEndpoint(String)
    case http(statusCode: Int, host: String, detail: String? = nil)
    case malformedStructuredResponse
    case emptyStructuredResult
    /// The endpoint redirected to another origin; the redirect was not followed.
    case redirectRefused(target: String)

    var errorDescription: String? {
        switch self {
        case .message(let message), .invalidEndpoint(let message):
            return message
        case .http(let statusCode, let host, let detail):
            let summary = "HTTP \(statusCode) from \(host)"
            return detail.map { "\(summary) — \($0)" } ?? summary
        case .malformedStructuredResponse:
            return String(localized: "Couldn't parse the structured response")
        case .emptyStructuredResult:
            return String(localized: "Empty structured result")
        case .redirectRefused(let target):
            return String(localized: "The endpoint redirected to another address (\(target)). Nothing was sent there — enter that address in Settings if you trust it.")
        }
    }
}
