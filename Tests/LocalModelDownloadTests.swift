import CryptoKit
import Foundation
import XCTest
@testable import GlossPop

/// Serves scripted responses per URL and records each request's URL and starting offset.
final class ScriptedModelTransport: LocalModelTransport, @unchecked Sendable {
    enum Step: Sendable {
        /// Sends the response and chunks, then finishes or drops the connection.
        case serve(LocalModelResponse, [Data], dropsConnection: Bool = false)
        /// Fails before any response, as an unreachable host does.
        case unreachable
        /// Sends the response and chunks, then stays open until the consumer cancels.
        case stall(LocalModelResponse, [Data])
    }

    private let lock = NSLock()
    private var steps: [URL: [Step]]
    private var recorded: [Request] = []
    private var ended: [URL] = []
    private var credited = 0
    private var delivered = 0

    struct Request: Equatable {
        let url: URL
        let offset: Int64
    }

    init(_ steps: [URL: [Step]]) {
        self.steps = steps
    }

    var requests: [Request] { lock.withLock { recorded } }

    /// URLs whose streams have ended, whether finished by the host or torn down by the consumer.
    var endedStreams: [URL] { lock.withLock { ended } }

    /// Body bytes handed to the consumer, and how many of them it reported as written or skipped.
    var bytesDelivered: Int { lock.withLock { delivered } }
    var bytesCredited: Int { lock.withLock { credited } }

    func fetch(_ url: URL, from offset: Int64) -> LocalModelTransfer {
        let step: Step = lock.withLock {
            recorded.append(Request(url: url, offset: offset))
            guard var queue = steps[url], !queue.isEmpty else { return .unreachable }
            let next = queue.removeFirst()
            steps[url] = queue
            return next
        }
        let events = AsyncThrowingStream<LocalModelTransportEvent, Error> { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.lock.withLock { self.ended.append(url) }
            }
            switch step {
            case .serve(let response, let chunks, let dropsConnection):
                continuation.yield(.response(response))
                for chunk in chunks { deliver(chunk, to: continuation) }
                if dropsConnection {
                    continuation.finish(throwing: URLError(.networkConnectionLost))
                } else {
                    continuation.finish()
                }
            case .unreachable:
                continuation.finish(throwing: URLError(.cannotConnectToHost))
            case .stall(let response, let chunks):
                continuation.yield(.response(response))
                for chunk in chunks { deliver(chunk, to: continuation) }
            }
        }
        return LocalModelTransfer(events: events) { [weak self] count in
            guard let self else { return }
            self.lock.withLock { self.credited += count }
        }
    }

    private func deliver(_ chunk: Data, to continuation: AsyncThrowingStream<LocalModelTransportEvent, Error>.Continuation) {
        lock.withLock { delivered += chunk.count }
        continuation.yield(.data(chunk))
    }
}

final class LocalModelDownloadTests: XCTestCase {
    static let payload = Data((0..<3_000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
    static let primary = URL(string: "https://primary.example/model.gguf")!
    static let mirror = URL(string: "https://mirror.example/model.gguf")!

    static func artifact(sha256: String? = nil) -> LocalModelArtifact {
        LocalModelArtifact(
            fileName: "model.gguf", size: Int64(payload.count),
            sha256: sha256 ?? SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined(),
            sources: [
                LocalModelSource(name: "Primary", url: primary),
                LocalModelSource(name: "Mirror", url: mirror),
            ]
        )
    }

    static func whole() -> LocalModelResponse {
        LocalModelResponse(statusCode: 200, contentRange: nil, contentLength: Int64(payload.count))
    }

    static func page(_ text: String = "<html>Sign in to continue</html>") -> (LocalModelResponse, Data) {
        (LocalModelResponse(statusCode: 200, contentRange: nil, contentLength: nil), Data(text.utf8))
    }

    static func partial(from offset: Int) -> LocalModelResponse {
        LocalModelResponse(
            statusCode: 206, contentRange: "bytes \(offset)-\(payload.count - 1)/\(payload.count)",
            contentLength: Int64(payload.count - offset)
        )
    }

    static func bytes(_ range: Range<Int>) -> Data {
        payload.subdata(in: range)
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalModelDownloadTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func downloader(
        _ transport: ScriptedModelTransport, artifact: LocalModelArtifact = artifact(), capacity: Int64? = nil
    ) -> LocalModelDownloader {
        LocalModelDownloader(
            artifact: artifact, directory: directory, transport: transport, availableCapacity: { _ in capacity },
            retryDelay: .zero
        )
    }

    private func writePartial(_ data: Data, artifact: LocalModelArtifact = artifact()) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: directory.appendingPathComponent(artifact.partialFileName))
    }

    private func run(_ downloader: LocalModelDownloader) async throws -> (URL, [LocalModelDownloader.Event]) {
        let events = EventLog()
        let url = try await downloader.run { events.append($0) }
        return (url, events.all)
    }

    private func installed(_ downloader: LocalModelDownloader) -> Data? {
        try? Data(contentsOf: downloader.modelURL)
    }

    private func partialBytes(_ downloader: LocalModelDownloader) -> Int64? {
        LocalModelDownloader.fileSize(at: downloader.partialURL)
    }

    func testDownloadsChecksAndInstallsTheModel() async throws {
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.whole(), [Self.bytes(0..<1_000), Self.bytes(1_000..<3_000)])],
        ])
        let subject = downloader(transport)
        let (url, events) = try await run(subject)

        XCTAssertEqual(url, subject.modelURL)
        XCTAssertEqual(installed(subject), Self.payload)
        XCTAssertNil(partialBytes(subject))
        XCTAssertEqual(transport.requests, [.init(url: Self.primary, offset: 0)])
        XCTAssertEqual(events.first, .progress(0))
        XCTAssertEqual(events.last, .verifying)
        XCTAssertTrue(events.contains(.progress(3_000)))
        let excluded = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)
    }

    func testResumesAPartialFileWithARangeRequest() async throws {
        try writePartial(Self.bytes(0..<1_200))
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.partial(from: 1_200), [Self.bytes(1_200..<3_000)])],
        ])
        let subject = downloader(transport)
        let (_, events) = try await run(subject)

        XCTAssertEqual(transport.requests, [.init(url: Self.primary, offset: 1_200)])
        XCTAssertEqual(events.first, .progress(1_200))
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testSkipsWhatIsOnDiskWhenTheHostIgnoresTheRange() async throws {
        try writePartial(Self.bytes(0..<1_200))
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.whole(), [Self.bytes(0..<1_000), Self.bytes(1_000..<3_000)])],
        ])
        let subject = downloader(transport)
        let (_, events) = try await run(subject)

        XCTAssertEqual(transport.requests, [.init(url: Self.primary, offset: 1_200)])
        XCTAssertFalse(events.contains(.progress(0)), "The partial file must not be thrown away")
        XCTAssertEqual(installed(subject), Self.payload)
        XCTAssertEqual(transport.bytesCredited, transport.bytesDelivered)
    }

    func testRefusesAPageWithoutTheFileLengthAndKeepsThePartial() async throws {
        try writePartial(Self.bytes(0..<1_200))
        let (response, page) = Self.page()
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(response, [page])],
            Self.mirror: [.serve(Self.partial(from: 1_200), [Self.bytes(1_200..<3_000)])],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        XCTAssertEqual(transport.requests, [
            .init(url: Self.primary, offset: 1_200),
            .init(url: Self.mirror, offset: 1_200),
        ])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testRollsBackAnOversizedBodySentInSeveralChunks() async throws {
        try writePartial(Self.bytes(0..<1_000))
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.partial(from: 1_000), [Self.bytes(1_000..<3_000), Data([0x01])])],
            Self.mirror: [.serve(Self.partial(from: 1_000), [Self.bytes(1_000..<3_000)])],
        ])
        let subject = downloader(transport)
        let (_, events) = try await run(subject)

        // The rejected attempt is undone, so the mirror resumes from the bytes that were already trusted.
        XCTAssertEqual(transport.requests, [
            .init(url: Self.primary, offset: 1_000),
            .init(url: Self.mirror, offset: 1_000),
        ])
        XCTAssertTrue(events.contains(.progress(1_000)))
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testRejectsARangeWhoseLengthDisagreesWithItsHeader() async throws {
        let inconsistent = LocalModelResponse(
            statusCode: 206, contentRange: "bytes 0-2999/3000", contentLength: 500
        )
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(inconsistent, [Self.payload])],
            Self.mirror: [.serve(Self.whole(), [Self.payload])],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        XCTAssertEqual(transport.requests.map(\.url), [Self.primary, Self.mirror])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testGivesUpOnASourceThatOnlyTricklesBytesBetweenDrops() async throws {
        let trickles: [ScriptedModelTransport.Step] = (0..<5).map { index in
            .serve(Self.partial(from: index * 100), [Self.bytes(index * 100..<(index + 1) * 100)], dropsConnection: true)
        }
        let transport = ScriptedModelTransport([
            Self.primary: trickles,
            Self.mirror: [.serve(Self.partial(from: 300), [Self.bytes(300..<3_000)])],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        XCTAssertEqual(transport.requests, [
            .init(url: Self.primary, offset: 0),
            .init(url: Self.primary, offset: 100),
            .init(url: Self.primary, offset: 200),
            .init(url: Self.mirror, offset: 300),
        ])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testFallsBackToTheMirrorAndKeepsTheBytesAlreadyFetched() async throws {
        let transport = ScriptedModelTransport([
            Self.primary: [
                .serve(Self.whole(), [Self.bytes(0..<1_000)], dropsConnection: true),
                .unreachable,
            ],
            Self.mirror: [.serve(Self.partial(from: 1_000), [Self.bytes(1_000..<3_000)])],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        XCTAssertEqual(transport.requests, [
            .init(url: Self.primary, offset: 0),
            .init(url: Self.primary, offset: 1_000),
            .init(url: Self.mirror, offset: 1_000),
        ])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testKeepsUsingASourceWhileEachAttemptMakesProgress() async throws {
        let transport = ScriptedModelTransport([
            Self.primary: [
                .serve(Self.whole(), [Self.bytes(0..<1_000)], dropsConnection: true),
                .serve(Self.partial(from: 1_000), [Self.bytes(1_000..<2_000)], dropsConnection: true),
                .serve(Self.partial(from: 2_000), [Self.bytes(2_000..<3_000)]),
            ],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        XCTAssertEqual(transport.requests.map(\.offset), [0, 1_000, 2_000])
        XCTAssertEqual(Set(transport.requests.map(\.url)), [Self.primary])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testReportsANetworkFailureAndKeepsThePartialWhenEverySourceFails() async throws {
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.whole(), [Self.bytes(0..<1_000)], dropsConnection: true)],
            Self.mirror: [LocalModelResponse(statusCode: 503, contentRange: nil, contentLength: nil)]
                .map { .serve($0, []) },
        ])
        let subject = downloader(transport)
        do {
            _ = try await run(subject)
            XCTFail("Expected the download to fail")
        } catch {
            XCTAssertEqual(error as? LocalModelDownloadFailure, .network)
        }
        XCTAssertEqual(partialBytes(subject), 1_000)
        XCTAssertNil(installed(subject))
        XCTAssertEqual(transport.requests, [
            .init(url: Self.primary, offset: 0),
            .init(url: Self.primary, offset: 1_000),
            .init(url: Self.mirror, offset: 1_000),
        ])
    }

    func testDeletesAFileThatFailsTheChecksum() async throws {
        let transport = ScriptedModelTransport([Self.primary: [.serve(Self.whole(), [Self.payload])]])
        let subject = downloader(transport, artifact: Self.artifact(sha256: String(repeating: "0", count: 64)))
        do {
            _ = try await run(subject)
            XCTFail("Expected the checksum to fail")
        } catch {
            XCTAssertEqual(error as? LocalModelDownloadFailure, .verificationFailed)
        }
        XCTAssertNil(partialBytes(subject))
        XCTAssertNil(installed(subject))
    }

    func testRefusesToStartWithoutEnoughDiskSpace() async throws {
        try writePartial(Self.bytes(0..<1_000))
        let transport = ScriptedModelTransport([:])
        let available: Int64 = 50_000
        let subject = downloader(transport, capacity: available)
        do {
            _ = try await run(subject)
            XCTFail("Expected a disk space failure")
        } catch {
            let needed = 2_000 + LocalModelDownloader.spaceMargin
            XCTAssertEqual(error as? LocalModelDownloadFailure, .notEnoughSpace(shortfall: needed - available))
        }
        XCTAssertEqual(transport.requests, [])
        XCTAssertEqual(partialBytes(subject), 1_000)
    }

    func testRejectsAMismatchedRangeAndAnOversizedBody() async throws {
        try writePartial(Self.bytes(0..<1_000))
        let transport = ScriptedModelTransport([
            Self.primary: [.serve(Self.partial(from: 900), [Self.bytes(900..<3_000)])],
            Self.mirror: [.serve(Self.partial(from: 1_000), [Self.bytes(1_000..<3_000) + Data([0x01])])],
        ])
        let subject = downloader(transport)
        do {
            _ = try await run(subject)
            XCTFail("Expected both sources to be rejected")
        } catch {
            XCTAssertEqual(error as? LocalModelDownloadFailure, .network)
        }
        XCTAssertEqual(try Data(contentsOf: subject.partialURL), Self.bytes(0..<1_000))
    }

    func testTearsDownTheTransferOfARejectedSource() async throws {
        let transport = ScriptedModelTransport([
            Self.primary: [.stall(Self.partial(from: 500), [Self.bytes(500..<3_000)])],
            Self.mirror: [.serve(Self.whole(), [Self.payload])],
        ])
        let subject = downloader(transport)
        _ = try await run(subject)

        // The host keeps sending, so only the consumer can end the first stream.
        XCTAssertEqual(transport.endedStreams.first, Self.primary)
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testFinishesFromACompletePartialWithoutTheNetwork() async throws {
        try writePartial(Self.payload)
        let transport = ScriptedModelTransport([:])
        let subject = downloader(transport)
        let (_, events) = try await run(subject)

        XCTAssertEqual(transport.requests, [])
        XCTAssertEqual(events, [.progress(3_000), .verifying])
        XCTAssertEqual(installed(subject), Self.payload)
    }

    func testParsesContentRange() {
        XCTAssertTrue(LocalModelDownloader.parseContentRange("bytes 400-999/1000")! == (400, 999, 1_000))
        XCTAssertTrue(LocalModelDownloader.parseContentRange("Bytes 0-0/1133080448")! == (0, 0, 1_133_080_448))
        let malformed = [
            "bytes */1000", "bytes 5-4/1000", "bytes 0-1000/1000", "items 0-9/10", "bytes 0-9",
            "bytes -5-9/10", "bytes 5--9/10", "bytes 5-9//10", "bytes +5-9/10", "bytes 5-9/1e3", "bytes  5-9/10",
        ]
        for header in malformed {
            XCTAssertNil(LocalModelDownloader.parseContentRange(header), header)
        }
    }

    func testFlowGatePausesAboveTheHighWaterMarkAndResumesBelowTheLowOne() {
        let log = GateLog()
        let gate = LocalModelFlowGate(
            highWater: 100, lowWater: 40, pause: { log.record("pause") }, resume: { log.record("resume") }
        )
        gate.received(60)
        XCTAssertEqual(log.entries, [])
        gate.received(60)
        gate.received(60)
        XCTAssertEqual(log.entries, ["pause"])
        gate.consumed(100)
        XCTAssertEqual(log.entries, ["pause"])
        gate.consumed(50)
        XCTAssertEqual(log.entries, ["pause", "resume"])
        gate.consumed(500)
        gate.received(99)
        XCTAssertEqual(log.entries, ["pause", "resume"])
    }

    func testPinsTheOfficialHyMT2BuildOnBothHosts() {
        let artifact = LocalModelArtifact.hyMT2
        XCTAssertEqual(artifact.size, 1_133_080_448)
        XCTAssertEqual(artifact.sha256, "dc5f44fcf1fa496ee7ad725982c0c8c553a4de00259b53af84c4b89fb0c06699")
        XCTAssertEqual(artifact.sources.map(\.url.host), ["huggingface.co", "www.modelscope.cn"])
        XCTAssertTrue(artifact.sources.allSatisfy { $0.url.scheme == "https" && $0.url.lastPathComponent == artifact.fileName })
    }
}

private final class GateLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    func record(_ entry: String) {
        lock.withLock { recorded.append(entry) }
    }

    var entries: [String] { lock.withLock { recorded } }
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [LocalModelDownloader.Event] = []

    func append(_ event: LocalModelDownloader.Event) {
        lock.withLock { events.append(event) }
    }

    var all: [LocalModelDownloader.Event] { lock.withLock { events } }
}

@MainActor
private final class Counter {
    var value = 0
}

@MainActor
final class LocalModelLibraryTests: XCTestCase {
    private var directory: URL!
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalModelLibraryTests-\(UUID().uuidString)", isDirectory: true)
        suite = "LocalModelLibraryTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suite)
    }

    private func library(_ transport: ScriptedModelTransport) -> LocalModelLibrary {
        LocalModelLibrary(
            artifact: LocalModelDownloadTests.artifact(), directory: directory, defaults: defaults,
            transport: transport, availableCapacity: { _ in nil }
        )
    }

    func testDownloadInstallsTheModelAndPointsTheLocalEngineAtIt() async throws {
        let transport = ScriptedModelTransport([
            LocalModelDownloadTests.primary: [
                .serve(LocalModelDownloadTests.whole(), [LocalModelDownloadTests.payload]),
            ],
        ])
        let subject = library(transport)
        let changes = Counter()
        subject.onSettingsChange = { changes.value += 1 }
        XCTAssertEqual(subject.phase, .absent(partialBytes: 0))

        subject.download()
        XCTAssertTrue(subject.isBusy)
        await subject.waitForDownload()

        XCTAssertEqual(subject.phase, .installed)
        XCTAssertEqual(LocalTranslationSettings.load(defaults: defaults).modelPath, subject.modelURL.path)
        XCTAssertEqual(changes.value, 1)
        XCTAssertEqual(subject.modelPathChange, .init(serial: 1, path: subject.modelURL.path, replacing: nil))
        XCTAssertEqual(try Data(contentsOf: subject.modelURL), LocalModelDownloadTests.payload)

        subject.delete()
        XCTAssertEqual(subject.phase, .absent(partialBytes: 0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: subject.modelURL.path))
        XCTAssertNil(LocalTranslationSettings.load(defaults: defaults).modelPath)
        XCTAssertEqual(changes.value, 2)
        XCTAssertEqual(subject.modelPathChange, .init(serial: 2, path: nil, replacing: subject.modelURL.path))
    }

    func testADeletionThatFailsKeepsTheModelSelected() async throws {
        let transport = ScriptedModelTransport([
            LocalModelDownloadTests.primary: [
                .serve(LocalModelDownloadTests.whole(), [LocalModelDownloadTests.payload]),
            ],
        ])
        let subject = library(transport)
        subject.download()
        await subject.waitForDownload()
        XCTAssertEqual(subject.phase, .installed)

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        subject.delete()

        XCTAssertEqual(subject.phase, .installed)
        XCTAssertEqual(LocalTranslationSettings.load(defaults: defaults).modelPath, subject.modelURL.path)
        XCTAssertEqual(subject.modelPathChange?.serial, 1)
    }

    func testCancelKeepsThePartialSoTheDownloadCanResume() async throws {
        let transport = ScriptedModelTransport([
            LocalModelDownloadTests.primary: [
                .stall(LocalModelDownloadTests.whole(), [LocalModelDownloadTests.bytes(0..<1_000)]),
                .serve(LocalModelDownloadTests.partial(from: 1_000), [LocalModelDownloadTests.bytes(1_000..<3_000)]),
            ],
        ])
        let subject = library(transport)
        let partial = directory.appendingPathComponent(LocalModelDownloadTests.artifact().partialFileName)

        subject.download()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while LocalModelDownloader.fileSize(at: partial) != 1_000 {
            XCTAssertLessThan(ContinuousClock.now, deadline, "The first bytes never reached the disk")
            guard ContinuousClock.now < deadline else { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        subject.cancel()
        await subject.waitForDownload()
        XCTAssertEqual(subject.phase, .absent(partialBytes: 1_000))
        XCTAssertNil(LocalTranslationSettings.load(defaults: defaults).modelPath)

        subject.download()
        await subject.waitForDownload()
        XCTAssertEqual(subject.phase, .installed)
        XCTAssertEqual(transport.requests.map(\.offset), [0, 1_000])
    }

    func testFailureKeepsItsReasonAcrossRefreshUntilTheNextAttempt() async throws {
        let transport = ScriptedModelTransport([
            LocalModelDownloadTests.primary: [
                .serve(LocalModelDownloadTests.whole(), [LocalModelDownloadTests.bytes(0..<500)], dropsConnection: true),
            ],
        ])
        let subject = library(transport)
        subject.download()
        await subject.waitForDownload()
        XCTAssertEqual(subject.phase, .failed(.network, partialBytes: 500))

        subject.refresh()
        XCTAssertEqual(subject.phase, .failed(.network, partialBytes: 500))
        XCTAssertEqual(subject.storedBytes, 500)

        subject.delete()
        XCTAssertEqual(subject.phase, .absent(partialBytes: 0))
    }

    func testDeleteLeavesAModelChosenElsewhereSelected() async throws {
        let transport = ScriptedModelTransport([
            LocalModelDownloadTests.primary: [
                .serve(LocalModelDownloadTests.whole(), [LocalModelDownloadTests.payload]),
            ],
        ])
        let subject = library(transport)
        subject.download()
        await subject.waitForDownload()
        let chosen = LocalTranslationSettings(modelPath: "/Models/chosen.gguf", serverPath: nil)
        chosen.save(defaults: defaults)

        subject.delete()
        XCTAssertEqual(LocalTranslationSettings.load(defaults: defaults), chosen)
        XCTAssertEqual(subject.modelPathChange?.serial, 1, "Leaving another file selected is not a change")
    }

    func testAFileOfTheWrongSizeDoesNotCountAsInstalled() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 10).write(to: directory.appendingPathComponent("model.gguf"))
        let subject = library(ScriptedModelTransport([:]))
        XCTAssertEqual(subject.phase, .absent(partialBytes: 0))

        try LocalModelDownloadTests.payload.write(to: subject.modelURL)
        subject.refresh()
        XCTAssertEqual(subject.phase, .installed)
    }

    func testDemoLibraryNeverTouchesTheDisk() {
        let demo = LocalModelLibrary.demo(.downloading(receivedBytes: 42))
        demo.download()
        demo.delete()
        demo.refresh()
        XCTAssertEqual(demo.phase, .downloading(receivedBytes: 42))
    }
}
