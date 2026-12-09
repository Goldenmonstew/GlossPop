import Foundation
import XCTest
@testable import GlossPop

final class OpenAICompatibleStructuredTests: XCTestCase {
    override func setUp() {
        super.setUp()
        OpenAITokenLimit.resetCache()
    }

    override func tearDown() {
        OpenAITokenLimit.resetCache()
        super.tearDown()
    }

    func testTokenLimitDefaultsByHostForBothRequestKinds() async throws {
        for (host, key) in [("API.OpenAI.COM", "max_completion_tokens"), ("relay.example.test", "max_tokens")] {
            let harness = makeHarness([
                .response(statusCode: 200, body: validDictionaryCompletion()),
                .response(statusCode: 200, body: validTranslationStream()),
            ], host: host)
            defer { harness.close() }
            let engine = harness.makeEngine(reasoningEffort: "high")

            let result = try await dictionaryResult(from: engine)
            assertValidDictionary(result)
            let snapshots = try await translationSnapshots(from: engine)
            XCTAssertEqual(snapshots.last, "こんにちは")
            try assertTokenLimits([key, key], in: harness, reasoningEffort: "high")
        }
    }

    func testStructuredTokenLimitFallbackReadsPastDisplayCapAndSharesAcceptedChoice() async throws {
        let message = String(repeating: "x", count: UpstreamErrorDetail.maximumDisplayCharacters)
            + " Unsupported parameter: 'max_tokens' is not supported. Use 'max_completion_tokens' instead."
        let harness = makeHarness([
            .response(statusCode: 400, body: upstreamErrorData(message)),
            .response(statusCode: 200, body: validDictionaryCompletion()),
            .response(statusCode: 200, body: validTranslationStream()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)
        assertValidDictionary(result)
        try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)

        let snapshots = try await translationSnapshots(from: harness.engine)
        XCTAssertEqual(snapshots.last, "こんにちは")
        try assertTokenLimits(["max_tokens", "max_completion_tokens", "max_completion_tokens"], in: harness)
    }

    func testStructuredTokenLimitIgnoresEchoedInputAndKeepsServerError() async throws {
        let body = Data(#"""
        {
            "error": {
                "message": "Maximum context length is 8192 tokens",
                "request": {"details": {"loc": ["body", "max_tokens"], "type": "extra_forbidden"}}
            },
            "input": "Example: Unknown parameter max_tokens"
        }
        """#.utf8)
        let harness = makeHarness([
            .response(statusCode: 400, body: body),
            .response(statusCode: 400, body: upstreamErrorData("Second request rejected")),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected the 400 response to fail")
        } catch {
            assertBadRequest(error, host: harness.host, detail: "Maximum context length is 8192 tokens")
        }
        try assertTokenLimits(["max_tokens"], in: harness)
    }

    func testStructuredTokenLimitFallbackUsesServerErrorMessage() async throws {
        let harness = makeHarness([
            .response(statusCode: 400, body: upstreamErrorData("Unknown parameter max_tokens")),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)
        assertValidDictionary(result)
        try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)
    }

    func testStructuredTokenLimitFallbackUsesStringsInErrorContainerArrays() async throws {
        for body in [
            #"{"detail":["Unknown parameter max_tokens"]}"#,
            #"{"error":{"details":[["Unknown parameter max_tokens"]]}}"#,
            #"{"validation":["Unknown parameter max_tokens"]}"#,
        ] {
            let harness = makeHarness([
                .response(statusCode: 400, body: Data(body.utf8)),
                .response(statusCode: 200, body: validDictionaryCompletion()),
            ])
            defer { harness.close() }

            let result = try await dictionaryResult(from: harness.engine)
            assertValidDictionary(result)
            try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)
        }
    }

    func testStructuredTokenLimitIgnoresStringsOutsideErrorContainerArrays() async throws {
        let detail = "Invalid request body"
        let cases: [(String, String?)] = [
            (#"{"error":{"message":"\#(detail)"},"messages":["Unknown parameter max_tokens"]}"#, detail),
            (#"{"error":{"message":"\#(detail)"},"input":["Unknown parameter max_tokens"]}"#, detail),
            (#"["Unknown parameter max_tokens"]"#, nil),
        ]
        for (body, expectedDetail) in cases {
            let harness = makeHarness([
                .response(statusCode: 400, body: Data(body.utf8)),
                .response(statusCode: 400, body: upstreamErrorData("Second request rejected")),
            ])
            defer { harness.close() }

            do {
                _ = try await dictionaryResult(from: harness.engine)
                XCTFail("Expected the 400 response to fail")
            } catch {
                assertBadRequest(error, host: harness.host, detail: expectedDetail)
            }
            try assertTokenLimits(["max_tokens"], in: harness)
        }
    }

    func testStructuredTokenLimitIgnoresQuotedMessageWhenErrorNamesAnotherField() async throws {
        let message = "Invalid messages value 'Unknown parameter max_tokens'"
        for field in [
            #""param":"messages""#,
            #""loc":["body","messages",0,"content"]"#,
            #""param":"max_tokens","loc":["body","messages"]"#,
        ] {
            let body = Data(#"{"error":{\#(field),"message":"\#(message)"}}"#.utf8)
            let harness = makeHarness([
                .response(statusCode: 400, body: body),
                .response(statusCode: 400, body: upstreamErrorData("Second request rejected")),
            ])
            defer { harness.close() }

            do {
                _ = try await dictionaryResult(from: harness.engine)
                XCTFail("Expected the 400 response to fail")
            } catch {
                assertBadRequest(error, host: harness.host, detail: message)
            }
            try assertTokenLimits(["max_tokens"], in: harness)
        }
    }

    func testStructuredTokenLimitFallbackUsesMessageWhenErrorNamesSentField() async throws {
        for body in [
            #"{"error":{"param":"max_tokens","message":"Unknown parameter max_tokens"}}"#,
            #"{"error":{"param":"messages","details":{"loc":["body","max_tokens"],"message":"Unknown parameter max_tokens"}}}"#,
        ] {
            let harness = makeHarness([
                .response(statusCode: 400, body: Data(body.utf8)),
                .response(statusCode: 200, body: validDictionaryCompletion()),
            ])
            defer { harness.close() }

            let result = try await dictionaryResult(from: harness.engine)
            assertValidDictionary(result)
            try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)
        }
    }

    func testStructuredTokenLimitFallbackAcceptsJSONStringAndPlainTextErrors() async throws {
        for body in [#""Unknown parameter max_tokens""#, "Unknown parameter max_tokens"] {
            let harness = makeHarness([
                .response(statusCode: 400, body: Data(body.utf8)),
                .response(statusCode: 200, body: validDictionaryCompletion()),
            ])
            defer { harness.close() }

            let result = try await dictionaryResult(from: harness.engine)
            assertValidDictionary(result)
            try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)
        }
    }

    func testStreamingTokenLimitFallbackReversesChoiceForUnknownErrorShape() async throws {
        let body = Data(#"{"validation":[{"reason":"Unrecognised request argument supplied: max_completion_tokens"}]}"#.utf8)
        let harness = makeHarness([
            .response(statusCode: 400, body: body),
            .response(statusCode: 200, body: validTranslationStream()),
            .response(statusCode: 200, body: validTranslationStream()),
        ], host: "api.openai.com")
        defer { harness.close() }

        let snapshots = try await translationSnapshots(from: harness.engine)
        XCTAssertEqual(snapshots.last, "こんにちは")
        XCTAssertTrue(snapshots.allSatisfy { $0 == "こん" || $0 == "こんにちは" })
        try assertTokenLimits(["max_completion_tokens", "max_tokens"], in: harness)

        let laterSnapshots = try await translationSnapshots(from: harness.engine)
        XCTAssertEqual(laterSnapshots.last, "こんにちは")
        try assertTokenLimits(["max_completion_tokens", "max_tokens", "max_tokens"], in: harness)
    }

    func testTokenLimitCacheIsScopedToEndpointAndModel() async throws {
        let body = Data(#"{"detail":[{"loc":["body","max_tokens"],"type":"extra_forbidden","msg":"Extra inputs are not permitted"}]}"#.utf8)
        let harness = makeHarness([
            .response(statusCode: 400, body: body),
            .response(statusCode: 200, body: validDictionaryCompletion()),
            .response(statusCode: 200, body: validDictionaryCompletion()),
            .response(statusCode: 200, body: validDictionaryCompletion()),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let engines = [
            harness.engine,
            harness.makeEngine(model: "another-model"),
            harness.makeEngine(apiPath: "/another/v1/chat/completions"),
            harness.engine,
        ]
        for engine in engines {
            let result = try await dictionaryResult(from: engine)
            assertValidDictionary(result)
        }
        try assertTokenLimits(
            ["max_tokens", "max_completion_tokens", "max_tokens", "max_tokens", "max_completion_tokens"],
            in: harness
        )
    }

    func testTokenLimitFallbackStillRunsAfterTransientRetry() async throws {
        let harness = makeHarness([
            .response(statusCode: 502, body: Data()),
            .response(statusCode: 400, body: upstreamErrorData("Use 'max_completion_tokens' instead.")),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)
        assertValidDictionary(result)
        try assertTokenLimits(["max_tokens", "max_tokens", "max_completion_tokens"], in: harness)
    }

    func testTokenLimitFallbackTriesOtherFieldOnceAndDoesNotRememberARejection() async throws {
        let harness = makeHarness([
            .response(statusCode: 400, body: upstreamErrorData("Unknown field 'max_tokens'.")),
            .response(statusCode: 400, body: upstreamErrorData("'max_completion_tokens' is not permitted; Bearer test-key")),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected the second 400 to fail")
        } catch {
            assertBadRequest(error, host: harness.host, detail: "'max_completion_tokens' is not permitted; Bearer ••••")
        }
        try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)

        let result = try await dictionaryResult(from: harness.engine)
        assertValidDictionary(result)
        try assertTokenLimits(["max_tokens", "max_completion_tokens", "max_tokens"], in: harness)
    }

    func testClientErrorDoesNotRetry() async throws {
        for stream in [false, true] {
            let harness = makeHarness([
                .response(
                    statusCode: 400,
                    body: upstreamErrorData("unsupported model; supplied max_tokens; x-api-key=test-key")
                ),
            ])
            defer { harness.close() }

            do {
                if stream {
                    _ = try await translationSnapshots(from: harness.engine)
                } else {
                    _ = try await dictionaryResult(from: harness.engine)
                }
                XCTFail("Expected the 400 response to fail")
            } catch {
                assertBadRequest(
                    error, host: harness.host, detail: "unsupported model; supplied max_tokens; credential: ••••"
                )
            }

            XCTAssertEqual(harness.sequence.requestCount, 1)
        }
    }

    func testOversizedTokenLimitRejectionDoesNotRetry() async throws {
        let message = "'max_tokens' is not supported. " + String(repeating: "x", count: UpstreamErrorDetail.maximumBodyBytes)
        let data = upstreamErrorData(message)
        for stream in [false, true] {
            let harness = makeHarness([.response(statusCode: 400, body: data)])
            defer { harness.close() }

            do {
                if stream {
                    _ = try await translationSnapshots(from: harness.engine)
                } else {
                    _ = try await dictionaryResult(from: harness.engine)
                }
                XCTFail("Expected the 400 response to fail")
            } catch {
                assertBadRequest(error, host: harness.host, detail: nil)
            }

            XCTAssertEqual(harness.sequence.requestCount, 1)
        }
    }

    func testStreamingClientErrorIncludesSanitizedDetail() async throws {
        let harness = makeHarness([
            .response(
                statusCode: 401,
                body: upstreamErrorData("invalid API key: test-key")
            ),
        ])
        defer { harness.close() }

        do {
            for try await _ in harness.engine.refine(
                source: "hello",
                draft: "",
                targetCode: "zh-Hans"
            ) {}
            XCTFail("Expected the 401 response to fail")
        } catch let error as RefineError {
            guard case .http(let statusCode, let host, let detail) = error else {
                return XCTFail("Expected an HTTP error, got \(error)")
            }
            XCTAssertEqual(statusCode, 401)
            XCTAssertEqual(host, harness.host)
            XCTAssertEqual(detail, "invalid credential: ••••")
            XCTAssertFalse(error.localizedDescription.contains("test-key"))
        } catch {
            XCTFail("Expected RefineError.http, got \(error)")
        }
    }

    func testOversizedStreamingErrorFallsBackToStatusOnly() async throws {
        let harness = makeHarness([
            .response(
                statusCode: 502,
                body: Data(repeating: 0x61, count: UpstreamErrorDetail.maximumBodyBytes + 1)
            ),
        ])
        defer { harness.close() }

        do {
            for try await _ in harness.engine.refine(
                source: "hello",
                draft: "",
                targetCode: "zh-Hans"
            ) {}
            XCTFail("Expected the 502 response to fail")
        } catch let error as RefineError {
            guard case .http(let statusCode, let host, let detail) = error else {
                return XCTFail("Expected an HTTP error, got \(error)")
            }
            XCTAssertEqual(statusCode, 502)
            XCTAssertEqual(host, harness.host)
            XCTAssertNil(detail)
        } catch {
            XCTFail("Expected RefineError.http, got \(error)")
        }
    }

    func testStreamingErrorFrameIsSanitized() async throws {
        let body = Data(
            (#"data: {"error":{"message":"relay rejected Bearer test-key"}}"# + "\n\n").utf8
        )
        let harness = makeHarness([.response(statusCode: 200, body: body)])
        defer { harness.close() }

        do {
            for try await _ in harness.engine.refine(
                source: "hello",
                draft: "",
                targetCode: "zh-Hans"
            ) {}
            XCTFail("Expected the stream error frame to fail")
        } catch let error as RefineError {
            guard case .message(let message) = error else {
                return XCTFail("Expected a message error, got \(error)")
            }
            XCTAssertFalse(message.contains("test-key"))
            XCTAssertTrue(message.contains("••••"))
        } catch {
            XCTFail("Expected RefineError.message, got \(error)")
        }
    }

    func testServerErrorRetriesOnceThenSucceeds() async throws {
        let harness = makeHarness([
            .response(statusCode: 500, body: Data()),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)

        assertValidDictionary(result)
        XCTAssertEqual(harness.sequence.requestCount, 2)
    }

    func testServerErrorRetriesOnceAndKeepsLatestDetail() async throws {
        let harness = makeHarness([
            .response(statusCode: 500, body: upstreamErrorData("first failure")),
            .response(statusCode: 502, body: upstreamErrorData("second failure")),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected both server responses to fail")
        } catch let error as RefineError {
            guard case .http(let statusCode, let host, let detail) = error else {
                return XCTFail("Expected an HTTP error, got \(error)")
            }
            XCTAssertEqual(statusCode, 502)
            XCTAssertEqual(host, harness.host)
            XCTAssertEqual(detail, "second failure")
        } catch {
            XCTFail("Expected RefineError.http, got \(error)")
        }

        XCTAssertEqual(harness.sequence.requestCount, 2)
    }

    func testMalformedResponseRetriesOnceThenSucceeds() async throws {
        let harness = makeHarness([
            .response(statusCode: 200, body: completionData(content: "not JSON")),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)

        assertValidDictionary(result)
        XCTAssertEqual(harness.sequence.requestCount, 2)
    }

    func testEmptyStructuredResultRetriesOnceThenSucceeds() async throws {
        let harness = makeHarness([
            .response(statusCode: 200, body: completionData(content: "{}")),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)

        assertValidDictionary(result)
        XCTAssertEqual(harness.sequence.requestCount, 2)
    }

    func testCancelledTransportDoesNotRetryAndThrowsCancellation() async throws {
        let harness = makeHarness([
            .failure(code: .cancelled),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Expected: transport cancellation preserves structured concurrency semantics.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }

        XCTAssertEqual(harness.sequence.requestCount, 1)
    }

    func testTimedOutTransportDoesNotRetry() async throws {
        let harness = makeHarness([
            .failure(code: .timedOut),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected the timed-out request to fail")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        } catch {
            XCTFail("Expected URLError.timedOut, got \(error)")
        }

        XCTAssertEqual(harness.sequence.requestCount, 1)
    }

    func testNonTimeoutTransportErrorRetriesOnceThenSucceeds() async throws {
        let harness = makeHarness([
            .failure(code: .networkConnectionLost),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        let result = try await dictionaryResult(from: harness.engine)

        assertValidDictionary(result)
        XCTAssertEqual(harness.sequence.requestCount, 2)
    }

    func testCancelledTokenLimitFallbackPropagatesWithoutCaching() async throws {
        let harness = makeHarness([
            .response(statusCode: 400, body: upstreamErrorData("'max_tokens' is an unknown parameter.")),
            .failure(code: .cancelled),
            .response(statusCode: 200, body: validDictionaryCompletion()),
        ])
        defer { harness.close() }

        do {
            _ = try await dictionaryResult(from: harness.engine)
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // The fallback uses the same cancellation handling as the initial request.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
        try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)

        let result = try await dictionaryResult(from: harness.engine)
        assertValidDictionary(result)
        try assertTokenLimits(["max_tokens", "max_completion_tokens", "max_tokens"], in: harness)
    }

    func testCancelledStreamingFallbackPropagatesWithoutRetrying() async throws {
        let harness = makeHarness([
            .response(statusCode: 400, body: upstreamErrorData("'max_tokens' is not supported.")),
            .failure(code: .cancelled),
        ])
        defer { harness.close() }

        do {
            _ = try await translationSnapshots(from: harness.engine)
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // Stream cancellation can also arrive as a transport error.
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch {
            XCTFail("Expected cancellation, got \(error)")
        }
        try assertTokenLimits(["max_tokens", "max_completion_tokens"], in: harness)
    }

    private func translationSnapshots(from engine: OpenAICompatibleEngine) async throws -> [String] {
        var snapshots: [String] = []
        for try await snapshot in engine.refine(source: "hello", draft: "", targetCode: "ja") {
            snapshots.append(snapshot)
        }
        return snapshots
    }

    private func assertTokenLimits(
        _ keys: [String],
        in harness: StructuredTransportHarness,
        reasoningEffort: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let bodies = harness.sequence.requestBodies
        XCTAssertEqual(bodies.count, keys.count, file: file, line: line)
        for (data, key) in zip(bodies, keys) {
            let data = try XCTUnwrap(data, file: file, line: line)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any], file: file, line: line)
            let otherKey = key == "max_tokens" ? "max_completion_tokens" : "max_tokens"
            XCTAssertEqual(body[key] as? Int, 4096, file: file, line: line)
            XCTAssertNil(body[otherKey], file: file, line: line)
            XCTAssertEqual(body["reasoning_effort"] as? String, reasoningEffort, file: file, line: line)
        }
    }

    private func assertBadRequest(
        _ error: any Error,
        host: String,
        detail: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let error = error as? RefineError,
              case .http(let statusCode, let receivedHost, let receivedDetail) = error else {
            return XCTFail("Expected an HTTP error, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(statusCode, 400, file: file, line: line)
        XCTAssertEqual(receivedHost, host, file: file, line: line)
        XCTAssertEqual(receivedDetail, detail, file: file, line: line)
    }

    private func dictionaryResult(from engine: OpenAICompatibleEngine) async throws -> StructuredResult {
        try await engine.structured(
            kind: .word,
            source: "resilience",
            firstLanguage: "zh-Hans",
            secondLanguage: "en"
        )
    }

    private func assertValidDictionary(
        _ result: StructuredResult,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard case .dictionary(let entry) = result else {
            return XCTFail("Expected a dictionary result", file: file, line: line)
        }
        XCTAssertEqual(entry.headword, "resilience", file: file, line: line)
        XCTAssertEqual(entry.senses.first?.translation, "韧性", file: file, line: line)
    }
}

private struct StructuredTransportHarness {
    let session: URLSession
    let sequence: StructuredResponseSequence
    let host: String

    var engine: OpenAICompatibleEngine { makeEngine() }

    func makeEngine(
        model: String = "test-model",
        apiPath: String = "/v1/chat/completions",
        reasoningEffort: String = "default"
    ) -> OpenAICompatibleEngine {
        let snapshot = BYOKSnapshot(
            baseURL: "https://\(host)",
            apiPath: apiPath,
            model: model,
            apiKey: "test-key",
            reasoningEffort: reasoningEffort,
            customSystem: "",
            customUser: ""
        )
        return OpenAICompatibleEngine(snapshot: snapshot, session: session)
    }

    func close() {
        StructuredURLProtocol.unregister(host: host)
        session.invalidateAndCancel()
    }
}

private func makeHarness(
    _ steps: [StructuredResponseStep],
    host: String = "\(UUID().uuidString.lowercased()).example.test"
) -> StructuredTransportHarness {
    let sequence = StructuredResponseSequence(steps)
    StructuredURLProtocol.register(sequence, host: host)

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StructuredURLProtocol.self]
    return StructuredTransportHarness(
        session: URLSession(configuration: configuration),
        sequence: sequence,
        host: host
    )
}

private enum StructuredResponseStep: Sendable {
    case response(statusCode: Int, body: Data)
    case failure(code: URLError.Code)
}

private final class StructuredResponseSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [StructuredResponseStep]
    private var capturedBodies: [Data?] = []

    init(_ steps: [StructuredResponseStep]) {
        self.steps = steps
    }

    var requestCount: Int { lock.withLock { capturedBodies.count } }
    var requestBodies: [Data?] { lock.withLock { capturedBodies } }

    func next(for request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let body = Self.body(of: request)
        let step = try lock.withLock {
            capturedBodies.append(body)
            guard !steps.isEmpty else { throw URLError(.resourceUnavailable) }
            return steps.removeFirst()
        }

        switch step {
        case .response(let statusCode, let body):
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (response, body)
        case .failure(let code):
            throw URLError(code)
        }
    }

    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        let bufferSize = 1024
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        var body = Data()
        while true {
            let count = stream.read(&buffer, maxLength: bufferSize)
            guard count >= 0 else { return nil }
            if count == 0 { return body }
            body.append(contentsOf: buffer.prefix(count))
        }
    }
}

private final class StructuredURLProtocol: URLProtocol, @unchecked Sendable {
    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var sequences: [String: StructuredResponseSequence] = [:]

    static func register(_ sequence: StructuredResponseSequence, host: String) {
        registryLock.lock()
        sequences[host.lowercased()] = sequence
        registryLock.unlock()
    }

    static func unregister(host: String) {
        registryLock.lock()
        sequences.removeValue(forKey: host.lowercased())
        registryLock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let host = request.url?.host else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        Self.registryLock.lock()
        let sequence = Self.sequences[host.lowercased()]
        Self.registryLock.unlock()
        guard let sequence else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }

        do {
            let (response, data) = try sequence.next(for: request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func completionData(content: String) -> Data {
    try! JSONSerialization.data(withJSONObject: [
        "choices": [
            ["message": ["content": content]],
        ],
    ])
}

private func upstreamErrorData(_ message: String) -> Data {
    try! JSONSerialization.data(withJSONObject: [
        "error": ["message": message],
    ])
}

private func validTranslationStream() -> Data {
    Data("""
    data: {"choices":[{"delta":{"content":"こん"}}]}

    data: {"choices":[{"delta":{"content":"にちは"}}]}

    data: [DONE]

    """.utf8)
}

private func validDictionaryCompletion() -> Data {
    completionData(
        content: """
        {
          "headword": "resilience",
          "senses": [
            {
              "definition": "the ability to recover from difficulty",
              "translation": "韧性"
            }
          ],
          "idioms": []
        }
        """
    )
}
