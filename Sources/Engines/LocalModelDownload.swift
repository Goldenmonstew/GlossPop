import CryptoKit
import Darwin
import Foundation

struct LocalModelSource: Equatable, Sendable {
    let name: String
    let url: URL
}

struct LocalModelArtifact: Equatable, Sendable {
    let fileName: String
    let size: Int64
    let sha256: String
    let sources: [LocalModelSource]

    var partialFileName: String { fileName + ".part" }

    // Tencent's Q4_K_M build of Hy-MT2 1.8B (Apache-2.0). Both hosts serve the same file, pinned to
    // one revision each, so an upstream change cannot replace what the checksum describes.
    static let hyMT2 = LocalModelArtifact(
        fileName: "Hy-MT2-1.8B-Q4_K_M.gguf",
        size: 1_133_080_448,
        sha256: "dc5f44fcf1fa496ee7ad725982c0c8c553a4de00259b53af84c4b89fb0c06699",
        sources: [
            LocalModelSource(
                name: "Hugging Face",
                url: URL(string: "https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF/resolve/6c541cd9ceb0f6ae60efb2c29fb597a498203db1/Hy-MT2-1.8B-Q4_K_M.gguf")!
            ),
            LocalModelSource(
                name: "ModelScope",
                url: URL(string: "https://www.modelscope.cn/models/Tencent-Hunyuan/Hy-MT2-1.8B-GGUF/resolve/d5487967c19f2d413eef512270c687edd6164892/Hy-MT2-1.8B-Q4_K_M.gguf")!
            ),
        ]
    )
}

enum LocalModelDownloadFailure: Error, Equatable, Sendable {
    /// The bytes that must be freed before the download can finish.
    case notEnoughSpace(shortfall: Int64)
    /// Every source failed to deliver the rest of the file.
    case network
    /// The finished file did not match the pinned checksum and was deleted.
    case verificationFailed
    case storage
}

struct LocalModelResponse: Equatable, Sendable {
    let statusCode: Int
    let contentRange: String?
    let contentLength: Int64?
}

enum LocalModelTransportEvent: Equatable, Sendable {
    case response(LocalModelResponse)
    case data(Data)
}

/// One request's events, and the way to tell the transport how many delivered bytes have been written.
struct LocalModelTransfer: Sendable {
    let events: AsyncThrowingStream<LocalModelTransportEvent, Error>
    let consumed: @Sendable (Int) -> Void
}

protocol LocalModelTransport: Sendable {
    /// Streams the file from `offset` (a range request when it is not zero): one response, then the body.
    func fetch(_ url: URL, from offset: Int64) -> LocalModelTransfer
}

/// Pauses a transfer while too many received bytes wait to be written, so a slow disk cannot fill memory.
final class LocalModelFlowGate: @unchecked Sendable {
    private let lock = NSLock()
    private let highWater: Int
    private let lowWater: Int
    private let pause: @Sendable () -> Void
    private let resume: @Sendable () -> Void
    private var buffered = 0
    private var paused = false

    init(
        highWater: Int = 16 << 20, lowWater: Int = 4 << 20,
        pause: @escaping @Sendable () -> Void, resume: @escaping @Sendable () -> Void
    ) {
        self.highWater = highWater
        self.lowWater = lowWater
        self.pause = pause
        self.resume = resume
    }

    // Both run under the lock, so a pause can never land after the resume that should follow it.
    func received(_ count: Int) {
        lock.withLock {
            buffered += count
            if !paused, buffered >= highWater {
                paused = true
                pause()
            }
        }
    }

    func consumed(_ count: Int) {
        lock.withLock {
            buffered = max(0, buffered - count)
            if paused, buffered <= lowWater {
                paused = false
                resume()
            }
        }
    }
}

struct URLSessionLocalModelTransport: LocalModelTransport {
    private final class TaskReference: @unchecked Sendable {
        // Set once, before the task starts, so every later reader sees it.
        var task: URLSessionDataTask?
    }

    private final class Receiver: NSObject, URLSessionDataDelegate, Sendable {
        let continuation: AsyncThrowingStream<LocalModelTransportEvent, Error>.Continuation
        let range: String?
        let gate: LocalModelFlowGate

        init(
            continuation: AsyncThrowingStream<LocalModelTransportEvent, Error>.Continuation, range: String?,
            gate: LocalModelFlowGate
        ) {
            self.continuation = continuation
            self.range = range
            self.gate = gate
        }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            // Both hosts redirect to their CDNs; the range must survive, and the scheme must stay HTTPS.
            guard request.url?.scheme?.lowercased() == "https" else {
                completionHandler(nil)
                return
            }
            var redirected = request
            redirected.setValue(range, forHTTPHeaderField: "Range")
            redirected.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            completionHandler(redirected)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            let http = response as? HTTPURLResponse
            continuation.yield(.response(LocalModelResponse(
                statusCode: http?.statusCode ?? 0,
                contentRange: http?.value(forHTTPHeaderField: "Content-Range"),
                contentLength: response.expectedContentLength >= 0 ? response.expectedContentLength : nil
            )))
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            continuation.yield(.data(data))
            gate.received(data.count)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            if let error {
                continuation.finish(throwing: error)
            } else {
                continuation.finish()
            }
            session.finishTasksAndInvalidate()
        }
    }

    /// The longest silence before a source counts as stalled and the next one is tried.
    var idleTimeout: TimeInterval = 20

    func fetch(_ url: URL, from offset: Int64) -> LocalModelTransfer {
        let reference = TaskReference()
        let gate = LocalModelFlowGate(pause: { reference.task?.suspend() }, resume: { reference.task?.resume() })
        let events = AsyncThrowingStream<LocalModelTransportEvent, Error> { continuation in
            let range = offset > 0 ? "bytes=\(offset)-" : nil
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: idleTimeout)
            request.setValue(range, forHTTPHeaderField: "Range")
            request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = idleTimeout
            configuration.waitsForConnectivity = false
            let session = URLSession(
                configuration: configuration,
                delegate: Receiver(continuation: continuation, range: range, gate: gate), delegateQueue: nil
            )
            let task = session.dataTask(with: request)
            reference.task = task
            // Cancelling also ends a task that the gate has paused.
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
        return LocalModelTransfer(events: events, consumed: { gate.consumed($0) })
    }
}

/// Downloads one model file into `directory`, resuming a partial file, falling back across sources and
/// verifying the checksum before the file takes its final name.
struct LocalModelDownloader: Sendable {
    enum Event: Equatable, Sendable {
        case progress(Int64)
        case verifying
    }

    private enum SourceProblem: Error {
        case unexpectedResponse
        case oversizedBody
    }

    /// Space left free on the volume beyond the model itself.
    static let spaceMargin: Int64 = 100_000_000
    static let progressStep: Int64 = 4 << 20
    /// An attempt that adds less than this counts as weak; a source gets three weak attempts in a row.
    static let healthyAttemptBytes: Int64 = 16 << 20
    static let weakAttemptLimit = 3

    let artifact: LocalModelArtifact
    let directory: URL
    let transport: any LocalModelTransport
    let availableCapacity: @Sendable (URL) -> Int64?
    var retryDelay: Duration = .seconds(1)

    var modelURL: URL { directory.appendingPathComponent(artifact.fileName) }
    var partialURL: URL { directory.appendingPathComponent(artifact.partialFileName) }

    static func volumeCapacity(at url: URL) -> Int64? {
        try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    static func fileSize(at url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber else { return nil }
        return size.int64Value
    }

    func run(report: @escaping @Sendable (Event) -> Void) async throws -> URL {
        try prepareDirectory()
        var offset = Self.fileSize(at: partialURL) ?? 0
        if offset > artifact.size {
            try remove(partialURL)
            offset = 0
        }
        try checkSpace(remaining: artifact.size - offset)
        report(.progress(offset))
        if offset < artifact.size {
            try await download(from: offset, report: report)
        }
        try Task.checkCancellation()

        report(.verifying)
        guard try Self.sha256(of: partialURL) == artifact.sha256 else {
            try? FileManager.default.removeItem(at: partialURL)
            throw LocalModelDownloadFailure.verificationFailed
        }
        // rename(2) replaces any stale copy atomically.
        guard rename(partialURL.path, modelURL.path) == 0 else { throw LocalModelDownloadFailure.storage }
        return modelURL
    }

    private func download(from start: Int64, report: @escaping @Sendable (Event) -> Void) async throws {
        var offset = start
        for source in artifact.sources {
            // A source keeps its turn while attempts add bytes, so a dropped connection resumes, but a host
            // that only trickles bytes between drops gives way to the next one.
            var weakAttempts = 0
            attempts: while true {
                let before = offset
                do {
                    offset = try await fetch(source, from: offset, report: report)
                } catch let failure as LocalModelDownloadFailure {
                    throw failure
                } catch is SourceProblem {
                    // The attempt's bytes were discarded, and this host is not asked again.
                    offset = before
                    report(.progress(offset))
                    break attempts
                } catch {
                    try Task.checkCancellation()
                    offset = Self.fileSize(at: partialURL) ?? 0
                    report(.progress(offset))
                }
                if offset == artifact.size { return }
                let gained = offset - before
                guard gained > 0 else { break attempts }
                weakAttempts = gained < Self.healthyAttemptBytes ? weakAttempts + 1 : 0
                if weakAttempts >= Self.weakAttemptLimit { break attempts }
                try await Task.sleep(for: retryDelay)
            }
        }
        throw LocalModelDownloadFailure.network
    }

    private func fetch(
        _ source: LocalModelSource, from offset: Int64, report: @escaping @Sendable (Event) -> Void
    ) async throws -> Int64 {
        let handle = try openPartial()
        defer { try? handle.close() }
        let transfer = transport.fetch(source.url, from: offset)
        var written = offset
        var reported = offset
        // Bytes of a whole-file response that are already on disk, and where this response must stop.
        var skip: Int64 = 0
        var limit: Int64?
        do {
            for try await event in transfer.events {
                switch event {
                case .response(let response):
                    guard limit == nil else { throw SourceProblem.unexpectedResponse }
                    let body = try begin(response, requestedOffset: offset)
                    skip = body.skip
                    limit = body.limit
                    try storage { try handle.truncate(atOffset: UInt64(offset)) }
                case .data(let data):
                    defer { transfer.consumed(data.count) }
                    guard let limit else { throw SourceProblem.unexpectedResponse }
                    var chunk = data
                    if skip > 0 {
                        let skipped = Int(min(Int64(chunk.count), skip))
                        skip -= Int64(skipped)
                        chunk = chunk.dropFirst(skipped)
                    }
                    guard !chunk.isEmpty else { continue }
                    guard Int64(chunk.count) <= limit - written else { throw SourceProblem.oversizedBody }
                    try write(chunk, to: handle, remaining: artifact.size - written)
                    written += Int64(chunk.count)
                    if written - reported >= Self.progressStep || written == artifact.size {
                        report(.progress(written))
                        reported = written
                    }
                }
            }
        } catch let problem as SourceProblem {
            // A host that breaks the protocol cannot be trusted for any byte of this attempt.
            try storage { try handle.truncate(atOffset: UInt64(offset)) }
            throw problem
        }
        // A cancelled consumer ends the stream quietly, so it must not read as a short response.
        try Task.checkCancellation()
        if written != reported { report(.progress(written)) }
        return written
    }

    /// Checks a response against the request and returns what to skip and where the body must end.
    private func begin(_ response: LocalModelResponse, requestedOffset offset: Int64) throws -> (skip: Int64, limit: Int64) {
        switch response.statusCode {
        case 206:
            guard let range = response.contentRange.flatMap(Self.parseContentRange),
                  range.start == offset, range.total == artifact.size,
                  response.contentLength.map({ $0 == range.end - range.start + 1 }) ?? true else {
                throw SourceProblem.unexpectedResponse
            }
            return (0, range.end + 1)
        case 200:
            // Without the file's exact length the body could be anything, such as a proxy's error page.
            guard response.contentLength == artifact.size else { throw SourceProblem.unexpectedResponse }
            // The host ignored the range and sends the whole file, so skip what is already on disk.
            return (offset, artifact.size)
        default:
            throw SourceProblem.unexpectedResponse
        }
    }

    static func parseContentRange(_ header: String) -> (start: Int64, end: Int64, total: Int64)? {
        func number(_ text: Substring) -> Int64? {
            guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int64(text)
        }
        let parts = header.trimmingCharacters(in: .whitespaces)
            .split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].lowercased() == "bytes" else { return nil }
        let rangeAndTotal = parts[1].split(separator: "/", omittingEmptySubsequences: false)
        guard rangeAndTotal.count == 2 else { return nil }
        let bounds = rangeAndTotal[0].split(separator: "-", omittingEmptySubsequences: false)
        guard bounds.count == 2, let start = number(bounds[0]), let end = number(bounds[1]),
              let total = number(rangeAndTotal[1]), start <= end, end < total else { return nil }
        return (start, end, total)
    }

    static func sha256(of url: URL) throws -> String {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw LocalModelDownloadFailure.storage
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var finished = false
        while !finished {
            try Task.checkCancellation()
            try autoreleasepool {
                let chunk: Data
                do {
                    chunk = try handle.read(upToCount: 8 << 20) ?? Data()
                } catch {
                    throw LocalModelDownloadFailure.storage
                }
                if chunk.isEmpty {
                    finished = true
                } else {
                    hasher.update(data: chunk)
                }
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func prepareDirectory() throws {
        try storage {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        // The model can be downloaded again, so it need not fill backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = directory
        try? folder.setResourceValues(values)
    }

    private func checkSpace(remaining: Int64) throws {
        guard let available = availableCapacity(directory) else { return }
        let needed = remaining + Self.spaceMargin
        if available < needed { throw LocalModelDownloadFailure.notEnoughSpace(shortfall: needed - available) }
    }

    private func openPartial() throws -> FileHandle {
        if Self.fileSize(at: partialURL) == nil {
            guard FileManager.default.createFile(atPath: partialURL.path, contents: nil) else {
                throw LocalModelDownloadFailure.storage
            }
        }
        return try storage { try FileHandle(forWritingTo: partialURL) }
    }

    private func write(_ data: Data, to handle: FileHandle, remaining: Int64) throws {
        do {
            try autoreleasepool { try handle.write(contentsOf: data) }
        } catch {
            let error = error as NSError
            let outOfSpace = (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError)
                || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC))
            guard outOfSpace else { throw LocalModelDownloadFailure.storage }
            let available = availableCapacity(directory) ?? 0
            throw LocalModelDownloadFailure.notEnoughSpace(shortfall: max(remaining + Self.spaceMargin - available, 1))
        }
    }

    private func remove(_ url: URL) throws {
        try storage { try FileManager.default.removeItem(at: url) }
    }

    private func storage<T>(_ operation: () throws -> T) throws -> T {
        do {
            return try operation()
        } catch {
            throw LocalModelDownloadFailure.storage
        }
    }
}
