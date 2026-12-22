import AVFoundation
import XCTest
@testable import GlossPop

/// Renders nothing: answers from a table and counts the calls.
final class FakeSampleRenderer: SpeechSampleRendering, @unchecked Sendable {
    private let lock = NSLock()
    private let answer: @Sendable (_ text: String, _ ipa: String?) -> [Float]?
    private var _calls = 0
    private var _abandoned = false

    var calls: Int { lock.withLock { _calls } }
    /// Pretends a render was abandoned earlier in the process.
    var abandoned: Bool {
        get { lock.withLock { _abandoned } }
        set { lock.withLock { _abandoned = newValue } }
    }
    var hasAbandonedRenders: Bool { abandoned }

    init(_ answer: @escaping @Sendable (_ text: String, _ ipa: String?) -> [Float]?) {
        self.answer = answer
    }

    /// Renders per voice when every probe passes: spelled, transcribed and crossed for each word, then
    /// the sentence spelled both ways and with the transcription on one word.
    static let rendersPerVoice = IPACalibration.words.count * 3 + 3

    /// Behaves like the measured voices: a transcription decides the sound, whatever the text.
    static func agreeing() -> FakeSampleRenderer {
        FakeSampleRenderer { text, ipa in honoured(text: text, ipa: ipa) }
    }

    /// Like `agreeing`, but the transcriptions of the listed words sound different from the spelling.
    static func disagreeing(on words: Set<String>) -> FakeSampleRenderer {
        FakeSampleRenderer { text, ipa in
            let spoken = ipa.flatMap(word(transcribedAs:)) ?? text
            let samples = samples(for: spoken)
            return ipa != nil && words.contains(spoken) ? samples.map { $0 + 0.5 } : samples
        }
    }

    /// What a voice that honours transcriptions renders.
    static func honoured(text: String, ipa: String?) -> [Float] {
        samples(for: ipa.flatMap(word(transcribedAs:)) ?? text)
    }

    /// The text a voice that honours transcriptions speaks for `ipa` on `range` of `text`.
    static func spoken(_ text: String, ipa: String, on range: NSRange) -> String {
        guard let word = word(transcribedAs: ipa), let r = Range(range, in: text) else { return text }
        return text.replacingCharacters(in: r, with: word)
    }

    /// The calibration word whose normalised transcription is `ipa`.
    static func word(transcribedAs ipa: String) -> String? {
        IPACalibration.words.first { word in
            EnglishAccent.allCases.contains { IPANormaliser.normalise(word.transcription(for: $0), for: $0) == ipa }
        }?.text
    }

    static func samples(for text: String) -> [Float] {
        text.unicodeScalars.map { Float($0.value % 97) / 100 + 0.01 }
    }

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        lock.withLock { _calls += 1 }
        return answer(text, ipa)
    }

    /// Honours a transcription on part of the text like the measured voices: the words under it are
    /// spoken as the transcribed word.
    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        lock.withLock { _calls += 1 }
        return answer(honoursSpans ? Self.spoken(text, ipa: ipa, on: range) : text, nil)
    }

    /// False to imitate a voice that honours a transcription over a whole text but not over part of it.
    var honoursSpans: Bool {
        get { lock.withLock { _honoursSpans } }
        set { lock.withLock { _honoursSpans = newValue } }
    }
    private var _honoursSpans = true
}

final class IPACalibrationTests: XCTestCase {
    private func voice(_ language: String, id: String? = nil) -> SpeechVoice {
        SpeechVoice(identifier: id ?? "com.apple.voice.test.\(language)", language: language, name: language, quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false)
    }

    func testExpectedBehaviourEveryCalibrationWordNormalisesForBothAccents() {
        for word in IPACalibration.words {
            XCTAssertNotNil(IPANormaliser.normalise(word.british, for: .british), word.text)
            XCTAssertNotNil(IPANormaliser.normalise(word.american, for: .american), word.text)
        }
    }

    func testExpectedBehaviourAgreeingRendersPass() async {
        let verdict = await IPACalibration.run(accent: .british, voiceIdentifier: "v", renderer: FakeSampleRenderer.agreeing())
        XCTAssertEqual(verdict, .passed)
    }

    func testEdgeCaseOneDisagreeingWordFailsAndStopsTheCheck() async {
        let renderer = FakeSampleRenderer.disagreeing(on: ["time"])
        let verdict = await IPACalibration.run(accent: .american, voiceIdentifier: "v", renderer: renderer)
        XCTAssertEqual(verdict, .failed)
        XCTAssertEqual(renderer.calls, 4, "cat, then time, then stop")
    }

    func testEdgeCaseAVoiceThatIgnoresTranscriptionsFails() async {
        // Every word's transcription then sounds like its spelling, so only the crossed probes catch it.
        let renderer = FakeSampleRenderer { text, _ in FakeSampleRenderer.samples(for: text) }
        let verdict = await IPACalibration.run(accent: .british, voiceIdentifier: "v", renderer: renderer)
        XCTAssertEqual(verdict, .failed)
        XCTAssertEqual(renderer.calls, IPACalibration.words.count * 2 + 1)
    }

    func testEdgeCaseAVoiceThatIgnoresTranscriptionsOnPartOfATextFails() async {
        let renderer = FakeSampleRenderer.agreeing()
        renderer.honoursSpans = false
        let verdict = await IPACalibration.run(accent: .american, voiceIdentifier: "v", renderer: renderer)
        XCTAssertEqual(verdict, .failed)
        XCTAssertEqual(renderer.calls, FakeSampleRenderer.rendersPerVoice, "the sentence probe is the last one")
    }

    func testExpectedBehaviourTheSentenceProbeNormalisesForBothAccents() {
        let probe = IPACalibration.sentenceProbe
        for accent in EnglishAccent.allCases {
            XCTAssertNotNil(IPANormaliser.normalise(probe.word.transcription(for: accent), for: accent))
        }
        XCTAssertNotNil(probe.written.range(of: probe.writtenWord))
    }

    func testEdgeCaseUnusableRendersLeaveTheVoiceUnjudged() async {
        let floor = IPACalibration.silenceFloor
        for bad in [[Float](), [0.1, .nan], [.infinity], [0, 0, 0], [floor / 2, -floor / 2]] {
            let renderer = FakeSampleRenderer { _, _ in bad }
            let verdict = await IPACalibration.run(accent: .british, voiceIdentifier: "v", renderer: renderer)
            XCTAssertEqual(verdict, .incomplete, "\(bad)")
        }
    }

    func testEdgeCaseMissingRendersLeaveTheVoiceUnjudged() async {
        let verdict = await IPACalibration.run(accent: .british, voiceIdentifier: "v",
                                               renderer: FakeSampleRenderer { _, _ in nil })
        XCTAssertEqual(verdict, .incomplete)
        let late = FakeSampleRenderer { text, ipa in text == "home" && ipa != nil ? nil : FakeSampleRenderer.samples(for: text) }
        let partial = await IPACalibration.run(accent: .american, voiceIdentifier: "v", renderer: late)
        XCTAssertEqual(partial, .incomplete)
        let empty = await IPACalibration.run(accent: .british, voiceIdentifier: "v", renderer: FakeSampleRenderer.agreeing(),
                                             words: [])
        XCTAssertEqual(empty, .failed)
    }

    func testExpectedBehaviourSamplesMatchWithinTheTolerance() {
        XCTAssertTrue(IPACalibration.samplesMatch([0.1, -0.2], [0.1, -0.2]))
        XCTAssertTrue(IPACalibration.samplesMatch([0.1], [0.1 + IPACalibration.tolerance / 2]))
        XCTAssertFalse(IPACalibration.samplesMatch([0.1], [0.1 + IPACalibration.tolerance * 2]))
        XCTAssertFalse(IPACalibration.samplesMatch([0.1, 0.2], [0.1]))
        XCTAssertFalse(IPACalibration.samplesMatch([], []))
        XCTAssertFalse(IPACalibration.samplesMatch(nil, [0.1]))
        XCTAssertFalse(IPACalibration.samplesMatch([.nan], [.nan]))
        XCTAssertFalse(IPACalibration.samplesMatch([0.1, .nan], [0.1, 0.2]))
    }

    func testExpectedBehaviourOnlyBritishAndAmericanVoicesHaveACalibratedAccent() {
        XCTAssertEqual(IPACalibration.accent(of: voice("en-GB")), .british)
        XCTAssertEqual(IPACalibration.accent(of: voice("en_US")), .american)
        XCTAssertNil(IPACalibration.accent(of: voice("en-AU")))
        XCTAssertNil(IPACalibration.accent(of: voice("zh-CN")))
    }

    // MARK: Calibrator

    @MainActor
    func testExpectedBehaviourVoiceIsTrustedOnlyAfterItPasses() async {
        let renderer = FakeSampleRenderer.agreeing()
        let calibrator = IPACalibrator(renderer: renderer)
        let daniel = voice("en-GB")
        XCTAssertFalse(calibrator.trustsTranscriptions(for: daniel))
        XCTAssertNil(calibrator.verdict(for: daniel.identifier))
        let verdict = await calibrator.calibrate(daniel).value
        XCTAssertEqual(verdict, .passed)
        XCTAssertTrue(calibrator.trustsTranscriptions(for: daniel))
    }

    @MainActor
    func testExpectedBehaviourVerdictIsCachedPerVoice() async {
        let renderer = FakeSampleRenderer.agreeing()
        let calibrator = IPACalibrator(renderer: renderer)
        let daniel = voice("en-GB")
        let first = calibrator.calibrate(daniel)
        let joined = calibrator.calibrate(daniel)
        _ = await first.value
        _ = await joined.value
        let calls = renderer.calls
        XCTAssertEqual(calls, FakeSampleRenderer.rendersPerVoice, "a running calibration is joined, not repeated")
        _ = await calibrator.calibrate(daniel).value
        XCTAssertEqual(renderer.calls, calls)

        _ = await calibrator.calibrate(voice("en-GB", id: "com.apple.voice.other.en-GB")).value
        XCTAssertEqual(renderer.calls, calls * 2, "another voice is calibrated on its own")
    }

    /// The system synthesiser itself: a render ends on systems that no longer close it with an empty buffer,
    /// and the same text renders to the same samples, which calibration relies on.
    func testExpectedBehaviourASystemVoiceRenderEndsAndRepeatsExactly() async throws {
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: {
            SpeechVoice.isSystemVoiceIdentifier($0.identifier) && $0.language.hasPrefix("en")
        }) else { throw XCTSkip("No system English voice is installed.") }
        let ledger = AbandonmentLedger()
        let renderer = SystemSpeechSampleRenderer(timeout: 8, ledger: ledger)
        let first = await renderer.samples(text: "cat", ipa: nil, voiceIdentifier: voice.identifier)
        let second = await renderer.samples(text: "cat", ipa: nil, voiceIdentifier: voice.identifier)
        XCTAssertNotNil(first, "the render never ended")
        XCTAssertTrue(IPACalibration.samplesMatch(first, second))
        XCTAssertFalse(ledger.hasAbandoned)
    }

    @MainActor
    func testEdgeCaseVoicesFromSpeechExtensionsAreNeverRendered() async {
        let renderer = FakeSampleRenderer.agreeing()
        let calibrator = IPACalibrator(renderer: renderer)
        let extensionVoice = voice("en-GB", id: "com.example.speech.en-GB")
        let verdict = await calibrator.calibrate(extensionVoice).value
        XCTAssertEqual(verdict, .failed)
        XCTAssertEqual(renderer.calls, 0)
        XCTAssertFalse(calibrator.trustsTranscriptions(for: extensionVoice))
        let none = await SystemSpeechSampleRenderer(ledger: AbandonmentLedger())
            .samples(text: "cat", ipa: nil, voiceIdentifier: "com.example.speech.en-GB")
        XCTAssertNil(none)
    }

    @MainActor
    func testEdgeCaseFailedOrUncalibratableVoicesAreNotTrusted() async {
        let calibrator = IPACalibrator(renderer: FakeSampleRenderer.disagreeing(on: ["cat", "home"]))
        let samantha = voice("en-US")
        let failed = await calibrator.calibrate(samantha).value
        XCTAssertEqual(failed, .failed)
        XCTAssertFalse(calibrator.trustsTranscriptions(for: samantha))

        let renderer = FakeSampleRenderer.agreeing()
        let other = IPACalibrator(renderer: renderer)
        let karen = voice("en-AU")
        let uncalibrated = await other.calibrate(karen).value
        XCTAssertEqual(uncalibrated, .failed)
        XCTAssertEqual(renderer.calls, 0)
        XCTAssertFalse(other.trustsTranscriptions(for: karen))
    }

    // MARK: Abandoned renders

    func testEdgeCaseARenderThatDoesNotReturnInTimeIsAbandonedAndRecorded() async {
        let ledger = AbandonmentLedger()
        let release = DispatchSemaphore(value: 0)
        let samples = await AbandonableRender.samples(timeout: 0.05, ledger: ledger) { _ in
            // The system call that does not return until the test lets it (bounded so it cannot hang).
            _ = release.wait(timeout: .now() + 30)
        }
        XCTAssertNil(samples)
        XCTAssertTrue(ledger.hasAbandoned)
        release.signal()
        let next = await AbandonableRender.samples(timeout: 5, ledger: ledger) { sink in sink.finish() }
        XCTAssertNil(next, "nothing starts after an abandoned call")

        let finished = await AbandonableRender.samples(timeout: 5, ledger: AbandonmentLedger()) { sink in
            sink.append([0.5])
            sink.finish()
        }
        XCTAssertEqual(finished, [0.5])
    }

    func testEdgeCaseCancellingARunningRenderEndsTheWaitButKeepsTheCallOutstanding() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        let task = Task {
            await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
                script.block(sink)
                sink.finish()     // the call returns once released
            }
        }
        let started = await script.waitUntilStarted()
        XCTAssertTrue(started)
        task.cancel()
        let samples = await task.value
        XCTAssertNil(samples)
        XCTAssertFalse(ledger.hasAbandoned, "a cancellation alone abandons nothing")

        // A render queued behind the outstanding call starts only once that call has returned.
        let next = Task {
            await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
                script.noteStartAfterRelease()
                sink.append([0.25])
                sink.finish()
            }
        }
        script.release()
        let nextSamples = await next.value
        XCTAssertEqual(nextSamples, [0.25])
        XCTAssertEqual(script.startsBeforeRelease, 0)
        XCTAssertFalse(ledger.hasAbandoned)
    }

    func testEdgeCaseARenderCancelledBeforeItsTurnNeverStarts() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        let first = Task {
            await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
                script.block(sink)
                sink.finish()     // the call returns once released
            }
        }
        let started = await script.waitUntilStarted()
        XCTAssertTrue(started)
        let second = Task {
            await AbandonableRender.samples(timeout: 600, ledger: ledger) { _ in script.noteStartAfterRelease() }
        }
        second.cancel()
        script.release()
        _ = await first.value
        let secondSamples = await second.value
        XCTAssertNil(secondSamples)
        XCTAssertEqual(script.laterStarts, 0)
    }

    @MainActor
    func testEdgeCaseAResetDuringAHealthyRenderWaitsForItAndThenPasses() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        let renderer = ScriptedRenderer(ledger: ledger, timeout: 600) { sink, text, ipa, isFirst in
            if isFirst { script.block(sink) } else { script.noteStartAfterRelease() }
            sink.append(FakeSampleRenderer.honoured(text: text, ipa: ipa))
            sink.finish()
        }
        let calibrator = IPACalibrator(renderer: renderer)
        let daniel = voice("en-GB")
        let interrupted = calibrator.calibrate(daniel)
        let started = await script.waitUntilStarted()
        XCTAssertTrue(started)
        calibrator.reset()
        let again = calibrator.calibrate(daniel)
        _ = await interrupted.value
        script.release()
        let verdict = await again.value
        XCTAssertEqual(verdict, .passed)
        XCTAssertTrue(calibrator.trustsTranscriptions(for: daniel))
        XCTAssertFalse(ledger.hasAbandoned)
        XCTAssertEqual(script.startsBeforeRelease, 0, "no render started while the interrupted call was out")
    }

    @MainActor
    func testEdgeCaseAResetDuringARenderThatNeverReturnsSuspendsAtItsTimeOut() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        let renderer = ScriptedRenderer(ledger: ledger, timeout: 600) { sink, _, _, isFirst in
            if isFirst { script.block(sink) } else { script.noteStartAfterRelease() }
        }
        let calibrator = IPACalibrator(renderer: renderer)
        let daniel = voice("en-GB")
        let interrupted = calibrator.calibrate(daniel)
        let started = await script.waitUntilStarted()
        XCTAssertTrue(started)
        calibrator.reset()
        let again = calibrator.calibrate(daniel)
        _ = await interrupted.value
        script.fireTimeOut()     // the call's time-out, fired by hand after the reset
        let verdict = await again.value
        XCTAssertEqual(verdict, .incomplete)
        XCTAssertTrue(ledger.hasAbandoned)
        XCTAssertTrue(calibrator.isSuspended)
        XCTAssertEqual(script.laterStarts, 0, "no second render started")
        XCTAssertFalse(calibrator.trustsTranscriptions(for: daniel))
        script.release()
    }

    func testEdgeCaseTheSlotIsHeldUntilTheStartCallReturnsEvenAfterTheEnd() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        // The end buffer arrives while the start call is still executing.
        let first = await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
            sink.append([0.5])
            sink.finish()
            script.block(sink)
        }
        XCTAssertEqual(first, [0.5])
        let next = Task {
            await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
                script.noteStartAfterRelease()
                sink.append([0.25])
                sink.finish()
            }
        }
        script.release()
        let nextSamples = await next.value
        XCTAssertEqual(nextSamples, [0.25])
        XCTAssertEqual(script.startsBeforeRelease, 0, "the next call waited for the start call to return")
        XCTAssertFalse(ledger.hasAbandoned)
    }

    func testEdgeCaseAStartCallThatHangsAfterTheEndIsStillTimedOut() async {
        let ledger = AbandonmentLedger()
        let script = BlockingScript()
        let first = await AbandonableRender.samples(timeout: 600, ledger: ledger) { sink in
            sink.append([0.5])
            sink.finish()
            script.block(sink)
        }
        XCTAssertEqual(first, [0.5])
        let started = await script.waitUntilStarted()
        XCTAssertTrue(started)
        XCTAssertFalse(ledger.hasAbandoned)
        script.fireTimeOut()
        XCTAssertTrue(ledger.hasAbandoned)
        let next = await AbandonableRender.samples(timeout: 600, ledger: ledger) { _ in script.noteStartAfterRelease() }
        XCTAssertNil(next)
        XCTAssertEqual(script.laterStarts, 0)
        script.release()
    }

    func testEdgeCaseOnlyTheFirstDecisiveEventResumesTheCallerAfterTheLedger() {
        let settles = SettleLog()
        // A time-out first: the late end delivers nothing, and the abandonment is settled before the
        // caller sees its result.
        let timedOut = SampleSink { settles.append($0) }
        var results: [[Float]?] = []
        var settledBeforeResult: [Bool] = []
        timedOut.whenFinished { value in
            results.append(value)
            settledBeforeResult.append(settles.values == [true])
        }
        XCTAssertTrue(timedOut.begin())
        timedOut.timeOut()
        timedOut.append([0.5])
        timedOut.finish()
        timedOut.startReturned()
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results[0])
        XCTAssertEqual(settledBeforeResult, [true])
        XCTAssertEqual(settles.values, [true])

        // The end first, then the start call returns: one normal settle, the samples delivered once.
        let normal = SampleSink { settles.append($0) }
        var delivered: [[Float]?] = []
        normal.whenFinished { delivered.append($0) }
        XCTAssertTrue(normal.begin())
        normal.append([0.5])
        normal.finish()
        XCTAssertEqual(settles.values, [true], "no settle while the start call is still executing")
        normal.startReturned()
        normal.timeOut()
        XCTAssertEqual(delivered.count, 1)
        XCTAssertEqual(delivered[0], [0.5])
        XCTAssertEqual(settles.values, [true, false])
    }

    func testEdgeCaseARunWhoseLastCallWasAbandonedIsNotAPass() async {
        let renderer = AbandonsOnLastRender(after: FakeSampleRenderer.rendersPerVoice)
        let verdict = await IPACalibration.run(accent: .british, voiceIdentifier: "v", renderer: renderer)
        XCTAssertEqual(verdict, .incomplete)
    }

    @MainActor
    func testEdgeCaseAfterAnAbandonedRenderNothingMoreIsCalibrated() async {
        let renderer = FakeSampleRenderer.agreeing()
        renderer.abandoned = true
        let calibrator = IPACalibrator(renderer: renderer)
        XCTAssertTrue(calibrator.isSuspended)
        let verdict = await calibrator.calibrate(voice("en-GB")).value
        XCTAssertEqual(verdict, .incomplete)
        XCTAssertEqual(renderer.calls, 0)
        XCTAssertFalse(calibrator.trustsTranscriptions(for: voice("en-GB")))
    }

    // MARK: Queue, cancellation and reset

    @MainActor
    func testExpectedBehaviourCalibrationsRunOneAtATime() async {
        let renderer = PerVoiceRenderer()
        let calibrator = IPACalibrator(renderer: renderer)
        let a = calibrator.calibrate(voice("en-GB"))
        let b = calibrator.calibrate(voice("en-US"))
        let verdicts = [await a.value, await b.value]
        XCTAssertEqual(verdicts, [.passed, .passed])
        XCTAssertEqual(renderer.maxConcurrent, 1)
    }

    @MainActor
    func testEdgeCaseCancellingARunningCalibrationCommitsNothing() async {
        let gate = RenderGate()
        let calibrator = IPACalibrator(renderer: GatedSampleRenderer(gate: gate))
        let daniel = voice("en-GB")
        let task = calibrator.calibrate(daniel)
        let renderStarted = await gate.waitUntilARenderStarts()
        XCTAssertTrue(renderStarted)
        task.cancel()
        await gate.open()
        let verdict = await task.value
        XCTAssertEqual(verdict, .incomplete)
        XCTAssertNil(calibrator.verdict(for: daniel.identifier))
    }

    @MainActor
    func testEdgeCaseACalibrationCancelledWhileQueuedIsNotJoinedLater() async {
        let gate = RenderGate()
        let calibrator = IPACalibrator(renderer: GatedSampleRenderer(gate: gate))
        let daniel = voice("en-GB"), samantha = voice("en-US")
        let running = calibrator.calibrate(daniel)
        let queued = calibrator.calibrate(samantha)
        queued.cancel()
        await gate.open()
        _ = await running.value
        let cancelled = await queued.value
        XCTAssertEqual(cancelled, .incomplete)
        let again = await calibrator.calibrate(samantha).value
        XCTAssertEqual(again, .passed, "a new request runs instead of joining the cancelled task")
    }

    @MainActor
    func testEdgeCaseResetDiscardsRunningAndQueuedCalibrations() async {
        let gate = RenderGate()
        let renderer = GatedSampleRenderer(gate: gate)
        let calibrator = IPACalibrator(renderer: renderer)
        let daniel = voice("en-GB"), samantha = voice("en-US")
        let running = calibrator.calibrate(daniel)
        let queued = calibrator.calibrate(samantha)
        let renderStarted = await gate.waitUntilARenderStarts()
        XCTAssertTrue(renderStarted)
        calibrator.reset()
        await gate.open()
        _ = await running.value
        let queuedVerdict = await queued.value
        XCTAssertEqual(queuedVerdict, .incomplete)
        XCTAssertNil(calibrator.verdict(for: daniel.identifier))
        XCTAssertNil(calibrator.verdict(for: samantha.identifier))
        let renderedSamantha = await renderer.rendered(samantha.identifier)
        XCTAssertFalse(renderedSamantha, "queued work is cancelled before it starts")

        let again = await calibrator.calibrate(daniel).value
        XCTAssertEqual(again, .passed)
        XCTAssertTrue(calibrator.trustsTranscriptions(for: daniel))
    }
}

/// Agrees on every word; records how many renders overlap.
final class PerVoiceRenderer: SpeechSampleRendering, @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var _maxConcurrent = 0

    var maxConcurrent: Int { lock.withLock { _maxConcurrent } }

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        lock.withLock {
            active += 1
            _maxConcurrent = max(_maxConcurrent, active)
        }
        await Task.yield()
        lock.withLock { active -= 1 }
        return FakeSampleRenderer.honoured(text: text, ipa: ipa)
    }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        await samples(text: FakeSampleRenderer.spoken(text, ipa: ipa, on: range), ipa: nil, voiceIdentifier: voiceIdentifier)
    }
}

/// A system call a test controls: the first one blocks until released; later ones are counted, with
/// a note of whether they started before the release.
final class BlockingScript: @unchecked Sendable {
    private let lock = NSLock()
    private let started = DispatchSemaphore(value: 0)
    private let gate = DispatchSemaphore(value: 0)
    private var released = false
    private var _startsBeforeRelease = 0
    private var _laterStarts = 0

    var startsBeforeRelease: Int { lock.withLock { _startsBeforeRelease } }
    var laterStarts: Int { lock.withLock { _laterStarts } }

    private var blocked: SampleSink?

    /// Runs on the render queue: signals that the call started, then blocks until released (bounded,
    /// so a test that never releases cannot hang).
    func block(_ sink: SampleSink) {
        lock.withLock { blocked = sink }
        started.signal()
        _ = gate.wait(timeout: .now() + 30)
        lock.withLock { released = true }
    }

    /// Fires the blocked call's time-out by hand.
    func fireTimeOut() {
        lock.withLock { blocked }?.timeOut()
    }

    func noteStartAfterRelease() {
        lock.withLock {
            _laterStarts += 1
            if !released { _startsBeforeRelease += 1 }
        }
    }

    func release() { gate.signal() }

    /// True once the blocking call started; false after 30 seconds without it.
    func waitUntilStarted() async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { [started] in
                continuation.resume(returning: started.wait(timeout: .now() + 30) == .success)
            }
        }
    }
}

/// Renders through `AbandonableRender` with a scripted system call, sharing `ledger`.
struct ScriptedRenderer: SpeechSampleRendering {
    let ledger: AbandonmentLedger
    let timeout: TimeInterval
    let call: @Sendable (SampleSink, String, String?, Bool) -> Void
    private let counter = Counter()

    init(ledger: AbandonmentLedger, timeout: TimeInterval,
         call: @escaping @Sendable (SampleSink, String, String?, Bool) -> Void) {
        self.ledger = ledger
        self.timeout = timeout
        self.call = call
    }

    var hasAbandonedRenders: Bool { ledger.hasAbandoned }

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        let call = call
        let counter = counter
        return await AbandonableRender.samples(timeout: timeout, ledger: ledger) { sink in
            call(sink, text, ipa, counter.next() == 0)
        }
    }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        await samples(text: FakeSampleRenderer.spoken(text, ipa: ipa, on: range), ipa: nil, voiceIdentifier: voiceIdentifier)
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
    }
}

/// Collects settle calls from any thread.
final class SettleLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Bool] = []
    var values: [Bool] { lock.withLock { stored } }
    func append(_ timedOut: Bool) { lock.withLock { stored.append(timedOut) } }
}

/// Agrees on every word, and reports an abandoned call once its last expected render has been made.
final class AbandonsOnLastRender: SpeechSampleRendering, @unchecked Sendable {
    private let lock = NSLock()
    private let last: Int
    private var calls = 0

    init(after last: Int) { self.last = last }

    var hasAbandonedRenders: Bool { lock.withLock { calls >= last } }

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        lock.withLock { calls += 1 }
        return FakeSampleRenderer.honoured(text: text, ipa: ipa)
    }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        await samples(text: FakeSampleRenderer.spoken(text, ipa: ipa, on: range), ipa: nil, voiceIdentifier: voiceIdentifier)
    }
}
