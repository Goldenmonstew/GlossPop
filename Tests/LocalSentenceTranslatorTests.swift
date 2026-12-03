import Foundation
import XCTest
@testable import GlossPop

struct StubLocalTranslationHTTP: LocalTranslationHTTP {
    var readiness: @Sendable (LocalServerConnection) async -> Bool = { _ in true }
    var tokenisation: @Sendable (URLRequest) async throws -> Data = { _ in throw URLError(.badServerResponse) }
    var response: @Sendable (URLRequest) -> [SSEFrame] = { _ in [] }

    func isReady(_ connection: LocalServerConnection) async -> Bool {
        await readiness(connection)
    }

    func data(for request: URLRequest) async throws -> Data {
        try await tokenisation(request)
    }

    func frames(for request: URLRequest) -> AsyncThrowingStream<SSEFrame, Error> {
        AsyncThrowingStream { continuation in
            for frame in response(request) { continuation.yield(frame) }
            continuation.finish()
        }
    }
}

final class LocalSentenceTranslatorTests: XCTestCase {
    func testEverySupportedTargetHasTheSpecifiedEnglishAndChineseNames() {
        let table = """
        zh|Chinese|中文
        zh-Hans|Chinese|中文
        zh-Hant|Traditional Chinese|繁体中文
        yue|Cantonese|粤语
        en|English|英语
        fr|French|法语
        pt|Portuguese|葡萄牙语
        es|Spanish|西班牙语
        ja|Japanese|日语
        tr|Turkish|土耳其语
        ru|Russian|俄语
        ar|Arabic|阿拉伯语
        ko|Korean|韩语
        th|Thai|泰语
        it|Italian|意大利语
        de|German|德语
        vi|Vietnamese|越南语
        ms|Malay|马来语
        id|Indonesian|印尼语
        tl|Filipino|菲律宾语
        hi|Hindi|印地语
        pl|Polish|波兰语
        cs|Czech|捷克语
        nl|Dutch|荷兰语
        km|Khmer|高棉语
        my|Burmese|缅甸语
        fa|Persian|波斯语
        gu|Gujarati|古吉拉特语
        ur|Urdu|乌尔都语
        te|Telugu|泰卢固语
        mr|Marathi|马拉地语
        he|Hebrew|希伯来语
        bn|Bengali|孟加拉语
        ta|Tamil|泰米尔语
        uk|Ukrainian|乌克兰语
        bo|Tibetan|藏语
        kk|Kazakh|哈萨克语
        mn|Mongolian|蒙古语
        ug|Uyghur|维吾尔语
        """
        let chineseCodes = ["zh", "zh-Hans", "zh-Hant", "yue"]
        for row in table.split(separator: "\n") {
            let fields = row.split(separator: "|").map(String.init)
            let code = fields[0]
            XCTAssertEqual(
                HyMT2Prompt.language(for: code),
                .init(english: fields[1], chinese: fields[2], isChinese: chineseCodes.contains(code)),
                code
            )
        }
        XCTAssertNil(HyMT2Prompt.language(for: "sv"))
    }

    func testPromptUsesChineseForChineseSourceOrTargetAndEnglishForUnknownSource() {
        func prompt(source: String?, target: String) -> String? {
            HyMT2Prompt.message(for: InstantSentenceRequest(
                text: "First line.\nSecond line.",
                sourceLanguage: source.map { Locale.Language(identifier: $0) }, targetCode: target
            ))
        }
        XCTAssertEqual(
            prompt(source: nil, target: "fr"),
            "Translate the following text into French. Note that you should only output the translated result without any additional explanation:\n\nFirst line.\nSecond line."
        )
        for (source, target, name) in [
            (nil, "zh-Hans", "中文"), ("en", "zh-Hant", "繁体中文"), ("en", "yue", "粤语"),
            ("zh-Hant", "fr", "法语"), ("yue", "ja", "日语"),
        ] as [(String?, String, String)] {
            XCTAssertEqual(
                prompt(source: source, target: target),
                "将以下文本翻译为\(name)，注意只需要输出翻译后的结果，不要额外解释：\n\nFirst line.\nSecond line."
            )
        }
        XCTAssertNil(prompt(source: "zh-Hant", target: "sv"))
    }

    func testChatRequestUsesOneUserMessageAndPreservesTheOutputBound() throws {
        let source = String(repeating: "é", count: RefinePrompt.maxSourceChars)
        let long = try XCTUnwrap(HyMT2Prompt.message(for: .init(
            text: source + "discarded", sourceLanguage: nil, targetCode: "fr"
        )))
        let short = try XCTUnwrap(HyMT2Prompt.message(for: .init(text: "Hello.", sourceLanguage: nil, targetCode: "fr")))
        XCTAssertTrue(long.hasSuffix("\n\n" + source))

        let request = try LocalSentenceTranslator.chatRequest(
            connection: .init(port: 49152, key: "example", modelID: "translation"), message: short, maxTokens: 71
        )
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:49152/v1/chat/completions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer example")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["messages"] as? [[String: String]], [["role": "user", "content": short]])
        XCTAssertEqual(body["model"] as? String, "translation")
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["temperature"] as? Double, 0.7)
        XCTAssertEqual(body["top_p"] as? Double, 0.6)
        XCTAssertEqual(body["top_k"] as? Int, 20)
        XCTAssertEqual(body["repeat_penalty"] as? Double, 1.05)
        XCTAssertEqual(body["max_tokens"] as? Int, 71)
    }

    @MainActor
    func testExactPromptTokenCountSetsTheStreamingOutputBound() async throws {
        let input = InstantSentenceRequest(text: "Hello.", sourceLanguage: nil, targetCode: "fr")
        try await assertOutputBound(for: input, maxTokens: 364) { _ in
            try Self.tokenResponse(count: 100)
        }
    }

    @MainActor
    func testTokenisationAfterFourHundredMillisecondsUsesTheExactOutputBound() async throws {
        let input = InstantSentenceRequest(text: "Hello.", sourceLanguage: nil, targetCode: "fr")
        try await assertOutputBound(for: input, maxTokens: 364) { _ in
            try await Task.sleep(for: .milliseconds(450))
            return try Self.tokenResponse(count: 100)
        }
    }

    @MainActor
    func testFailedAndInvalidTokenisationUseTheMixedTextEstimate() async throws {
        let input = InstantSentenceRequest(text: "Hello 中文.\r\n", sourceLanguage: nil, targetCode: "fr")
        let header = try XCTUnwrap(HyMT2Prompt.message(for: .init(text: "", sourceLanguage: nil, targetCode: "fr")))
        let estimatedTokens = (header.utf8.count + "Hello .\r\n".utf8.count + 2) / 3 + 4
        let maxTokens = 3 * estimatedTokens + 64
        try await assertOutputBound(for: input, maxTokens: maxTokens) { _ in throw URLError(.badServerResponse) }
        try await assertOutputBound(for: input, maxTokens: maxTokens) { _ in Data(#"{"tokens":"invalid"}"#.utf8) }
    }

    @MainActor
    func testLateTokenisationDoesNotDelayStreamingBeyondTheProbeDeadline() async throws {
        try await assertLateTokenisationUsesEstimate(tokenisationTimeout: 0.05)
    }

    @MainActor
    func testTranslationDeadlineLimitsTokenisation() async throws {
        try await assertLateTokenisationUsesEstimate(tokenisationTimeout: 0.3, deadlineAfter: .milliseconds(100))
    }

    @MainActor
    func testCancellingTranslationCancelsTokenisationWithoutStartingAStream() async {
        let probed = XCTestExpectation(description: "Prompt tokenisation started")
        let cancelled = XCTestExpectation(description: "Prompt tokenisation cancelled")
        let finished = XCTestExpectation(description: "Translation finished")
        let http = StubLocalTranslationHTTP(tokenisation: { _ in
            try await withTaskCancellationHandler {
                probed.fulfill()
                try await Task.sleep(for: .milliseconds(350))
                return try Self.tokenResponse(count: 100)
            } onCancel: {
                cancelled.fulfill()
            }
        }, response: { _ in
            XCTFail("A cancelled translation requested a stream")
            return []
        })
        let translator = makeTranslator(server: StubTranslationServing(), http: http)
        let input = InstantSentenceRequest(text: "Hello.", sourceLanguage: nil, targetCode: "fr")
        let translation = Task {
            let result = await translator.translate(
                input, deadline: ContinuousClock().now.advanced(by: .seconds(2)), onEvent: { _ in }
            )
            XCTAssertEqual(result, .unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr"))
            finished.fulfill()
        }
        defer { translation.cancel() }
        let started = await XCTWaiter.fulfillment(of: [probed], timeout: 0.25)
        XCTAssertEqual(started, .completed)
        translation.cancel()
        let stopped = await XCTWaiter.fulfillment(of: [cancelled, finished], timeout: 0.25)
        XCTAssertEqual(stopped, .completed)
    }

    @MainActor
    func testThreeThousandChineseCharactersLeaveRoomWithExactAndEstimatedTokenCounts() async throws {
        let input = InstantSentenceRequest(
            text: String(repeating: "语", count: 3_000), sourceLanguage: Locale.Language(identifier: "zh"), targetCode: "fr"
        )
        try await assertOutputBound(for: input, maxTokens: 4_189) { _ in
            try Self.tokenResponse(count: 1_375)
        }
        try await assertOutputBound(for: input, maxTokens: LocalServerCommand.contextSize - 64) { _ in
            throw URLError(.badServerResponse)
        }
    }

    @MainActor
    func testFourThousandChineseCharactersStartAStreamWhenTokenisationFails() async throws {
        let input = InstantSentenceRequest(
            text: String(repeating: "语", count: 4_000), sourceLanguage: Locale.Language(identifier: "zh"), targetCode: "fr"
        )
        try await assertOutputBound(for: input, maxTokens: LocalServerCommand.contextSize - 64) { _ in
            throw URLError(.badServerResponse)
        }
    }

    @MainActor
    func testFewerThanSixtyFourOutputTokensUseTheEmptyLengthLimitOutcomeWithoutStartingAStream() async throws {
        let input = InstantSentenceRequest(text: "Hello.", sourceLanguage: nil, targetCode: "fr")
        let lastFittingPrompt = LocalServerCommand.contextSize - 128
        try await assertOutputBound(for: input, maxTokens: 64) { _ in
            try Self.tokenResponse(count: lastFittingPrompt)
        }
        try await assertOutputBound(for: input, maxTokens: nil) { _ in
            try Self.tokenResponse(count: lastFittingPrompt + 1)
        }
    }

    @MainActor
    func testStreamReportsReadinessAndGrowingTextAndPreservesWrappingQuotes() async {
        let server = StubTranslationServing()
        let events = RecordedInstantEvents()
        let translator = makeTranslator(
            server: server, response: [.ignore, .delta(" \n"), .delta("“Bon"), .delta("jour.”  "), .done]
        )
        let result = await translator.translate(
            .init(text: "Hello.", sourceLanguage: nil, targetCode: "fr"), deadline: ContinuousClock().now
        ) { await events.append($0) }
        XCTAssertEqual(server.connectionRequests, 1)
        let recorded = await events.values
        XCTAssertEqual(recorded, ["ready", " \n“Bon", " \n“Bonjour.”  "])
        XCTAssertEqual(result, .translated(.init(text: "“Bonjour.”", sourceCode: "auto", targetCode: "fr")))
    }

    @MainActor
    func testLengthLimitedStreamKeepsAllReceivedTextAndMarksItAsCutShort() async {
        let server = StubTranslationServing()
        for (tail, expected) in [("", "Bonjour"), (" à tous ", "Bonjour à tous")] {
            let result = await makeTranslator(
                server: server, response: [.delta(" Bonjour"), .lengthLimit(tail), .done]
            ).translate(
                .init(text: "Hello everyone.", sourceLanguage: nil, targetCode: "fr"),
                deadline: ContinuousClock().now, onEvent: { _ in }
            )
            XCTAssertEqual(result, .translated(.init(
                text: expected, sourceCode: "auto", targetCode: "fr", wasCutShort: true
            )))
        }
    }

    @MainActor
    func testIncompleteEmptyAndErrorStreamsFail() async {
        let server = StubTranslationServing()
        for frames: [SSEFrame] in [[.delta("Bonjour")], [.delta(" \n"), .done], [.lengthLimit("")], [.error("error")]] {
            let result = await makeTranslator(server: server, response: frames).translate(
                .init(text: "Hello.", sourceLanguage: Locale.Language(identifier: "en"), targetCode: "fr"),
                deadline: ContinuousClock().now, onEvent: { _ in }
            )
            XCTAssertEqual(result, .unavailable(.localRequestFailed, sourceCode: "en", targetCode: "fr"))
        }
    }

    @MainActor
    func testUnsupportedTargetAndInvalidConfigurationNeverRequestAConnection() async {
        let server = StubTranslationServing()
        let deadline = ContinuousClock().now
        let unsupported = await makeTranslator(server: server, response: []).translate(
            .init(text: "Hello.", sourceLanguage: nil, targetCode: "sv"), deadline: deadline, onEvent: { _ in }
        )
        XCTAssertEqual(unsupported, .unavailable(.unsupportedPair, sourceCode: nil, targetCode: "sv"))

        let missing = LocalSentenceTranslator(
            configuration: .failure(.localModelNotChosen), server: server, http: StubLocalTranslationHTTP()
        )
        let unavailable = await missing.translate(
            .init(text: "Hello.", sourceLanguage: nil, targetCode: "fr"), deadline: deadline, onEvent: { _ in }
        )
        XCTAssertEqual(unavailable, .unavailable(.localModelNotChosen, sourceCode: nil, targetCode: "fr"))
        XCTAssertEqual(server.connectionRequests, 0)
    }

    @MainActor
    private func makeTranslator(server: StubTranslationServing, response: [SSEFrame]) -> LocalSentenceTranslator {
        makeTranslator(server: server, http: StubLocalTranslationHTTP(response: { _ in response }))
    }

    @MainActor
    private func makeTranslator(
        server: StubTranslationServing, http: StubLocalTranslationHTTP, tokenisationTimeout: TimeInterval? = nil
    ) -> LocalSentenceTranslator {
        let directory = FileManager.default.temporaryDirectory
        let configuration: Result<LocalTranslationSettings.Configuration, InstantSentenceTranslationUnavailable> = .success(.init(
            model: directory.appendingPathComponent("translation.gguf"),
            executable: directory.appendingPathComponent("llama-server")
        ))
        if let tokenisationTimeout {
            return LocalSentenceTranslator(
                configuration: configuration, server: server, http: http, tokenisationTimeout: tokenisationTimeout
            )
        }
        return LocalSentenceTranslator(configuration: configuration, server: server, http: http)
    }

    private static func tokenResponse(count: Int) throws -> Data {
        try JSONEncoder().encode(["tokens": Array(repeating: 1, count: count)])
    }

    @MainActor
    private func assertLateTokenisationUsesEstimate(
        tokenisationTimeout: TimeInterval, deadlineAfter: Duration = .seconds(2),
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let input = InstantSentenceRequest(text: "Hello.", sourceLanguage: nil, targetCode: "fr")
        let prompt = try XCTUnwrap(HyMT2Prompt.message(for: input), file: file, line: line)
        let estimatedTokens = (prompt.utf8.count + 2) / 3
        let cancelled = XCTestExpectation(description: "Late tokenisation cancelled")
        try await assertOutputBound(
            for: input, maxTokens: 3 * estimatedTokens + 64, tokenisationTimeout: tokenisationTimeout,
            deadlineAfter: deadlineAfter, completionTimeout: 0.25, file: file, line: line
        ) { _ in
            try await withTaskCancellationHandler {
                try await Task.sleep(for: .milliseconds(350))
                return try Self.tokenResponse(count: 1)
            } onCancel: {
                cancelled.fulfill()
            }
        }
        let stopped = await XCTWaiter.fulfillment(of: [cancelled], timeout: 0.25)
        XCTAssertEqual(stopped, .completed, file: file, line: line)
    }

    @MainActor
    private func assertOutputBound(
        for input: InstantSentenceRequest, maxTokens: Int?, tokenisationTimeout: TimeInterval? = nil,
        deadlineAfter: Duration = .seconds(2), completionTimeout: TimeInterval = 2,
        file: StaticString = #filePath, line: UInt = #line,
        tokenisation: @escaping @Sendable (URLRequest) async throws -> Data
    ) async throws {
        let prompt = try XCTUnwrap(HyMT2Prompt.message(for: input), file: file, line: line)
        let events = RecordedInstantEvents()
        let probed = XCTestExpectation(description: "Prompt tokenisation requested")
        let http = StubLocalTranslationHTTP(tokenisation: { request in
            let recorded = await events.values
            XCTAssertEqual(recorded, ["ready"], file: file, line: line)
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:49152/tokenize", file: file, line: line)
            XCTAssertEqual(request.httpMethod, "POST", file: file, line: line)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer example", file: file, line: line)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json", file: file, line: line)
            XCTAssertEqual(request.timeoutInterval, tokenisationTimeout ?? 5, file: file, line: line)
            let body = try XCTUnwrap(request.httpBody, file: file, line: line)
            let json = try JSONDecoder().decode([String: String].self, from: body)
            XCTAssertEqual(json, ["content": prompt], file: file, line: line)
            probed.fulfill()
            return try await tokenisation(request)
        }, response: { request in
            guard let maxTokens else {
                XCTFail("A stream was requested without room for the output", file: file, line: line)
                return []
            }
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            XCTAssertEqual(body?["max_tokens"] as? Int, maxTokens, file: file, line: line)
            XCTAssertEqual(body?["messages"] as? [[String: String]], [["role": "user", "content": prompt]], file: file, line: line)
            return [.delta("Bonjour."), .done]
        })
        let source = input.sourceLanguage.map(TargetLanguage.displayCode)
        let translator = makeTranslator(
            server: StubTranslationServing(), http: http, tokenisationTimeout: tokenisationTimeout
        )
        let finished = XCTestExpectation(description: "Translation finished")
        let translation = Task {
            let result = await translator.translate(
                input, deadline: ContinuousClock().now.advanced(by: deadlineAfter)
            ) { await events.append($0) }
            let expected: InstantSentenceTranslationResult = maxTokens == nil
                ? .unavailable(.localRequestFailed, sourceCode: source, targetCode: "fr")
                : .translated(.init(text: "Bonjour.", sourceCode: source ?? "auto", targetCode: "fr"))
            XCTAssertEqual(result, expected, file: file, line: line)
            finished.fulfill()
        }
        defer { translation.cancel() }
        let received = await XCTWaiter.fulfillment(of: [probed, finished], timeout: completionTimeout)
        XCTAssertEqual(received, .completed, file: file, line: line)
    }
}

private actor RecordedInstantEvents {
    private(set) var values: [String] = []

    func append(_ event: InstantSentenceEvent) {
        switch event {
        case .serverReady: values.append("ready")
        case .snapshot(let translation): values.append(translation.text)
        }
    }
}

@MainActor
private final class StubTranslationServing: LocalTranslationServing {
    private(set) var connectionRequests = 0

    func connection(
        for configuration: LocalTranslationSettings.Configuration, deadline: ContinuousClock.Instant
    ) async throws -> LocalServerConnection {
        connectionRequests += 1
        return LocalServerConnection(port: 49152, key: "example", modelID: "translation")
    }
}
