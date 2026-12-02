import XCTest
@testable import GlossPop

final class SpeechUtteranceRegistryTests: XCTestCase {
    func testExpectedBehaviourTokensStayUntilTheEndingCallback() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        XCTAssertEqual(registry.token(for: 1, ending: false), 7)
        XCTAssertEqual(registry.token(for: 1, ending: false), 7)
        XCTAssertEqual(registry.token(for: 1, ending: true), 7)
        XCTAssertNil(registry.token(for: 1, ending: true))
        XCTAssertEqual(registry.count, 0)
    }

    func testEdgeCaseStoppingForgetsUtterancesThatMayNeverReportAgain() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        registry.register(2, token: 8)
        registry.removeAll()
        XCTAssertEqual(registry.count, 0)
        // Late callbacks from the stopped utterances are not attributed to any token.
        XCTAssertNil(registry.token(for: 1, ending: false))
        XCTAssertNil(registry.token(for: 2, ending: true))
        registry.register(3, token: 9)
        XCTAssertEqual(registry.token(for: 3, ending: false), 9)
        XCTAssertNil(registry.token(for: 1, ending: true))
    }

    func testExpectedBehaviourStoppingWithoutAnUtteranceDoesNothing() {
        var registry = SpeechUtteranceRegistry<Int>()

        XCTAssertEqual(registry.prepareToStop(), .none)
    }

    func testExpectedBehaviourStoppingBeforeStartDiscardsTheSynthesiser() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        registry.register(2, token: 8)

        XCTAssertEqual(registry.prepareToStop(), .discard)
        XCTAssertEqual(registry.count, 0)
        XCTAssertEqual(registry.prepareToStop(), .none)
    }

    func testExpectedBehaviourStoppingAfterStartKeepsTheSynthesiser() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        XCTAssertEqual(registry.markStarted(1), 7)

        XCTAssertEqual(registry.prepareToStop(), .stopInPlace)
        XCTAssertEqual(registry.count, 0)
        XCTAssertEqual(registry.prepareToStop(), .none)
    }

    func testExpectedBehaviourStoppingAfterAnUtteranceEndsDoesNothing() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        XCTAssertEqual(registry.markStarted(1), 7)
        XCTAssertEqual(registry.token(for: 1, ending: true), 7)

        XCTAssertEqual(registry.prepareToStop(), .none)
    }

    func testEdgeCaseLateStartFromADiscardedSynthesiserIsIgnored() {
        var discarded = SpeechUtteranceRegistry<Int>()
        discarded.register(1, token: 7)
        XCTAssertEqual(discarded.prepareToStop(), .discard)

        var replacement = SpeechUtteranceRegistry<Int>()
        replacement.register(1, token: 8)
        XCTAssertNil(discarded.markStarted(1))
        XCTAssertEqual(discarded.prepareToStop(), .none)
        XCTAssertEqual(replacement.prepareToStop(), .discard)
    }

    func testEdgeCaseCallbacksForAnOlderUtteranceLeaveTheLatestPending() {
        var registry = SpeechUtteranceRegistry<Int>()
        registry.register(1, token: 7)
        registry.register(2, token: 8)

        XCTAssertEqual(registry.markStarted(1), 7)
        XCTAssertEqual(registry.token(for: 1, ending: true), 7)
        XCTAssertEqual(registry.prepareToStop(), .discard)
    }
}
