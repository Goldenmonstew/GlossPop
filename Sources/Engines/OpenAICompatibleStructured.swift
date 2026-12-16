import Foundation

// BYOK structured output (PLAN §2.5): a non-streaming chat completion asking for JSON, parsed tolerantly
// into a DictionaryEntry / SentenceAnalysis. No response_format (many relays reject it) — the prompt forces
// JSON and StructuredJSON.object() tolerates fences/prose.
extension OpenAICompatibleEngine: StructuredRefineEngine {
    func structured(kind: InputKind, source: String, firstLanguage: String, secondLanguage: String) async throws -> StructuredResult {
        guard let url = snapshot.chatURL else {
            throw RefineError.invalidEndpoint(String(localized: "Invalid endpoint URL"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        BYOKAuthentication.apply(
            apiKey: snapshot.apiKey,
            format: snapshot.apiFormat,
            header: snapshot.apiKeyHeader,
            isLocal: snapshot.isLocal,
            to: &request
        )
        var body: [String: Any] = [
            "model": snapshot.model,
            "stream": false,
            "messages": [
                ["role": "system", "content": StructuredPrompt.system],
                ["role": "user", "content": StructuredPrompt.user(kind: kind, source: source, firstLanguage: firstLanguage, secondLanguage: secondLanguage)],
            ],
        ]
        if snapshot.reasoningEffort != "default" { body["reasoning_effort"] = snapshot.reasoningEffort }

        // Malformed JSON, empty results, server errors and non-timeout network failures share one retry.
        // A token-limit rejection has its own retry to resend the same request with the other field.
        var tokenLimit = OpenAITokenLimit(endpoint: url, model: snapshot.model)
        var lastError: any Error = RefineError.malformedStructuredResponse
        var remainingAttempts = 2
        while remainingAttempts > 0 {
            try Task.checkCancellation()
            request.httpBody = try tokenLimit.encode(body)
            remainingAttempts -= 1
            do {
                let (data, response) = try await BYOKTransport.data(
                    for: request,
                    session: session,
                    redacting: [snapshot.apiKey]
                )
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                if tokenLimit.switchIfRejected(statusCode: code, errorBody: data) {
                    remainingAttempts += 1
                    continue
                }
                if (400..<500).contains(code) {
                    throw RefineError.http(
                        statusCode: code,
                        host: snapshot.host,
                        detail: UpstreamErrorDetail.detail(from: data, apiKey: snapshot.apiKey)
                    )
                }
                guard (200..<300).contains(code) else {
                    lastError = RefineError.http(
                        statusCode: code,
                        host: snapshot.host,
                        detail: UpstreamErrorDetail.detail(from: data, apiKey: snapshot.apiKey)
                    )
                    continue
                }
                tokenLimit.rememberAcceptedParameter()
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let content = (choices.first?["message"] as? [String: Any])?["content"] as? String,
                      let object = StructuredJSON.object(from: content) else {
                    lastError = RefineError.malformedStructuredResponse
                    continue
                }
                switch kind {
                case .word, .phrase:
                    let entry = StructuredJSON.dictionary(from: object)
                    if entry.isEmpty {
                        lastError = RefineError.emptyStructuredResult
                        continue
                    } // → caller falls back to plain refine
                    return .dictionary(entry)
                case .sentence, .expression, .comparison:
                    let analysis = StructuredJSON.sentence(from: object)
                    if analysis.isEmpty {
                        lastError = RefineError.emptyStructuredResult
                        continue
                    }
                    return .sentence(analysis)
                }
            } catch let e as RefineError {
                throw e   // deterministic client error — no retry
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch let e as URLError where e.code == .timedOut {
                throw e   // already waited a full idle timeout — do not retry
            } catch {
                lastError = error   // transient network blip — retry once
            }
        }
        try Task.checkCancellation()
        throw lastError
    }
}
