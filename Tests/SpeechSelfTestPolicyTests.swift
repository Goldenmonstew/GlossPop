import AVFAudio
import Dispatch
import XCTest
@testable import GlossPop

final class SpeechSelfTestPolicyTests: XCTestCase {
    private typealias Policy = SpeechSelfTestPolicy

    private let card = UUID()
    private var passage: Policy.Subject { .passage(card: card, side: "source") }
    private var firstWord: Policy.Subject { .token(card: card, run: 0) }
    private var secondWord: Policy.Subject { .token(card: card, run: 2) }
    private var britishReading: Policy.Subject { .reading(card: card, group: 0, accent: "british") }

    func testSentenceRequiresSourceLineAndPassageFramesAndAnIdleSnapshot() {
        var observed = Policy.Evidence()
        observed.sourceLinePresent = true
        observed.footerSpeakerPresent = true
        observed.snapshots = [snapshot("idle")]
        XCTAssertEqual(Policy.failures(for: .sentence, target: nil, in: observed), [])

        observed.sourceLinePresent = false
        XCTAssertFalse(Policy.failures(for: .sentence, target: nil, in: observed).isEmpty)
        observed.sourceLinePresent = true
        observed.footerSpeakerPresent = false
        XCTAssertFalse(Policy.failures(for: .sentence, target: nil, in: observed).isEmpty)
        observed.footerSpeakerPresent = true
        observed.snapshots = [snapshot("idle", speaking: passage)]
        XCTAssertFalse(Policy.failures(for: .sentence, target: nil, in: observed).isEmpty)
    }

    func testPassageRequiresThreeForwardHighlightChangesAndTwoSpeakingSnapshots() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0)]
        observed.samples = [
            sample(at: 0), sample(at: 0.2, speaking: passage),
            sample(at: 0.3, speaking: passage, run: 0),
            sample(at: 0.5, speaking: passage, run: 2),
            sample(at: 0.8, speaking: passage, run: 2),
            sample(at: 1.1, speaking: passage, run: 4),
            sample(at: 1.5, speaking: passage, run: 6)
        ]
        observed.snapshots = [snapshot("speaking-1", speaking: passage), snapshot("speaking-2", speaking: passage)]
        observed.finishedAt = 2.8
        XCTAssertEqual(Policy.failures(for: .passage, target: passage, in: observed), [])

        observed.samples[6] = sample(at: 1.5, speaking: passage, run: 1)
        XCTAssertFalse(Policy.failures(for: .passage, target: passage, in: observed).isEmpty)
        observed.samples[6] = sample(at: 1.5, speaking: passage, run: 4)
        XCTAssertFalse(Policy.failures(for: .passage, target: passage, in: observed).isEmpty)
        observed.samples[6] = sample(at: 1.5, speaking: passage, run: 6)
        observed.finishedAt = 2.5
        XCTAssertFalse(Policy.failures(for: .passage, target: passage, in: observed).isEmpty)
        observed.finishedAt = 2.8
        observed.snapshots.removeLast()
        XCTAssertFalse(Policy.failures(for: .passage, target: passage, in: observed).isEmpty)
    }

    func testAutomaticPassageRequiresATimelyClickFreeStartAndOneMutedUtterance() {
        let baseline = automaticPassageEvidence()
        XCTAssertEqual(Policy.failures(for: .autoRead, target: passage, in: baseline), [])

        var clicked = baseline
        clicked.clicks = [click(at: 0.1)]
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: clicked).isEmpty)

        var audible = baseline
        audible.utterances = [utterance(for: passage, at: 0.2, volume: 1)]
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: audible).isEmpty)

        var late = baseline
        late.samples = [sample(at: 0)] + baseline.samples.filter { $0.at > 1 }
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: late).isEmpty)
    }

    func testAutomaticPassageRequiresForwardHighlightsAndIdleWithoutResubmission() {
        let baseline = automaticPassageEvidence()
        XCTAssertEqual(Policy.failures(for: .autoRead, target: passage, in: baseline), [])

        var backwards = baseline
        backwards.samples[4] = sample(at: 1.2, speaking: passage, run: 0)
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: backwards).isEmpty)

        var unfinished = baseline
        unfinished.samples.removeLast()
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: unfinished).isEmpty)

        var repeated = baseline
        repeated.utterances.append(utterance(for: passage, at: 3.5))
        XCTAssertFalse(Policy.failures(for: .autoRead, target: passage, in: repeated).isEmpty)
    }

    func testFooterStopRequiresAnActivePassageAndAFullQuietSecond() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 1, before: passage)]
        observed.samples = [sample(at: 0.9, speaking: passage), sample(at: 1.2)]
        observed.snapshots = [snapshot("idle")]
        observed.finishedAt = 2.3
        XCTAssertEqual(Policy.failures(for: .stop, target: passage, in: observed), [])

        observed.samples.append(sample(at: 1.7, speaking: passage, run: 3))
        XCTAssertFalse(Policy.failures(for: .stop, target: passage, in: observed).isEmpty)
        observed.samples.removeLast()
        observed.finishedAt = 2.1
        XCTAssertFalse(Policy.failures(for: .stop, target: passage, in: observed).isEmpty)
        observed.finishedAt = 3
        observed.samples[1] = sample(at: 1.6)
        XCTAssertFalse(Policy.failures(for: .stop, target: passage, in: observed).isEmpty)
        observed.samples[1] = sample(at: 1.2)
        observed.clicks = [click(at: 1)]
        XCTAssertFalse(Policy.failures(for: .stop, target: passage, in: observed).isEmpty)
    }

    func testSecondWordRequiresTheCorrectTargetATimelyRangeAndReturnToIdle() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0)]
        observed.samples = [
            sample(at: 0.1, speaking: secondWord), sample(at: 0.4, speaking: secondWord, run: 2), sample(at: 0.8)
        ]
        observed.snapshots = [snapshot("speaking", speaking: secondWord)]
        XCTAssertEqual(Policy.failures(for: .token, target: secondWord, in: observed), [])

        XCTAssertFalse(Policy.failures(for: .token, target: firstWord, in: observed).isEmpty)
        observed.samples[1] = sample(at: 0.55, speaking: secondWord, run: 2)
        XCTAssertFalse(Policy.failures(for: .token, target: secondWord, in: observed).isEmpty)
        observed.samples[1] = sample(at: 0.4, speaking: secondWord, run: 2)
        observed.samples.removeLast()
        XCTAssertFalse(Policy.failures(for: .token, target: secondWord, in: observed).isEmpty)
    }

    func testSameTurnClicksRejectAnUnobservedFirstUtteranceAndALateSecondRange() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0), click(at: 0.01)]
        observed.samples = [
            sample(at: 0.1, speaking: secondWord), sample(at: 0.59, speaking: secondWord, run: 2), sample(at: 0.8)
        ]
        observed.utterances = [utterance(for: secondWord, at: 0.1)]
        observed.snapshots = [snapshot("speaking", speaking: secondWord)]
        XCTAssertEqual(Policy.failures(for: .replaceToken, target: secondWord, in: observed), [])

        observed.utterances.insert(utterance(for: firstWord, at: 0.005), at: 0)
        XCTAssertFalse(Policy.failures(for: .replaceToken, target: secondWord, in: observed).isEmpty)
        observed.utterances.removeFirst()
        observed.samples[1] = sample(at: 0.62, speaking: secondWord, run: 2)
        XCTAssertFalse(Policy.failures(for: .replaceToken, target: secondWord, in: observed).isEmpty)
    }

    func testInterruptionRequiresThePassageAtTheWordClickAndDoesNotAllowItToResume() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0), click(at: 0.1, before: passage)]
        observed.samples = [sample(at: 0.02, speaking: passage), sample(at: 0.2, speaking: secondWord), sample(at: 0.5)]
        observed.snapshots = [snapshot("speaking", speaking: secondWord)]
        XCTAssertEqual(Policy.failures(for: .interruptPassage, target: secondWord, passage: passage, in: observed), [])

        observed.samples.append(sample(at: 0.6, speaking: passage))
        XCTAssertFalse(Policy.failures(for: .interruptPassage, target: secondWord, passage: passage, in: observed).isEmpty)
        observed.samples.removeLast()
        observed.clicks[1] = click(at: 0.1)
        XCTAssertFalse(Policy.failures(for: .interruptPassage, target: secondWord, passage: passage, in: observed).isEmpty)
        observed.clicks[1] = click(at: 0.19, before: passage)
        XCTAssertFalse(Policy.failures(for: .interruptPassage, target: secondWord, passage: passage, in: observed).isEmpty)
    }

    func testDismissalRequiresAnActivePassageToStopSynchronouslyAndTheCardToHide() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0)]
        observed.samples = [sample(at: 0.05, speaking: passage)]
        observed.snapshots = [snapshot("speaking", speaking: passage)]
        observed.dismissal = .init(at: 0.2, speakingBefore: passage, speakingAfter: nil, visibleAfter: false)
        XCTAssertEqual(Policy.failures(for: .dismiss, target: passage, in: observed), [])

        observed.dismissal = .init(at: 0.2, speakingBefore: passage, speakingAfter: passage, visibleAfter: false)
        XCTAssertFalse(Policy.failures(for: .dismiss, target: passage, in: observed).isEmpty)
        observed.dismissal = .init(at: 0.2, speakingBefore: passage, speakingAfter: nil, visibleAfter: true)
        XCTAssertFalse(Policy.failures(for: .dismiss, target: passage, in: observed).isEmpty)
    }

    func testRecordRequiresDistinctNounAndVerbRowsAndAllFourSpeakerAttempts() {
        var observed = Policy.Evidence()
        observed.rows = [
            .init(group: 0, label: "noun", items: []),
            .init(group: 1, label: "transitive verb", items: [])
        ]
        observed.snapshots = [snapshot("idle")]
        XCTAssertEqual(Policy.failures(for: .record, target: nil, in: observed), [])

        observed.rows = [.init(group: 0, label: "noun, verb", items: [])]
        XCTAssertFalse(Policy.failures(for: .record, target: nil, in: observed).isEmpty)
        XCTAssertNil(Policy.stepVerdict(number: 8, attempts: [true, true, true, true]))
        XCTAssertEqual(Policy.stepVerdict(number: 8, attempts: [true, true, true, true, false]), false)
        XCTAssertEqual(Policy.stepVerdict(number: 8, attempts: [true, true, true, true, true]), true)
    }

    func testRecordRequiresDifferentIPAOnTheNounAndVerbUtterancesInEachAccent() {
        let rows: [Policy.Row] = [
            .init(group: 0, label: "noun", items: []),
            .init(group: 1, label: "transitive verb", items: [])
        ]
        let britishVerb = Policy.Subject(.reading(card: card, group: 1, accent: .british))
        let americanNoun = Policy.Subject(.reading(card: card, group: 0, accent: .american))
        let americanVerb = Policy.Subject(.reading(card: card, group: 1, accent: .american))
        var utterances = [
            utterance(for: britishReading, at: 0, ipa: "ˈbɪ"),
            utterance(for: americanNoun, at: 1, ipa: "ˈbɪ"),
            utterance(for: britishVerb, at: 2, ipa: "ˈbi"),
            utterance(for: americanVerb, at: 3, ipa: "ˈbeɪ")
        ]
        XCTAssertEqual(Policy.recordIPAFailures(rows: rows, utterances: utterances), [])

        utterances[2] = utterance(for: britishVerb, at: 2, ipa: "ˈbɪ")
        XCTAssertEqual(Policy.recordIPAFailures(rows: rows, utterances: utterances), [
            "The British noun and verb utterances carry the same IPA values."
        ])

        utterances[2] = utterance(for: britishVerb, at: 2, ipa: "ˈbi")
        utterances[3] = utterance(for: americanVerb, at: 3, requested: true)
        XCTAssertEqual(Policy.recordIPAFailures(rows: rows, utterances: utterances), [
            "Missing IPA on the American noun or verb utterance."
        ])
    }

    func testUtteranceReportEncodesActualIPAValuesAndUTF16RangesInTextOrder() throws {
        let voice = SpeechVoice(
            identifier: "voice.en-GB", language: "en-GB", name: "Test voice", quality: .standard,
            isSystemDefault: true, isNovelty: false, isPersonal: false
        )
        let text = "🙂 bee bay"
        let input = SpeechUtteranceInput(
            text: text, transcription: nil, accent: .british, voice: voice, trustsTranscriptions: true
        )
        let utterance = SpeechUtteranceFactory.attributed(text: text, spans: [
            .init(range: NSRange(location: 7, length: 3), transcription: "ˈbeɪ"),
            .init(range: NSRange(location: 3, length: 3), transcription: "ˈbi")
        ])
        let recorded = Policy.Utterance.recording(at: 0, subject: passage, input: input, utterance: utterance)
        let plain = Policy.Utterance.recording(
            at: 1, subject: passage, input: input, utterance: AVSpeechUtterance(string: text)
        )
        let data = try JSONEncoder().encode([recorded, plain])
        let entries = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let encoded = try XCTUnwrap(entries.first)
        XCTAssertEqual(encoded["text"] as? String, text)
        XCTAssertEqual(encoded["carriesIPA"] as? Bool, true)
        let attributes = try XCTUnwrap(encoded["ipaAttributes"] as? [[String: Any]])
        XCTAssertEqual(attributes.compactMap { $0["value"] as? String }, ["ˈbi", "ˈbeɪ"])
        XCTAssertEqual(attributes.compactMap { $0["location"] as? Int }, [3, 7])
        XCTAssertEqual(attributes.compactMap { $0["length"] as? Int }, [3, 3])

        let encodedPlain = try XCTUnwrap(entries.last)
        XCTAssertEqual(encodedPlain["carriesIPA"] as? Bool, false)
        XCTAssertEqual((encodedPlain["ipaAttributes"] as? [[String: Any]])?.count, 0)
    }

    func testReadingRequiresItsOwnUtteranceAndTimelyStartRegardlessOfTranscription() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0)]
        observed.samples = [sample(at: 0.1, speaking: britishReading), sample(at: 1.5)]
        observed.snapshots = [snapshot("speaking", speaking: britishReading)]
        for requested in [false, true] {
            observed.utterances = [utterance(for: britishReading, at: 0.1, requested: requested)]
            XCTAssertEqual(Policy.failures(for: .reading, target: britishReading, in: observed), [])
        }
        observed.utterances = []
        XCTAssertFalse(Policy.failures(for: .reading, target: britishReading, in: observed).isEmpty)
        observed.utterances = [utterance(for: britishReading, at: 1.1)]
        observed.samples[0] = sample(at: 1.1, speaking: britishReading)
        XCTAssertFalse(Policy.failures(for: .reading, target: britishReading, in: observed).isEmpty)
    }

    func testReadingToggleRequiresASecondClickWhileStillSpeakingAndIdleAfterwards() {
        var observed = Policy.Evidence()
        observed.clicks = [click(at: 0), click(at: 0.15, before: britishReading)]
        observed.samples = [sample(at: 0.02, speaking: britishReading), sample(at: 0.16)]
        observed.snapshots = [snapshot("idle")]
        observed.finishedAt = 0.7
        XCTAssertEqual(Policy.failures(for: .toggleReading, target: britishReading, in: observed), [])

        observed.clicks[1] = click(at: 0.15)
        XCTAssertFalse(Policy.failures(for: .toggleReading, target: britishReading, in: observed).isEmpty)
        observed.clicks[1] = click(at: 0.15, before: britishReading)
        observed.samples.append(sample(at: 0.25, speaking: britishReading))
        XCTAssertFalse(Policy.failures(for: .toggleReading, target: britishReading, in: observed).isEmpty)
    }

    func testClickThatNeverReturnsFromMouseDownCannotPass() {
        var observed = Policy.Evidence()
        observed.clicks = [.init(label: "Control", key: nil, at: 0, speakingBefore: nil)]
        observed.samples = [
            sample(at: 0.1, speaking: secondWord), sample(at: 0.4, speaking: secondWord, run: 2), sample(at: 0.8)
        ]
        observed.snapshots = [snapshot("speaking", speaking: secondWord)]
        XCTAssertFalse(Policy.failures(for: .token, target: secondWord, in: observed).isEmpty)
    }

    func testCalibrationWaitRequiresBothEnglishAccentVerdicts() {
        XCTAssertFalse(Policy.calibrationReady([.passed]))
        XCTAssertFalse(Policy.calibrationReady([nil, .passed]))
        XCTAssertFalse(Policy.calibrationReady([.failed, nil]))
        XCTAssertTrue(Policy.calibrationReady([.passed, .failed]))
        XCTAssertTrue(Policy.calibrationReady([.incomplete, .passed]))
    }

    private func click(at: TimeInterval, before: Policy.Subject? = nil) -> Policy.Click {
        Policy.Click(
            label: "Control", key: nil, at: at, speakingBefore: before,
            mouseDownReturned: true, mouseUpReturned: true
        )
    }

    private func sample(at: TimeInterval, speaking: Policy.Subject? = nil, run: Int? = nil) -> Policy.Sample {
        Policy.Sample(at: at, state: Policy.State(
            speaking: speaking, range: run.map { NSRange(location: $0, length: 1) }, highlightedRun: run
        ))
    }

    private func snapshot(_ name: String, speaking: Policy.Subject? = nil) -> Policy.Snapshot {
        Policy.Snapshot(at: 0, name: name, state: Policy.State(speaking: speaking), file: "card.png", failure: nil)
    }

    private func automaticPassageEvidence() -> Policy.Evidence {
        var evidence = Policy.Evidence()
        evidence.presentedAt = 0
        evidence.samples = [
            sample(at: 0), sample(at: 0.2, speaking: passage),
            sample(at: 0.4, speaking: passage, run: 0), sample(at: 0.8, speaking: passage, run: 2),
            sample(at: 1.2, speaking: passage, run: 4), sample(at: 1.6, speaking: passage, run: 6),
            sample(at: 3)
        ]
        evidence.utterances = [utterance(for: passage, at: 0.2)]
        evidence.snapshots = [
            snapshot("speaking-1", speaking: passage), snapshot("speaking-2", speaking: passage), snapshot("idle")
        ]
        evidence.finishedAt = 4.1
        return evidence
    }

    private func utterance(
        for target: Policy.Subject, at: TimeInterval, requested: Bool = false, ipa: String? = nil, volume: Float = 0
    ) -> Policy.Utterance {
        Policy.Utterance(
            at: at, subject: target, text: "word", voiceIdentifier: "voice", volume: volume,
            requestedTranscription: requested, trustsTranscriptions: false, carriesIPA: ipa != nil,
            ipaAttributes: ipa.map { [.init(value: $0, location: 0, length: 4)] } ?? []
        )
    }
}

final class SpeechSelfTestWatchdogTests: XCTestCase {
    func testWatchdogEnforcesTheExitWhileTheReportWriteIsBlocked() {
        let writing = expectation(description: "Report write starts")
        let written = expectation(description: "Report write finishes")
        let exited = XCTestExpectation(description: "Exit is requested")
        let writeGate = NSLock()
        writeGate.withLock {
            SpeechSelfTestWatchdog.arm(deadline: .now(), exitGracePeriod: .milliseconds(50)) {
                writing.fulfill()
                writeGate.withLock {}
                written.fulfill()
            } exit: {
                exited.fulfill()
            }

            wait(for: [writing, exited], timeout: 2)
        }
        wait(for: [written], timeout: 2)
    }

    func testWatchdogExitsAfterTheReportWhenTheWriteReturns() {
        let written = expectation(description: "Report write finishes")
        let exited = XCTestExpectation(description: "Exit is requested")
        SpeechSelfTestWatchdog.arm(deadline: .now()) {
            written.fulfill()
        } exit: {
            exited.fulfill()
        }

        wait(for: [written, exited], timeout: 1, enforceOrder: true)
    }
}

final class SpeechSelfTestFrameTests: XCTestCase {
    private let passageFrame = CGRect(x: 42, y: 40, width: 20, height: 16)

    func testRecordedFrameConvertsTopLeftOriginToWindowWithInsets() {
        let key = SpeechSelfTestFrameKey.passage
        let layout = makeLayout([key: passageFrame])
        var click = SpeechSelfTestPolicy.Click(label: "Listen", key: key, at: 0, speakingBefore: nil)

        XCTAssertEqual(click.locate(in: layout), CGPoint(x: 72, y: 184))
        XCTAssertEqual(click.frameInSwiftUI, passageFrame)
        XCTAssertEqual(click.pointInWindow, CGPoint(x: 72, y: 184))
        XCTAssertEqual(layout.controlFrames["passage"]?.pointInWindow, click.pointInWindow)
        XCTAssertNil(click.failure)
    }

    func testPlayAndStopResolveTheSameFrameKey() {
        let key = SpeechSelfTestFrameKey.reading(group: 1, accent: .british)
        let layout = makeLayout([key: passageFrame])
        var play = SpeechSelfTestPolicy.Click(label: "Listen", key: key, at: 0, speakingBefore: nil)
        var stop = SpeechSelfTestPolicy.Click(label: "Stop", key: key, at: 1, speakingBefore: nil)

        XCTAssertNotNil(play.locate(in: layout))
        XCTAssertEqual(stop.locate(in: layout), play.pointInWindow)
    }

    func testMissingFrameRecordsButtonNotFound() {
        let key = SpeechSelfTestFrameKey.token(side: .source, run: 2)
        var click = SpeechSelfTestPolicy.Click(label: "word", key: key, at: 0, speakingBefore: nil)

        XCTAssertNil(click.locate(in: makeLayout([.token(side: .translation, run: 2): passageFrame])))
        XCTAssertEqual(click.failure, "Could not locate button word (token.source.2).")
        XCTAssertNil(click.frameInSwiftUI)
        XCTAssertNil(click.pointInWindow)
        XCTAssertNil(click.deliveredPoint)
    }

    func testRecordedFrameOutsideCardReportsPointWithoutLocatingButton() {
        let key = SpeechSelfTestFrameKey.passage
        let frame = CGRect(x: 42, y: 224, width: 20, height: 16)
        var click = SpeechSelfTestPolicy.Click(label: "Listen", key: key, at: 0, speakingBefore: nil)

        XCTAssertNil(click.locate(in: makeLayout([key: frame])))
        XCTAssertNotNil(click.failure)
        XCTAssertEqual(click.frameInSwiftUI, frame)
        XCTAssertEqual(click.pointInWindow, CGPoint(x: 72, y: 0))
        XCTAssertNil(click.deliveredPoint)
    }

    func testSnapshotMarkUsesThePointOnlyAfterMouseUpReturns() {
        let key = SpeechSelfTestFrameKey.passage
        var click = SpeechSelfTestPolicy.Click(label: "Listen", key: key, at: 0, speakingBefore: nil)
        XCTAssertNotNil(click.locate(in: makeLayout([key: passageFrame])))
        XCTAssertNil(click.deliveredPoint)
        click.mouseDownReturned = true
        XCTAssertNil(click.deliveredPoint)
        click.mouseUpReturned = true
        XCTAssertEqual(click.deliveredPoint, CGPoint(x: 72, y: 184))
    }

    func testSentenceLayoutWaitRequiresAPassageAndAWordToken() {
        let token = SpeechSelfTestFrameKey.token(side: .source, run: 2)
        XCTAssertFalse(makeLayout([.passage: passageFrame, .sourceLine: passageFrame]).readyForSentence)
        XCTAssertFalse(makeLayout([token: passageFrame]).readyForSentence)
        XCTAssertFalse(makeLayout([.passage: passageFrame, token: .zero]).readyForSentence)
        XCTAssertTrue(makeLayout([.passage: passageFrame, token: passageFrame]).readyForSentence)
    }

    func testFrameNamesDistinguishTokenSidesRunsAndReadingGroupsAndAccents() {
        let keys: [SpeechSelfTestFrameKey] = [
            .passage, .token(side: .source, run: 2), .token(side: .source, run: 4), .token(side: .translation, run: 2),
            .reading(group: 0, accent: .british), .reading(group: 1, accent: .british),
            .reading(group: 0, accent: .american), .reading(group: 0, accent: nil), .caption, .sourceLine
        ]
        XCTAssertEqual(keys.map(\.name), [
            "passage", "token.source.2", "token.source.4", "token.translation.2",
            "reading.0.british", "reading.1.british", "reading.0.american", "reading.0.unlabelled", "caption", "sourceLine"
        ])
    }

    private func makeLayout(_ frames: [SpeechSelfTestFrameKey: CGRect]) -> SpeechSelfTestLayout {
        SpeechSelfTestLayout(
            frames: frames,
            referenceInSwiftUI: CGRect(x: 12, y: 24, width: 320, height: 192),
            referenceInWindow: CGRect(x: 32, y: 16, width: 320, height: 192),
            contentInWindow: CGRect(x: 20, y: 8, width: 344, height: 224)
        )
    }
}

final class SpeechSelfTestLaunchTests: XCTestCase {
    func testSavedSentenceAutoReadAppliesOnlyToRegularLaunches() {
        XCTAssertTrue(AppLaunchMode(arguments: ["GlossPop"]).allowsSentenceAutoRead)
        for arguments in [
            ["--demo-sentence"], ["--demo-translate", "A sentence."], ["--render-card", "card.png"],
            ["--open-settings"], ["--mute-speech"], ["--self-test-speech", "report"]
        ] {
            XCTAssertFalse(AppLaunchMode(arguments: ["GlossPop"] + arguments).allowsSentenceAutoRead)
        }
    }

    func testSpeechSelfTestUsesItsDirectoryAndForcesMutedOfflineMode() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--demo-word", "record", "--self-test-speech", "speech report"])
        XCTAssertEqual(launch.speechSelfTestDirectory, "speech report")
        XCTAssertFalse(launch.refusesSpeechSelfTest)
        XCTAssertTrue(launch.isDemo)
        XCTAssertTrue(launch.mutesSpeech)
        XCTAssertFalse(launch.allowsAIWordLookup)
        for mode in DictionaryMode.allCases {
            XCTAssertEqual(launch.wordDictionaryMode(saved: mode), .offline)
        }
    }

    func testSpeechSelfTestWithoutADirectoryRefusesLaunch() {
        XCTAssertFalse(AppLaunchMode(arguments: ["GlossPop"]).refusesSpeechSelfTest)
        for tail in [[], [""], [" \t"], ["--dark"], ["-h"]] {
            let launch = AppLaunchMode(arguments: ["GlossPop", "--self-test-speech"] + tail)
            XCTAssertNil(launch.speechSelfTestDirectory)
            XCTAssertTrue(launch.refusesSpeechSelfTest)
        }
        let demo = AppLaunchMode(arguments: ["GlossPop", "--demo-sentence", "--self-test-speech", "--mute-speech"])
        XCTAssertTrue(demo.refusesSpeechSelfTest)
    }

    @MainActor
    func testSpeechSelfTestBuildsZeroVolumeUtterances() {
        let launch = AppLaunchMode(arguments: ["GlossPop", "--self-test-speech", "report"])
        let englishVoice = SpeechVoice(
            identifier: "com.apple.voice.test.en-GB", language: "en-GB", name: "Test voice",
            quality: .standard, isSystemDefault: true, isNovelty: false, isPersonal: false
        )
        let input = SpeechUtteranceInput(
            text: "colour", transcription: nil, accent: .british, voice: englishVoice,
            trustsTranscriptions: false
        )
        XCTAssertEqual(AppDelegate.speechUtteranceBuilder(muted: launch.mutesSpeech)(input).volume, 0)
    }
}
