import XCTest
@testable import GlossPop

final class StreamingRefreshPacerTests: XCTestCase {
    func testExpectedBehaviourFirstStreamingRefreshUpdatesImmediately() {
        var pacer = StreamingRefreshPacer()
        let now = ContinuousClock().now

        XCTAssertEqual(pacer.requestUpdate(now: now, lastUpdateFinishedAt: nil), .updateNow)
    }

    func testExpectedBehaviourRefreshWithinGapSchedulesUpdateAtEndOfGap() {
        var pacer = StreamingRefreshPacer()
        let finished = ContinuousClock().now
        let now = finished.advanced(by: .milliseconds(10))

        XCTAssertEqual(
            pacer.requestUpdate(now: now, lastUpdateFinishedAt: finished),
            .scheduleUpdate(at: finished.advanced(by: .milliseconds(50)))
        )
    }

    func testExpectedBehaviourBurstSchedulesOneDeferredUpdate() {
        var pacer = StreamingRefreshPacer()
        let finished = ContinuousClock().now
        let deadline = finished.advanced(by: .milliseconds(50))

        XCTAssertEqual(
            pacer.requestUpdate(now: finished.advanced(by: .milliseconds(10)), lastUpdateFinishedAt: finished),
            .scheduleUpdate(at: deadline)
        )
        for milliseconds in [20, 30, 49] {
            XCTAssertEqual(
                pacer.requestUpdate(now: finished.advanced(by: .milliseconds(milliseconds)), lastUpdateFinishedAt: finished),
                .keepScheduledUpdate
            )
        }
        XCTAssertTrue(pacer.consumeScheduledUpdate(at: deadline))
        XCTAssertFalse(pacer.consumeScheduledUpdate(at: deadline))
    }

    func testExpectedBehaviourRefreshAtEndOfGapUpdatesImmediately() {
        var pacer = StreamingRefreshPacer()
        let finished = ContinuousClock().now
        let now = finished.advanced(by: .milliseconds(50))

        XCTAssertEqual(pacer.requestUpdate(now: now, lastUpdateFinishedAt: finished), .updateNow)
    }

    func testExpectedBehaviourRefreshAfterGapSupersedesDeferredUpdate() {
        var pacer = StreamingRefreshPacer()
        let finished = ContinuousClock().now
        let deadline = finished.advanced(by: .milliseconds(50))
        XCTAssertEqual(
            pacer.requestUpdate(now: finished, lastUpdateFinishedAt: finished),
            .scheduleUpdate(at: deadline)
        )

        let now = finished.advanced(by: .milliseconds(60))
        XCTAssertEqual(pacer.requestUpdate(now: now, lastUpdateFinishedAt: finished), .updateNow)
        XCTAssertFalse(pacer.consumeScheduledUpdate(at: deadline))
    }

    func testExpectedBehaviourSlowUpdateDelaysTheNextUpdateFromItsFinishTime() {
        var pacer = StreamingRefreshPacer()
        let started = ContinuousClock().now
        XCTAssertEqual(pacer.requestUpdate(now: started, lastUpdateFinishedAt: nil), .updateNow)

        let finished = started.advanced(by: .milliseconds(180))
        let now = finished.advanced(by: .milliseconds(10))
        XCTAssertEqual(
            pacer.requestUpdate(now: now, lastUpdateFinishedAt: finished),
            .scheduleUpdate(at: finished.advanced(by: .milliseconds(50)))
        )
    }

    func testExpectedBehaviourCancellationForgetsDeferredUpdate() {
        var pacer = StreamingRefreshPacer()
        let finished = ContinuousClock().now
        let deadline = finished.advanced(by: .milliseconds(50))
        XCTAssertEqual(
            pacer.requestUpdate(now: finished, lastUpdateFinishedAt: finished),
            .scheduleUpdate(at: deadline)
        )

        pacer.cancelScheduledUpdate()

        XCTAssertFalse(pacer.consumeScheduledUpdate(at: deadline))
        let now = finished.advanced(by: .milliseconds(20))
        XCTAssertEqual(pacer.requestUpdate(now: now, lastUpdateFinishedAt: finished), .scheduleUpdate(at: deadline))
    }
}
