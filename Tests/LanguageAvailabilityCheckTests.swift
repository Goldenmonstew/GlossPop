import XCTest
@testable import GlossPop

final class LanguageAvailabilityCheckTests: XCTestCase {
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
}

private actor ScriptedAvailability {
    private let statuses: [LanguageAvailabilityCheck.Status]
    private(set) var queryCount = 0
    private(set) var sleeps: [Duration] = []

    init(_ statuses: [LanguageAvailabilityCheck.Status]) {
        self.statuses = statuses
    }

    func query() -> LanguageAvailabilityCheck.Status {
        defer { queryCount += 1 }
        return statuses.indices.contains(queryCount) ? statuses[queryCount] : .unknown
    }

    func recordSleep(_ interval: Duration) {
        sleeps.append(interval)
    }
}
