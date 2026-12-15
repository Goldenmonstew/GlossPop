import Foundation
import XCTest
@testable import GlossPop

/// Downloads the real Hy-MT2 file (1.13 GB) only when `GLOSSPOP_LIVE_MODEL_DOWNLOAD=1`, to check both
/// hosts, the fallback, resume and the pinned checksum against the network before a release:
///
///     TEST_RUNNER_GLOSSPOP_LIVE_MODEL_DOWNLOAD=1 xcodebuild test … \
///       -only-testing:GlossPopTests/LocalModelLiveDownloadTests
///
/// `GLOSSPOP_LIVE_MODEL_DIRECTORY` keeps the finished model in that folder instead of deleting it.
final class LocalModelLiveDownloadTests: XCTestCase {
    /// Passes the real transport through until a byte budget runs out, then drops the connection.
    private final class BudgetTransport: LocalModelTransport, @unchecked Sendable {
        private let base = URLSessionLocalModelTransport()
        private let lock = NSLock()
        private var remaining: Int64
        private var urls: [URL] = []

        init(budget: Int64) {
            remaining = budget
        }

        var requestedURLs: [URL] { lock.withLock { urls } }

        private func take(_ count: Int) -> Int {
            lock.withLock {
                let allowed = Int(min(Int64(count), remaining))
                remaining -= Int64(allowed)
                return allowed
            }
        }

        func fetch(_ url: URL, from offset: Int64) -> LocalModelTransfer {
            lock.withLock { urls.append(url) }
            let upstream = base.fetch(url, from: offset)
            let events = AsyncThrowingStream<LocalModelTransportEvent, Error> { continuation in
                let relay = Task {
                    do {
                        // Only bytes of a successful response count, not an error page's body.
                        var charging = false
                        for try await event in upstream.events {
                            guard case .data(let data) = event, charging else {
                                if case .response(let response) = event {
                                    charging = (200..<300).contains(response.statusCode)
                                }
                                continuation.yield(event)
                                continue
                            }
                            let allowed = take(data.count)
                            if allowed > 0 { continuation.yield(.data(data.prefix(allowed))) }
                            if allowed < data.count {
                                continuation.finish(throwing: URLError(.networkConnectionLost))
                                return
                            }
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in relay.cancel() }
            }
            return LocalModelTransfer(events: events, consumed: upstream.consumed)
        }
    }

    func testDownloadsThePinnedModelAcrossBothHostsAndResumes() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["GLOSSPOP_LIVE_MODEL_DOWNLOAD"] == "1" else {
            throw XCTSkip("Set GLOSSPOP_LIVE_MODEL_DOWNLOAD=1 to download the real model.")
        }
        let keep = environment["GLOSSPOP_LIVE_MODEL_DIRECTORY"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let directory = keep ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalModelLiveDownloadTests-\(UUID().uuidString)", isDirectory: true)
        defer { if keep == nil { try? FileManager.default.removeItem(at: directory) } }
        let real = LocalModelArtifact.hyMT2
        let partial = directory.appendingPathComponent(real.partialFileName)
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(real.fileName))

        // A revision that does not exist stands in for an unreachable Hugging Face; ModelScope takes over
        // until the connection drops after 64 MiB.
        let missing = LocalModelSource(
            name: "Missing revision",
            url: URL(string: "https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/resolve/0000000000000000000000000000000000000000/\(real.fileName)")!
        )
        let fallback = LocalModelArtifact(
            fileName: real.fileName, size: real.size, sha256: real.sha256, sources: [missing, real.sources[1]]
        )
        let budget: Int64 = 64 << 20
        let interrupted = BudgetTransport(budget: budget)
        do {
            _ = try await LocalModelDownloader(
                artifact: fallback, directory: directory, transport: interrupted,
                availableCapacity: LocalModelDownloader.volumeCapacity
            ).run { _ in }
            XCTFail("The dropped connection should stop the first run")
        } catch {
            XCTAssertEqual(error as? LocalModelDownloadFailure, .network)
        }
        XCTAssertEqual(LocalModelDownloader.fileSize(at: partial), budget)
        XCTAssertEqual(interrupted.requestedURLs.first, missing.url)
        XCTAssertTrue(interrupted.requestedURLs.contains(real.sources[1].url))

        // The resume asks Hugging Face for the rest with a range request, then checks the whole file.
        let started = ContinuousClock.now
        let url = try await LocalModelDownloader(
            artifact: real, directory: directory, transport: URLSessionLocalModelTransport(),
            availableCapacity: LocalModelDownloader.volumeCapacity
        ).run { _ in }
        XCTAssertEqual(LocalModelDownloader.fileSize(at: url), real.size)
        XCTAssertNil(LocalModelDownloader.fileSize(at: partial))
        print("Live model download resumed and verified in \(ContinuousClock.now - started)")
    }
}
