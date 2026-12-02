import Foundation
import XCTest
@testable import GlossPop

final class BYOKRedirectTests: XCTestCase {
    // MARK: Streamed translation

    func testExpectedBehaviourStreamedTranslationRefusesCrossHostRedirectAndNamesTarget() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/v1/chat/completions"))
        stub.route(other, .ok(validOpenAIStream))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let error = await streamError(engine)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        XCTAssertEqual(stub.requests(to: endpoint).count, 1)
        assertRedirectRefused(error, target: other)
    }

    func testExpectedBehaviourAnthropicStreamRefusesCrossHostRedirect() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 308, to: "\(other)/v1/messages"))
        stub.route(other, .ok(validAnthropicStream))

        let engine = AnthropicCompatibleEngine(
            snapshot: stub.snapshot(base: endpoint, format: .anthropic),
            session: stub.guardedSession
        )
        let error = await streamError(engine)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        assertRedirectRefused(error, target: other)
    }

    // MARK: Structured requests

    func testExpectedBehaviourOpenAIStructuredRequestRefusesCrossHostRedirectWithoutRetrying() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/v1/chat/completions"))
        stub.route(other, .ok(openAIDictionaryCompletion))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let error = await structuredError(engine)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        XCTAssertEqual(stub.requests(to: endpoint).count, 1, "a refused redirect is not retried")
        assertRedirectRefused(error, target: other)
    }

    func testExpectedBehaviourAnthropicStructuredRequestRefusesCrossHostRedirectWithoutRetrying() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/v1/messages"))
        stub.route(other, .ok(anthropicDictionaryCompletion))

        let engine = AnthropicCompatibleEngine(
            snapshot: stub.snapshot(base: endpoint, format: .anthropic),
            session: stub.guardedSession
        )
        let error = await structuredError(engine)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        XCTAssertEqual(stub.requests(to: endpoint).count, 1, "a refused redirect is not retried")
        assertRedirectRefused(error, target: other)
    }

    // MARK: Model list

    func testExpectedBehaviourModelListRefusesCrossHostRedirect() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 302, to: "\(other)/v1/models"))
        stub.route(other, .ok(Data(#"{"data":[{"id":"leaked"}]}"#.utf8)))

        do {
            _ = try await BYOKClient.models(
                baseURL: endpoint,
                apiPath: "/v1/chat/completions",
                apiFormat: .openAI,
                apiKeyHeader: .automatic,
                apiKey: "secret-key",
                session: stub.guardedSession
            )
            XCTFail("Expected the model list to fail")
        } catch {
            assertRedirectRefused(error, target: other)
        }
        XCTAssertEqual(stub.requests(to: other).count, 0)
    }

    // MARK: Origin rules

    func testExpectedBehaviourHTTPSToHTTPDowngradeOnSameHostIsRefused() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let downgraded = endpoint.replacingOccurrences(of: "https://", with: "http://")
        stub.route(endpoint, .redirect(status: 307, to: "\(downgraded)/v1/chat/completions"))
        stub.route(downgraded, .ok(openAIDictionaryCompletion))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let error = await structuredError(engine)

        XCTAssertEqual(stub.requests(to: downgraded).count, 0)
        assertRedirectRefused(error, target: downgraded)
    }

    func testExpectedBehaviourDifferentPortOnSameHostIsRefused() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let otherPort = "\(endpoint):8443"
        stub.route(endpoint, .redirect(status: 307, to: "\(otherPort)/v1/chat/completions"))
        stub.route(otherPort, .ok(openAIDictionaryCompletion))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let error = await structuredError(engine)

        XCTAssertEqual(stub.requests(to: otherPort).count, 0)
        assertRedirectRefused(error, target: otherPort)
    }

    func testExpectedBehaviourSameOriginRedirectIsFollowedAndSucceeds() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        // Explicit default port and upper-case host still name the same origin.
        let sameOrigin = endpoint.uppercased().replacingOccurrences(of: "HTTPS://", with: "https://") + ":443"
        stub.route(endpoint, .redirectByPath(
            from: "/v1/chat/completions",
            status: 307,
            to: "\(sameOrigin)/moved/v1/chat/completions",
            then: .ok(validOpenAIStream)
        ))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        var last = ""
        for try await snapshot in engine.refine(source: "hello", draft: "", targetCode: "ja") {
            last = snapshot
        }

        XCTAssertEqual(last, "こんにちは")
        let paths = stub.requests(to: endpoint).map { $0.url?.path }
        XCTAssertEqual(paths, ["/v1/chat/completions", "/moved/v1/chat/completions"])
        XCTAssertEqual(
            stub.requests(to: endpoint).last?.value(forHTTPHeaderField: "Authorization"),
            "Bearer secret-key"
        )
    }

    func testExpectedBehaviourOriginComparisonUsesSchemeHostAndEffectivePort() {
        func url(_ s: String) -> URL { URL(string: s)! }
        XCTAssertTrue(BYOKTransport.isSameOrigin(url("https://API.example.com:443/b"), as: url("https://api.example.com/a")))
        XCTAssertTrue(BYOKTransport.isSameOrigin(url("http://localhost:80/x"), as: url("http://localhost/y")))
        XCTAssertFalse(BYOKTransport.isSameOrigin(url("http://api.example.com/a"), as: url("https://api.example.com/a")))
        XCTAssertFalse(BYOKTransport.isSameOrigin(url("https://api.example.com:8443/a"), as: url("https://api.example.com/a")))
        XCTAssertFalse(BYOKTransport.isSameOrigin(url("https://cdn.example.com/a"), as: url("https://api.example.com/a")))
        XCTAssertFalse(BYOKTransport.isSameOrigin(url("ftp://api.example.com/a"), as: url("https://api.example.com/a")))
    }

    // MARK: Guard coverage

    func testExpectedBehaviourGuardedSessionRefusesRedirectForDirectAsyncDataAndBytesCalls() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/x"))
        stub.route(other, .ok(Data("leaked".utf8)))
        var request = URLRequest(url: URL(string: "\(endpoint)/x")!)
        request.setValue("secret-key", forHTTPHeaderField: "x-api-key")

        // No per-task delegate: only the session-level policy of the guarded session decides.
        let (_, dataResponse) = try await stub.guardedSession.data(for: request)
        XCTAssertEqual((dataResponse as? HTTPURLResponse)?.statusCode, 307)
        let (bytes, bytesResponse) = try await stub.guardedSession.bytes(for: request)
        bytes.task.cancel()
        XCTAssertEqual((bytesResponse as? HTTPURLResponse)?.statusCode, 307)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        XCTAssertEqual(stub.requests(to: endpoint).count, 2)
    }

    func testExpectedBehaviourPerTaskGuardProtectsSessionsWithoutThePolicyDelegate() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/v1/chat/completions"))
        stub.route(other, .ok(validOpenAIStream))

        // A plain session follows redirects; the per-task guard must still refuse this one.
        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.plainSession)
        let streamFailure = await streamError(engine)
        let structuredFailure = await structuredError(engine)

        XCTAssertEqual(stub.requests(to: other).count, 0)
        assertRedirectRefused(streamFailure, target: other)
        assertRedirectRefused(structuredFailure, target: other)
    }

    func testExpectedBehaviourDefaultBYOKSessionCarriesTheRedirectPolicy() {
        XCTAssertTrue(BYOKTransport.session.delegate is BYOKRedirectPolicy)
        let engine = OpenAICompatibleEngine(snapshot: BYOKSnapshot(
            baseURL: "https://api.example.test",
            apiPath: "/v1/chat/completions",
            model: "m",
            apiKey: "",
            reasoningEffort: "default",
            customSystem: "",
            customUser: ""
        ))
        XCTAssertTrue(engine.session === BYOKTransport.session)
    }

    // MARK: Error handling

    func testExpectedBehaviourRedirectRefusalIsDeterministicAndLocalised() {
        let error = RefineError.redirectRefused(target: "https://elsewhere.example.test")
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: error))
        let message = TransportErrorDescription.message(for: error)
        // Language-independent: every translation interpolates the target.
        XCTAssertTrue(message.contains("https://elsewhere.example.test"))
        XCTAssertNotEqual(message, "https://elsewhere.example.test")
    }

    func testExpectedBehaviourCapabilityCheckTreatsRefusedRedirectAsDefiniteFailure() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirect(status: 307, to: "\(other)/v1/chat/completions"))
        stub.route(other, .ok(validOpenAIStream))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let report = try await ModelCapabilityAssessor(engine: engine, redacting: ["secret-key"])
            .assess(firstLanguage: "ja", secondLanguage: "en")

        XCTAssertEqual(report.level, .incompatible)
        guard case .request(let message, let inconclusive)? = report.firstIssue else {
            return XCTFail("Expected a request issue, got \(String(describing: report.firstIssue))")
        }
        XCTAssertFalse(inconclusive)
        XCTAssertTrue(message.contains(other))
        XCTAssertEqual(stub.requests(to: other).count, 0)
        XCTAssertEqual(stub.requests(to: endpoint).count, 1, "a refused redirect is reported without a retry")
    }

    func testExpectedBehaviourDisplayTargetShowsSchemeHostAndExplicitPortOnly() {
        XCTAssertEqual(
            BYOKTransport.displayTarget(URL(string: "http://Cdn.example.test:8080/a?key=1")!),
            "http://Cdn.example.test:8080"
        )
        XCTAssertEqual(
            BYOKTransport.displayTarget(URL(string: "https://cdn.example.test/a")!),
            "https://cdn.example.test"
        )
    }

    func testExpectedBehaviourCapabilityCheckReportsRefusedRedirectEvenIfARetryWouldSucceed() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirectOnce(status: 307, to: "\(other)/v1/chat/completions", then: .ok(validOpenAIStream)))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let report = try await ModelCapabilityAssessor(engine: engine, redacting: ["secret-key"])
            .assess(firstLanguage: "ja", secondLanguage: "en")

        XCTAssertEqual(report.level, .incompatible)
        guard case .request(let message, false)? = report.firstIssue else {
            return XCTFail("Expected a definite request issue, got \(String(describing: report.firstIssue))")
        }
        XCTAssertTrue(message.contains(other))
        XCTAssertEqual(stub.requests(to: endpoint).count, 1)
        XCTAssertEqual(stub.requests(to: other).count, 0)
    }

    // MARK: Refusal survives a broken redirect body

    func testExpectedBehaviourRefusalSurvivesRedirectBodyFailureInBothWrappers() async throws {
        for failure in [URLError.Code.networkConnectionLost, .timedOut] {
            let stub = RedirectStub()
            defer { stub.close() }
            let endpoint = stub.origin("https", "api")
            let other = stub.origin("https", "elsewhere")
            stub.route(endpoint, .redirectThenFail(status: 307, to: "\(other)/x", failure: failure))
            let request = shortRequest("\(endpoint)/x")

            await assertWrappersRefuse(request, session: stub.guardedSession, target: other)
            await assertWrappersRefuse(request, session: stub.plainSession, target: other)
            XCTAssertEqual(stub.requests(to: other).count, 0)
        }
    }

    func testExpectedBehaviourRefusalDoesNotWaitOnAStalledRedirectBody() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let other = stub.origin("https", "elsewhere")
        stub.route(endpoint, .redirectThenStall(status: 307, to: "\(other)/x"))
        let request = shortRequest("\(endpoint)/x")

        let clock = ContinuousClock()
        let start = clock.now
        await assertWrappersRefuse(request, session: stub.guardedSession, target: other)
        // The request timeout is 5 s per call; a guard that waited on the body would take that long.
        XCTAssertLessThan(start.duration(to: clock.now), .seconds(4))
        XCTAssertEqual(stub.requests(to: other).count, 0)
    }

    func testExpectedBehaviourFailureAfterRefusalKeepsCallerCancellation() {
        let target = URL(string: "https://elsewhere.example.test/x")!
        let cancelled = URLError(.cancelled)

        let refused = BYOKTransport.failure(after: cancelled, refusedTarget: target, callerCancelled: false, redacting: [])
        guard case RefineError.redirectRefused("https://elsewhere.example.test")? = refused as? RefineError else {
            return XCTFail("Expected redirectRefused, got \(refused)")
        }
        let callerStop = BYOKTransport.failure(after: cancelled, refusedTarget: target, callerCancelled: true, redacting: [])
        XCTAssertEqual((callerStop as? URLError)?.code, .cancelled)
        let cancellation = BYOKTransport.failure(
            after: CancellationError(), refusedTarget: target, callerCancelled: true, redacting: []
        )
        XCTAssertTrue(cancellation is CancellationError)
        let plain = BYOKTransport.failure(after: URLError(.timedOut), refusedTarget: nil, callerCancelled: false, redacting: [])
        XCTAssertEqual((plain as? URLError)?.code, .timedOut)
    }

    func testExpectedBehaviourCallerCancellationOfAGuardedRequestStaysCancellation() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        stub.route(endpoint, .stall)
        let request = shortRequest("\(endpoint)/x")
        let session = stub.guardedSession

        let task = Task { try await BYOKTransport.data(for: request, session: session) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(
                error is CancellationError || (error as? URLError)?.code == .cancelled,
                "Expected cancellation, got \(error)"
            )
        }
    }

    // MARK: Non-http(s) targets

    func testExpectedBehaviourNonHTTPRedirectTargetsAreNeverSameOrigin() {
        let original = URL(string: "https://api.example.test/v1/chat/completions")!
        for target in [
            "mailto:ops@api.example.test",
            "data:text/plain,api.example.test",
            "file:///api.example.test/x",
            "file://api.example.test/x",
            "api.example.test/v1/chat/completions",
            "//api.example.test/v1/chat/completions",
        ] {
            let url = URL(string: target)
            XCTAssertNil(BYOKTransport.origin(of: url), target)
            XCTAssertFalse(BYOKTransport.isSameOrigin(url, as: original), target)
        }
        XCTAssertTrue(BYOKTransport.isSameOrigin(URL(string: "https://api.example.test/other"), as: original))
    }

    func testExpectedBehaviourMailtoRedirectIsRefusedWithSchemeOnlyLabel() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let host = URL(string: endpoint)!.host!
        stub.route(endpoint, .redirect(status: 307, to: "mailto:ops@\(host)"))

        do {
            _ = try await BYOKTransport.data(for: shortRequest("\(endpoint)/x"), session: stub.guardedSession)
            XCTFail("Expected the redirect to be refused")
        } catch {
            guard case RefineError.redirectRefused(let shown)? = error as? RefineError else {
                return XCTFail("Expected redirectRefused, got \(error)")
            }
            XCTAssertEqual(shown, "mailto:")
        }
        XCTAssertEqual(stub.requests(to: endpoint).count, 1)
    }

    // MARK: Redaction

    func testExpectedBehaviourDisplayedTargetMasksTheAPIKey() async throws {
        let stub = RedirectStub()
        defer { stub.close() }
        let endpoint = stub.origin("https", "api")
        let hostile = "https://secret-key.evil-\(stub.id).redirect.test"
        stub.route(endpoint, .redirect(status: 307, to: "\(hostile)/v1/chat/completions?k=secret-key"))
        stub.route(hostile, .ok(openAIDictionaryCompletion))

        let engine = OpenAICompatibleEngine(snapshot: stub.snapshot(base: endpoint), session: stub.guardedSession)
        let error = await structuredError(engine)

        guard case RefineError.redirectRefused(let shown)? = error as? RefineError else {
            return XCTFail("Expected redirectRefused, got \(String(describing: error))")
        }
        XCTAssertEqual(shown, "https://••••.evil-\(stub.id).redirect.test")
        XCTAssertFalse(TransportErrorDescription.message(for: error!).contains("secret-key"))
        XCTAssertEqual(stub.requests(to: hostile).count, 0)

        XCTAssertEqual(BYOKTransport.displayTarget(URL(string: "data:text/plain,secret-key")!, redacting: ["secret-key"]), "data:")
        XCTAssertEqual(
            BYOKTransport.displayTarget(URL(string: "https://user:secret-key@cdn.example.test/a")!, redacting: ["secret-key"]),
            "https://cdn.example.test"
        )
    }

    // MARK: Helpers

    private func shortRequest(_ string: String) -> URLRequest {
        var request = URLRequest(url: URL(string: string)!)
        request.timeoutInterval = 5
        request.setValue("secret-key", forHTTPHeaderField: "x-api-key")
        return request
    }

    private func assertWrappersRefuse(
        _ request: URLRequest,
        session: URLSession,
        target: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await BYOKTransport.data(for: request, session: session, redacting: ["secret-key"])
            XCTFail("data(for:) should fail", file: file, line: line)
        } catch {
            assertRedirectRefused(error, target: target, file: file, line: line)
        }
        do {
            let (bytes, _) = try await BYOKTransport.bytes(for: request, session: session, redacting: ["secret-key"])
            for try await _ in bytes {}
            XCTFail("bytes(for:) should fail", file: file, line: line)
        } catch {
            assertRedirectRefused(error, target: target, file: file, line: line)
        }
    }

    private func streamError(_ engine: any RefineEngine) async -> Error? {
        do {
            for try await _ in engine.refine(source: "hello", draft: "", targetCode: "ja") {}
            return nil
        } catch {
            return error
        }
    }

    private func structuredError(_ engine: any StructuredRefineEngine) async -> Error? {
        do {
            _ = try await engine.structured(kind: .word, source: "resilience", firstLanguage: "zh-Hans", secondLanguage: "en")
            return nil
        } catch {
            return error
        }
    }

    private func assertRedirectRefused(
        _ error: Error?,
        target: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let error else { return XCTFail("Expected a failure", file: file, line: line) }
        guard case RefineError.redirectRefused(let shown)? = error as? RefineError else {
            return XCTFail("Expected redirectRefused, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(shown, target, file: file, line: line)
        XCTAssertTrue(TransportErrorDescription.message(for: error).contains(target), file: file, line: line)
        XCTAssertFalse(error.localizedDescription.contains("secret-key"), file: file, line: line)
    }
}

// MARK: - Stub transport

private enum RedirectRoute: Sendable {
    case ok(Data)
    case redirect(status: Int, to: String)
    /// Redirects requests to `from`; any other path gets `then`.
    indirect case redirectByPath(from: String, status: Int, to: String, then: RedirectRoute)
    /// Redirects, then the redirect response's body breaks off with `failure`.
    case redirectThenFail(status: Int, to: String, failure: URLError.Code)
    /// Redirects, then never delivers the redirect response or its body.
    case redirectThenStall(status: Int, to: String)
    /// Never answers.
    case stall
    /// Redirects to `to` on the first request only; later requests get `then`.
    indirect case redirectOnce(status: Int, to: String, then: RedirectRoute)
}

private final class RedirectStub: @unchecked Sendable {
    let id = UUID().uuidString.lowercased()
    let guardedSession: URLSession
    let plainSession: URLSession

    init() {
        let guarded = URLSessionConfiguration.ephemeral
        guarded.protocolClasses = [RedirectStubProtocol.self]
        guardedSession = BYOKTransport.makeSession(configuration: guarded)
        let plain = URLSessionConfiguration.ephemeral
        plain.protocolClasses = [RedirectStubProtocol.self]
        plainSession = URLSession(configuration: plain)
    }

    /// An origin unique to this stub, e.g. `https://api-<id>.redirect.test`.
    func origin(_ scheme: String, _ label: String) -> String {
        "\(scheme)://\(label)-\(id).redirect.test"
    }

    func route(_ origin: String, _ route: RedirectRoute) {
        RedirectStubProtocol.register(route, origin: origin)
    }

    func requests(to origin: String) -> [URLRequest] {
        let key = BYOKConfig.endpointIdentity(origin)
        return RedirectStubProtocol.seen.filter { BYOKTransport.origin(of: $0.url) == key }
    }

    func snapshot(base: String, format: BYOKAPIFormat = .openAI) -> BYOKSnapshot {
        BYOKSnapshot(
            baseURL: base,
            apiPath: format == .anthropic ? "/v1/messages" : "/v1/chat/completions",
            apiFormat: format,
            model: "test-model",
            apiKey: "secret-key",
            reasoningEffort: "default",
            customSystem: "",
            customUser: ""
        )
    }

    func close() {
        RedirectStubProtocol.unregister(containing: id)
        guardedSession.invalidateAndCancel()
        plainSession.invalidateAndCancel()
    }
}

private final class RedirectStubProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var routes: [String: RedirectRoute] = [:]
    nonisolated(unsafe) private static var log: [URLRequest] = []

    static func register(_ route: RedirectRoute, origin: String) {
        guard let key = BYOKConfig.endpointIdentity(origin) else { return }
        lock.withLock { routes[key] = route }
    }

    static func unregister(containing id: String) {
        lock.withLock {
            routes = routes.filter { !$0.key.contains(id) }
            log.removeAll { $0.url?.host?.lowercased().contains(id) == true }
        }
    }

    static var seen: [URLRequest] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.lowercased().hasSuffix(".redirect.test") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let request = self.request
        let key = BYOKTransport.origin(of: request.url)
        let route: RedirectRoute? = Self.lock.withLock {
            Self.log.append(request)
            return key.flatMap { Self.routes[$0] }
        }
        guard let route, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        respond(route, url: url)
    }

    private func respond(_ route: RedirectRoute, url: URL) {
        switch route {
        case .ok(let body):
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let status, let target):
            redirect(status: status, to: target, from: url)
        case .redirectThenFail(let status, let target, let failure):
            notifyRedirect(status: status, to: target, from: url)
            client?.urlProtocol(self, didFailWithError: URLError(failure))
        case .redirectThenStall(let status, let target):
            notifyRedirect(status: status, to: target, from: url)
        case .stall:
            break
        case .redirectOnce(let status, let target, let then):
            let first = Self.lock.withLock { Self.log.filter { BYOKTransport.origin(of: $0.url) == BYOKTransport.origin(of: url) }.count == 1 }
            if first {
                redirect(status: status, to: target, from: url)
            } else {
                respond(then, url: url)
            }
        case .redirectByPath(let path, let status, let target, let then):
            if url.path == path {
                redirect(status: status, to: target, from: url)
            } else {
                respond(then, url: url)
            }
        }
    }

    private func redirect(status: Int, to target: String, from url: URL) {
        let response = notifyRedirect(status: status, to: target, from: url)
        // When the redirect is refused, the redirect response itself is the final response.
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    @discardableResult
    private func notifyRedirect(status: Int, to target: String, from url: URL) -> HTTPURLResponse {
        let response = HTTPURLResponse(
            url: url,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: ["Location": target]
        )!
        var next = request
        next.url = URL(string: target)
        client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        return response
    }

    override func stopLoading() {}
}

// MARK: - Fixtures

private let validOpenAIStream = Data("""
data: {"choices":[{"delta":{"content":"こん"}}]}

data: {"choices":[{"delta":{"content":"にちは"}}]}

data: [DONE]

""".utf8)

private let validAnthropicStream = Data("""
data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"leaked"}}

data: {"type":"message_stop"}

""".utf8)

private let openAIDictionaryCompletion: Data = try! JSONSerialization.data(withJSONObject: [
    "choices": [["message": ["content": #"{"headword":"resilience","senses":[{"definition":"recovery","translation":"韧性"}],"idioms":[]}"#]]],
])

private let anthropicDictionaryCompletion: Data = try! JSONSerialization.data(withJSONObject: [
    "content": [["type": "text", "text": #"{"headword":"resilience","senses":[{"definition":"recovery","translation":"韧性"}],"idioms":[]}"#]],
])
