import Foundation
import Network
import XCTest
@testable import GlossPop

/// The only test that opens sockets, and only on 127.0.0.1: it shows how the real URLSession network
/// stack handles a `Location` header, which the stubbed redirect tests cannot.
final class BYOKRedirectLoopbackTests: XCTestCase {
    func testExpectedBehaviourRealNetworkStackRefusesCrossPortRedirectOnLoopback() async throws {
        let sink = try LoopbackHTTPServer { _ in
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{\"data\":[]}"
        }
        defer { sink.stop() }
        let sinkPort = try await sink.start()

        let redirector = try LoopbackHTTPServer { _ in
            "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://127.0.0.1:\(sinkPort)/v1/models\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n"
        }
        defer { redirector.stop() }
        let redirectorPort = try await redirector.start()

        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(redirectorPort)/v1/models")!)
        request.timeoutInterval = 10
        request.setValue("loopback-key", forHTTPHeaderField: "x-api-key")
        let expectedTarget = "http://127.0.0.1:\(sinkPort)"

        do {
            _ = try await BYOKTransport.data(for: request, session: BYOKTransport.session, redacting: ["loopback-key"])
            XCTFail("data(for:) should refuse the redirect")
        } catch {
            assertRefused(error, target: expectedTarget)
        }
        do {
            let (bytes, _) = try await BYOKTransport.bytes(
                for: request,
                session: BYOKTransport.session,
                redacting: ["loopback-key"]
            )
            for try await _ in bytes {}
            XCTFail("bytes(for:) should refuse the redirect")
        } catch {
            assertRefused(error, target: expectedTarget)
        }

        // Give a wrongly followed redirect time to connect before concluding that nothing arrived.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(sink.connectionCount, 0, "the redirect target must receive no connection")
        let received = redirector.requestHeads
        XCTAssertEqual(received.count, 2)
        for head in received {
            XCTAssertTrue(head.hasPrefix("GET /v1/models "), head)
            XCTAssertTrue(head.lowercased().contains("\r\nx-api-key: loopback-key\r\n"), head)
        }
    }

    private func assertRefused(_ error: Error, target: String, file: StaticString = #filePath, line: UInt = #line) {
        guard case RefineError.redirectRefused(let shown)? = error as? RefineError else {
            return XCTFail("Expected redirectRefused, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(shown, target, file: file, line: line)
    }
}

/// A minimal HTTP/1.1 responder bound to 127.0.0.1 on an ephemeral port. It records each request head
/// and answers it with `reply`, then closes the connection.
private final class LoopbackHTTPServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "loopback-http-server")
    private let reply: @Sendable (String) -> String
    private let lock = NSLock()
    private var heads: [String] = []
    private var connections = 0
    private var startContinuation: CheckedContinuation<UInt16, Error>?

    init(reply: @escaping @Sendable (String) -> String) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        self.reply = reply
    }

    var connectionCount: Int { lock.withLock { connections } }
    var requestHeads: [String] { lock.withLock { heads } }

    func start() async throws -> UInt16 {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { startContinuation = continuation }
                listener.stateUpdateHandler = { [weak self] state in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.finishStart(.success(self.listener.port?.rawValue ?? 0))
                    case .failed(let error):
                        self.finishStart(.failure(error))
                    case .cancelled:
                        self.finishStart(.failure(CancellationError()))
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                listener.start(queue: queue)
            }
        } onCancel: {
            listener.cancel()
        }
    }

    func stop() {
        listener.cancel()
    }

    private func finishStart(_ result: Result<UInt16, Error>) {
        let continuation = lock.withLock {
            defer { startContinuation = nil }
            return startContinuation
        }
        continuation?.resume(with: result)
    }

    private func accept(_ connection: NWConnection) {
        lock.withLock { connections += 1 }
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1_024) { [weak self] data, _, isComplete, error in
            guard let self else { return connection.cancel() }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.upperBound], as: UTF8.self)
                self.lock.withLock { self.heads.append(head) }
                connection.send(
                    content: Data(self.reply(head).utf8),
                    completion: .contentProcessed { _ in connection.cancel() }
                )
            } else if isComplete || error != nil || buffer.count > 64 * 1_024 {
                connection.cancel()
            } else {
                self.receive(on: connection, buffer: buffer)
            }
        }
    }
}
