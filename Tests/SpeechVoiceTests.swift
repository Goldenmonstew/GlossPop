import os
import XCTest
@testable import GlossPop

@MainActor
final class SpeechVoiceTests: XCTestCase {
    private struct ReadCounts: Sendable {
        var inFlight = 0
        var peakInFlight = 0
        var timeouts = 0
        var readsInTasks = 0
    }

    func testExpectedBehaviourConcurrentVoiceReadsRunSeriallyOutsideSwiftTasks() async {
        let callCount = 4 * ProcessInfo.processInfo.activeProcessorCount
        let expected = [SpeechVoice(identifier: "com.apple.voice.compact.en-GB.Daniel", language: "en-GB",
                                    name: "Daniel", quality: .standard, isSystemDefault: true,
                                    isNovelty: false, isPersonal: false)]
        let counts = OSAllocatedUnfairLock(initialState: ReadCounts())
        let readDeadline = DispatchTime.now() + 20
        let read: @Sendable () -> [SpeechVoice] = {
            let inTask = withUnsafeCurrentTask { $0 != nil }
            counts.withLock {
                $0.inFlight += 1
                $0.peakInFlight = max($0.peakInFlight, $0.inFlight)
                if inTask { $0.readsInTasks += 1 }
            }
            let semaphore = DispatchSemaphore(value: 0)
            Task { _ = semaphore.signal() }
            // Bound the whole batch even if consecutive reads exhaust their individual waits.
            let timedOut = semaphore.wait(timeout: min(.now() + 5, readDeadline)) == .timedOut
            counts.withLock {
                if timedOut { $0.timeouts += 1 }
                $0.inFlight -= 1
            }
            return expected
        }

        let finished = XCTestExpectation(description: "All voice loads returned")
        let batch = Task.detached(priority: .utility) {
            let matchingLists = await withTaskGroup(of: [SpeechVoice].self) { group in
                for _ in 0..<callCount {
                    group.addTask { await SpeechVoice.loadInstalled(read: read) }
                }
                var matchingLists = 0
                for await list in group {
                    if list == expected { matchingLists += 1 }
                }
                return matchingLists
            }
            finished.fulfill()
            return matchingLists
        }
        guard await XCTWaiter.fulfillment(of: [finished], timeout: 24) == .completed else {
            batch.cancel()
            return XCTFail("The voice loads did not all return")
        }

        let matchingLists = await batch.value
        let observed = counts.withLock { $0 }
        XCTAssertEqual(matchingLists, callCount)
        XCTAssertEqual(observed.inFlight, 0)
        XCTAssertEqual(observed.peakInFlight, 1)
        XCTAssertEqual(observed.timeouts, 0)
        XCTAssertEqual(observed.readsInTasks, 0)
    }
}
