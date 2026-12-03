import XCTest
@testable import GlossPop

final class LanguageAvailabilityCheckTests: XCTestCase {
    private static let translationFailed = InstantSentenceTranslationResult.unavailable(
        .translationFailed, sourceCode: "en", targetCode: "de"
    )

    func testExpectedBehaviourInstalledPairNeedsNoRecheck() async throws {
        try await assertSettles(.installed, statuses: [.installed], sleeps: [])
    }

    func testExpectedBehaviourUnsupportedPairNeedsNoRecheck() async throws {
        try await assertSettles(.unsupported, statuses: [.unsupported], sleeps: [])
    }

    func testExpectedBehaviourUnknownStatusNeedsNoRecheck() async throws {
        try await assertSettles(.unknown, statuses: [.unknown], sleeps: [])
    }

    func testExpectedBehaviourPairFoundOnRecheckIsInstalled() async throws {
        try await assertSettles(.installed, statuses: [.notInstalled, .installed], sleeps: [.milliseconds(200)])
    }

    func testExpectedBehaviourPairStillMissingAfterThreeRechecksIsNotInstalled() async throws {
        try await assertSettles(
            .notInstalled, statuses: Array(repeating: .notInstalled, count: 4),
            sleeps: Array(repeating: .milliseconds(200), count: 3)
        )
    }

    func testExpectedBehaviourUnsupportedRecheckStopsFurtherQueries() async throws {
        try await assertSettles(.unsupported, statuses: [.notInstalled, .unsupported], sleeps: [.milliseconds(200)])
    }

    func testExpectedBehaviourAlreadyCancelledCheckSkipsQueryAndWait() async {
        await assertCancelledSettle(statuses: [.installed], cancelOn: nil, queries: 0, sleeps: [])
    }

    func testExpectedBehaviourCancellationDuringFirstQueryDiscardsUnsupportedStatus() async {
        await assertCancelledSettle(statuses: [.unsupported], cancelOn: .unsupported, queries: 1, sleeps: [])
    }

    func testExpectedBehaviourCancellationDuringRecheckDiscardsInstalledStatus() async {
        await assertCancelledSettle(
            statuses: [.notInstalled, .installed], cancelOn: .installed, queries: 2, sleeps: [.milliseconds(200)]
        )
    }

    func testExpectedBehaviourCancellationDuringWaitStopsFurtherQueries() async {
        let script = ScriptedAvailability([.notInstalled, .installed])
        let (wait, releaseWait) = AsyncStream<Void>.makeStream()
        let waiting = XCTestExpectation(description: "Recheck wait started")
        let finished = XCTestExpectation(description: "Availability check finished")
        let task = Task {
            defer { finished.fulfill() }
            do {
                _ = try await LanguageAvailabilityCheck.settle(
                    query: { await script.query() },
                    sleep: { interval in
                        await script.recordSleep(interval)
                        waiting.fulfill()
                        var iterator = wait.makeAsyncIterator()
                        _ = await iterator.next()
                    }
                )
                XCTFail("The cancelled check returned a status")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
        defer {
            task.cancel()
            releaseWait.finish()
        }
        guard await XCTWaiter.fulfillment(of: [waiting], timeout: 1) == .completed else {
            XCTFail("The recheck wait did not start")
            return
        }
        task.cancel()
        let completion = await XCTWaiter.fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(completion, .completed)
        let queryCount = await script.queryCount
        let sleeps = await script.sleeps
        XCTAssertEqual(queryCount, 1)
        XCTAssertEqual(sleeps, [.milliseconds(200)])
    }

    func testExpectedBehaviourFailedTranslationWithInstalledPairDoesNotRetry() async {
        await assertRecovery(Self.translationFailed, statuses: [.installed], sleeps: [], retries: 0)
    }

    func testExpectedBehaviourFailedTranslationWithUnsupportedPairReportsUnsupported() async {
        await assertRecovery(
            .unavailable(.unsupportedPair, sourceCode: "en", targetCode: "de"),
            statuses: [.unsupported], sleeps: [], retries: 0
        )
    }

    func testExpectedBehaviourFailedTranslationWithUnknownStatusDoesNotRetry() async {
        await assertRecovery(Self.translationFailed, statuses: [.unknown], sleeps: [], retries: 0)
    }

    func testExpectedBehaviourFailedTranslationWithPersistentlyMissingPackReportsNotDownloaded() async {
        await assertRecovery(
            .unavailable(.languageNotDownloaded, sourceCode: "en", targetCode: "de"),
            statuses: Array(repeating: .notInstalled, count: 4),
            sleeps: Array(repeating: .milliseconds(200), count: 3), retries: 0
        )
    }

    func testExpectedBehaviourFailedTranslationRetriesWhenPackReappears() async {
        await assertRecovery(
            .translated(InstantSentenceTranslation(text: "Hallo", sourceCode: "en", targetCode: "de")),
            statuses: [.notInstalled, .installed], sleeps: [.milliseconds(200)], retries: 1
        )
    }

    func testExpectedBehaviourFailedTranslationStopsWhenRetryThrows() async {
        await assertRecovery(
            Self.translationFailed, statuses: [.notInstalled, .installed],
            sleeps: [.milliseconds(200)], retries: 1, retryFails: true
        )
    }

    func testExpectedBehaviourFailedTranslationStopsWhenRecheckReportsUnsupported() async {
        await assertRecovery(
            .unavailable(.unsupportedPair, sourceCode: "en", targetCode: "de"),
            statuses: [.notInstalled, .unsupported], sleeps: [.milliseconds(200)], retries: 0
        )
    }

    func testExpectedBehaviourCancellationDuringRecoveryWaitStopsFurtherQueriesAndRetry() async {
        let script = ScriptedAvailability([.notInstalled, .installed])
        let (wait, releaseWait) = AsyncStream<Void>.makeStream()
        let waiting = XCTestExpectation(description: "Recheck wait started")
        let finished = XCTestExpectation(description: "Translation recovery finished")
        let task = Task {
            defer { finished.fulfill() }
            return await LanguageAvailabilityCheck.recoverTranslationFailure(
                sourceCode: "en", targetCode: "de",
                query: { await script.query() },
                sleep: { interval in
                    await script.recordSleep(interval)
                    waiting.fulfill()
                    var iterator = wait.makeAsyncIterator()
                    _ = await iterator.next()
                },
                retry: { try await script.retry() }
            )
        }
        defer {
            task.cancel()
            releaseWait.finish()
        }
        guard await XCTWaiter.fulfillment(of: [waiting], timeout: 1) == .completed else {
            XCTFail("The recheck wait did not start")
            return
        }
        task.cancel()
        guard await XCTWaiter.fulfillment(of: [finished], timeout: 1) == .completed else {
            XCTFail("The cancelled recovery did not finish")
            return
        }
        let result = await task.value
        XCTAssertEqual(result, Self.translationFailed)
        await assertScript(script, queries: 1, sleeps: [.milliseconds(200)], retries: 0)
    }

    func testExpectedBehaviourCancellationWhenPackReappearsPreventsRetry() async {
        let script = ScriptedAvailability([.notInstalled, .installed])
        let task = Task {
            await LanguageAvailabilityCheck.recoverTranslationFailure(
                sourceCode: "en", targetCode: "de",
                query: {
                    let status = await script.query()
                    if status == .installed {
                        withUnsafeCurrentTask { task -> Void in task?.cancel() }
                    }
                    return status
                },
                sleep: { await script.recordSleep($0) },
                retry: { try await script.retry() }
            )
        }
        let result = await task.value
        XCTAssertEqual(result, Self.translationFailed)
        await assertScript(script, queries: 2, sleeps: [.milliseconds(200)], retries: 0)
    }

    private func assertSettles(
        _ expected: LanguageAvailabilityCheck.Status, statuses: [LanguageAvailabilityCheck.Status], sleeps: [Duration],
        file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let script = ScriptedAvailability(statuses)
        let result = try await LanguageAvailabilityCheck.settle(
            query: { await script.query() }, sleep: { await script.recordSleep($0) }
        )
        let queryCount = await script.queryCount
        let recordedSleeps = await script.sleeps
        XCTAssertEqual(result, expected, file: file, line: line)
        XCTAssertEqual(queryCount, statuses.count, file: file, line: line)
        XCTAssertEqual(recordedSleeps, sleeps, file: file, line: line)
    }

    private func assertCancelledSettle(
        statuses: [LanguageAvailabilityCheck.Status], cancelOn cancellationStatus: LanguageAvailabilityCheck.Status?,
        queries: Int, sleeps: [Duration], file: StaticString = #filePath, line: UInt = #line
    ) async {
        let script = ScriptedAvailability(statuses)
        let task = Task {
            if cancellationStatus == nil {
                withUnsafeCurrentTask { task -> Void in task?.cancel() }
            }
            return try await LanguageAvailabilityCheck.settle(
                query: {
                    let status = await script.query()
                    if status == cancellationStatus {
                        withUnsafeCurrentTask { task -> Void in task?.cancel() }
                    }
                    return status
                },
                sleep: { await script.recordSleep($0) }
            )
        }
        do {
            _ = try await task.value
            XCTFail("The cancelled check returned a status", file: file, line: line)
        } catch {
            XCTAssertTrue(error is CancellationError, file: file, line: line)
        }
        await assertScript(script, queries: queries, sleeps: sleeps, retries: 0, file: file, line: line)
    }

    private func assertRecovery(
        _ expected: InstantSentenceTranslationResult, statuses: [LanguageAvailabilityCheck.Status], sleeps: [Duration],
        retries: Int, retryFails: Bool = false, file: StaticString = #filePath, line: UInt = #line
    ) async {
        let script = ScriptedAvailability(statuses, retryFails: retryFails)
        let result = await LanguageAvailabilityCheck.recoverTranslationFailure(
            sourceCode: "en", targetCode: "de",
            query: { await script.query() }, sleep: { await script.recordSleep($0) }, retry: { try await script.retry() }
        )
        XCTAssertEqual(result, expected, file: file, line: line)
        await assertScript(script, queries: statuses.count, sleeps: sleeps, retries: retries, file: file, line: line)
    }

    private func assertScript(
        _ script: ScriptedAvailability, queries: Int, sleeps: [Duration], retries: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let queryCount = await script.queryCount
        let recordedSleeps = await script.sleeps
        let retryCount = await script.retryCount
        XCTAssertEqual(queryCount, queries, file: file, line: line)
        XCTAssertEqual(recordedSleeps, sleeps, file: file, line: line)
        XCTAssertEqual(retryCount, retries, file: file, line: line)
    }
}

private actor ScriptedAvailability {
    private enum RetryError: Error {
        case failed
    }

    private let statuses: [LanguageAvailabilityCheck.Status]
    private let retryFails: Bool
    private(set) var queryCount = 0
    private(set) var sleeps: [Duration] = []
    private(set) var retryCount = 0

    init(_ statuses: [LanguageAvailabilityCheck.Status], retryFails: Bool = false) {
        self.statuses = statuses
        self.retryFails = retryFails
    }

    func query() -> LanguageAvailabilityCheck.Status {
        defer { queryCount += 1 }
        return statuses.indices.contains(queryCount) ? statuses[queryCount] : .unknown
    }

    func recordSleep(_ interval: Duration) {
        sleeps.append(interval)
    }

    func retry() throws -> InstantSentenceTranslationResult {
        retryCount += 1
        if retryFails { throw RetryError.failed }
        return .translated(InstantSentenceTranslation(text: "Hallo", sourceCode: "en", targetCode: "de"))
    }
}
