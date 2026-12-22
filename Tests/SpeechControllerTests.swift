import AVFAudio
import XCTest
@testable import GlossPop

/// Records what would be spoken; produces no sound. Tests drive the delegate events by hand.
@MainActor
final class FakeSpeechSynthesiser: SpeechSynthesising {
    struct Spoken {
        let utterance: AVSpeechUtterance
        let voice: SpeechVoice
        let token: SpeechUtteranceToken
    }

    var eventHandler: (@MainActor (SpeechSynthesisEvent) -> Void)?
    private(set) var spoken: [Spoken] = []
    private(set) var stopCount = 0

    var last: Spoken? { spoken.last }

    func speak(_ utterance: AVSpeechUtterance, voice: SpeechVoice, token: SpeechUtteranceToken) {
        spoken.append(Spoken(utterance: utterance, voice: voice, token: token))
    }

    func stop() { stopCount += 1 }

    /// Identifiers the system no longer finds.
    var missing: Set<String> = []
    func resolve(_ voice: SpeechVoice) -> ResolvedSpeechVoice? {
        missing.contains(voice.identifier) ? nil : ResolvedSpeechVoice(system: nil)
    }

    func send(_ event: SpeechSynthesisEvent) { eventHandler?(event) }
}

private enum CardRole: Hashable, Sendable {
    case headword, sentence
}

private struct TestSpeechID: Hashable, Sendable {
    let card: Int
    let role: CardRole
}

/// Holds every render until opened, and lets a test wait until one has started. Every wait is bounded:
/// after 30 seconds without `open()` the gate releases everyone (and reports that nothing started), so
/// a broken test fails instead of hanging.
actor RenderGate {
    private var isOpen = false
    private var expired = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var startedCount = 0
    private var startWaiters: [CheckedContinuation<Bool, Never>] = []
    private var renderedVoices: Set<String> = []
    private var deadline: Task<Void, Never>?

    func pass(voiceIdentifier: String) async {
        renderedVoices.insert(voiceIdentifier)
        startedCount += 1
        startWaiters.forEach { $0.resume(returning: true) }
        startWaiters.removeAll()
        if isOpen || expired { return }
        armDeadline()
        await withCheckedContinuation { waiting.append($0) }
    }

    func waitUntilARenderStarts() async -> Bool {
        if startedCount > 0 { return true }
        if expired { return false }
        armDeadline()
        return await withCheckedContinuation { startWaiters.append($0) }
    }

    func open() {
        isOpen = true
        deadline?.cancel()
        deadline = nil
        releaseAll()
    }

    func rendered(_ voiceIdentifier: String) -> Bool { renderedVoices.contains(voiceIdentifier) }

    private func armDeadline() {
        guard deadline == nil else { return }
        deadline = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            await self?.expire()
        }
    }

    private func expire() {
        expired = true
        releaseAll()
    }

    private func releaseAll() {
        waiting.forEach { $0.resume() }
        waiting.removeAll()
        startWaiters.forEach { $0.resume(returning: false) }
        startWaiters.removeAll()
    }
}

/// Agrees on every word, but only once the gate is open.
struct GatedSampleRenderer: SpeechSampleRendering {
    let gate: RenderGate

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        await gate.pass(voiceIdentifier: voiceIdentifier)
        return FakeSampleRenderer.honoured(text: text, ipa: ipa)
    }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        await samples(text: FakeSampleRenderer.spoken(text, ipa: ipa, on: range), ipa: nil, voiceIdentifier: voiceIdentifier)
    }

    func rendered(_ voiceIdentifier: String) async -> Bool { await gate.rendered(voiceIdentifier) }
}

/// Counts voice loads from any thread.
private final class LoadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var value: Int { lock.withLock { stored } }
    func count() { lock.withLock { stored += 1 } }
}

/// A mutable voice list a sendable loader can read.
private final class VoiceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [SpeechVoice]
    init(_ voices: [SpeechVoice]) { stored = voices }
    var value: [SpeechVoice] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// Parks voice reads until the test answers the first one or opens the gate for all others.
private actor LoadGate {
    let firstStarted = XCTestExpectation(description: "First voice load started")
    let secondStarted = XCTestExpectation(description: "Second voice load started")
    private var pending: [CheckedContinuation<[SpeechVoice], Never>] = []
    private var openVoices: [SpeechVoice]?
    private var inFlight = 0
    private(set) var loadCount = 0
    private(set) var peakInFlight = 0

    func next() async -> [SpeechVoice] {
        loadCount += 1
        inFlight += 1
        peakInFlight = max(peakInFlight, inFlight)
        defer { inFlight -= 1 }
        if loadCount == 1 { firstStarted.fulfill() }
        if loadCount == 2 { secondStarted.fulfill() }
        if let openVoices { return openVoices }
        return await withCheckedContinuation { pending.append($0) }
    }

    func answerFirst(with voices: [SpeechVoice]) {
        pending.removeFirst().resume(returning: voices)
    }

    func open(with voices: [SpeechVoice]) {
        openVoices = voices
        pending.forEach { $0.resume(returning: voices) }
        pending.removeAll()
    }
}

@MainActor
final class SpeechControllerTests: XCTestCase {
    private let voices = [
        SpeechVoice(identifier: "com.apple.voice.compact.en-GB.Daniel", language: "en-GB", name: "Daniel",
                    quality: .standard, isSystemDefault: true, isNovelty: false, isPersonal: false),
        SpeechVoice(identifier: "com.apple.voice.compact.en-US.Samantha", language: "en-US", name: "Samantha",
                    quality: .standard, isSystemDefault: true, isNovelty: false, isPersonal: false),
        SpeechVoice(identifier: "com.apple.voice.compact.zh-CN.Tingting", language: "zh-CN", name: "Tingting",
                    quality: .standard, isSystemDefault: true, isNovelty: false, isPersonal: false),
    ]

    private var fake: FakeSpeechSynthesiser!
    private var center: NotificationCenter!
    private var preferences = SpeechPreferences(accent: .british, rate: .normal)
    private var installed: [SpeechVoice] = []
    /// Never synthesises; fails every calibration unless a test swaps in an agreeing renderer.
    private var renderer = FakeSampleRenderer { _, _ in nil }
    /// The calibrator of the controller made last.
    private var calibrator: IPACalibrator!
    private var made: [SpeechController<TestSpeechID>] = []

    override func setUp() async throws {
        fake = FakeSpeechSynthesiser()
        center = NotificationCenter()
        preferences = SpeechPreferences(accent: .british, rate: .normal)
        installed = voices
        renderer = FakeSampleRenderer { _, _ in nil }
        made = []
    }

    /// No load or calibration a test started may outlive it.
    override func tearDown() async throws {
        for controller in made {
            await controller.latestVoiceLoad?.value
            for task in controller.latestCalibrations { _ = await task.value }
        }
        made = []
    }

    /// A controller whose voice list has been loaded from `installed`.
    private func makeController() async -> SpeechController<TestSpeechID> {
        let controller = makeUnloadedController()
        await controller.loadVoices().value
        return controller
    }

    private func makeUnloadedController(
        loader: SpeechVoiceLoader? = nil
    ) -> SpeechController<TestSpeechID> {
        let snapshot = installed
        calibrator = IPACalibrator(renderer: renderer)
        let controller = SpeechController<TestSpeechID>(
            synthesiser: fake,
            voiceLoader: loader ?? { snapshot },
            preferences: { [unowned self] in self.preferences },
            calibrator: calibrator,
            notificationCenter: center
        )
        made.append(controller)
        return controller
    }

    private let word = TestSpeechID(card: 1, role: .headword)
    private let sentence = TestSpeechID(card: 1, role: .sentence)

    private func request(_ id: TestSpeechID, _ text: String, _ language: String = "en",
                         accent: EnglishAccent? = nil, ipa: String? = nil) -> SpeechRequest<TestSpeechID> {
        SpeechRequest(id: id, text: text, language: language, accent: accent, transcription: ipa)
    }

    // MARK: Speaking and state

    func testExpectedBehaviourSpeakStartsWithTheConfiguredVoiceAndRate() async {
        preferences = SpeechPreferences(accent: .american, rate: .slow)
        let controller = await makeController()
        XCTAssertTrue(controller.speak(request(word, "  colour \n")))
        XCTAssertEqual(controller.state, .speaking(id: word, range: nil))
        XCTAssertEqual(fake.last?.voice.name, "Samantha")
        XCTAssertEqual(fake.last?.utterance.speechString, "colour")
        XCTAssertEqual(fake.last?.utterance.rate ?? 0, SpeechRate.utteranceRate(for: .slow), accuracy: 0.0001)
    }

    func testExpectedBehaviourRequestAccentOverridesTheConfiguredAccent() async {
        let controller = await makeController()
        controller.speak(request(word, "colour", accent: .american))
        XCTAssertEqual(fake.last?.voice.name, "Samantha")
        controller.speak(request(word, "colour"))
        XCTAssertEqual(fake.last?.voice.name, "Daniel")
    }

    func testExpectedBehaviourFinishAndCancelReturnToIdle() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        fake.send(.finished(fake.last!.token))
        XCTAssertEqual(controller.state, .idle)

        controller.speak(request(word, "colour"))
        fake.send(.cancelled(fake.last!.token))
        XCTAssertEqual(controller.state, .idle)
    }

    func testExpectedBehaviourNewRequestReplacesTheCurrentOneImmediately() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        let first = fake.last!.token
        controller.speak(request(sentence, "The colour faded."))
        XCTAssertEqual(fake.stopCount, 1)
        XCTAssertEqual(fake.spoken.count, 2)
        XCTAssertNotEqual(fake.last!.token, first)
        XCTAssertEqual(controller.state, .speaking(id: sentence, range: nil))
    }

    func testEdgeCaseLateCallbacksFromACancelledUtteranceAreIgnored() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        let stale = fake.last!.token
        controller.speak(request(sentence, "The colour faded."))
        let text = "The colour faded."

        fake.send(.willSpeak(stale, NSRange(location: 0, length: 3)))
        fake.send(.cancelled(stale))
        fake.send(.finished(stale))
        XCTAssertEqual(controller.state, .speaking(id: sentence, range: nil))

        fake.send(.willSpeak(fake.last!.token, NSRange(location: 4, length: 6)))
        let expected = text.range(of: "colour")
        XCTAssertEqual(controller.state, .speaking(id: sentence, range: expected))
    }

    func testEdgeCaseCallbacksAfterStopAreIgnored() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        let token = fake.last!.token
        controller.stop()
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(fake.stopCount, 1)
        fake.send(.willSpeak(token, NSRange(location: 0, length: 6)))
        XCTAssertEqual(controller.state, .idle)
    }

    func testEdgeCaseStopWhenIdleDoesNotTouchTheSynthesiser() async {
        let controller = await makeController()
        controller.stop()
        XCTAssertEqual(fake.stopCount, 0)
    }

    // MARK: Toggle

    func testExpectedBehaviourPreparingAReplacementStopsQueuedAndSpeakingUtterances() async {
        let controller = await makeController()
        for started in [false, true] {
            controller.speak(request(word, "colour"))
            let previous = fake.last!.token
            if started {
                fake.send(.started(previous))
                fake.send(.willSpeak(previous, NSRange(location: 0, length: 6)))
            }
            XCTAssertTrue(controller.isSpeaking(word))
            let stops = fake.stopCount
            let submitted = fake.spoken.count

            XCTAssertTrue(controller.beginToggle(sentence))
            XCTAssertEqual(fake.stopCount, stops + 1)
            XCTAssertEqual(fake.spoken.count, submitted)
            XCTAssertEqual(controller.state, .idle)

            fake.send(.started(previous))
            fake.send(.willSpeak(previous, NSRange(location: 0, length: 6)))
            XCTAssertEqual(controller.state, .idle)
        }
    }

    func testExpectedBehaviourPreparingTheSameRequestOnlyStopsItAndIdleCanProceed() async {
        let controller = await makeController()
        XCTAssertTrue(controller.beginToggle(word))
        XCTAssertEqual(fake.stopCount, 0)

        for started in [false, true] {
            controller.speak(request(word, "colour"))
            if started { fake.send(.started(fake.last!.token)) }
            let stops = fake.stopCount
            let submitted = fake.spoken.count
            XCTAssertFalse(controller.beginToggle(word))
            XCTAssertEqual(controller.state, .idle)
            XCTAssertEqual(fake.stopCount, stops + 1)
            XCTAssertEqual(fake.spoken.count, submitted)
        }
    }

    func testExpectedBehaviourToggleStopsTheSpeakingRequestAndReplacesAnyOther() async {
        let controller = await makeController()
        controller.toggle(request(word, "colour"))
        XCTAssertTrue(controller.isSpeaking(word))

        controller.toggle(request(sentence, "The colour faded."))
        XCTAssertTrue(controller.isSpeaking(sentence))
        XCTAssertFalse(controller.isSpeaking(word))
        XCTAssertEqual(fake.spoken.count, 2)

        controller.toggle(request(sentence, "The colour faded."))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(fake.spoken.count, 2)

        controller.toggle(request(sentence, "The colour faded."))
        XCTAssertTrue(controller.isSpeaking(sentence))
        XCTAssertEqual(fake.spoken.count, 3)
    }

    // MARK: Input hygiene

    func testEdgeCaseBlankTextIsNotSpokenAndStopsCurrentSpeech() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        XCTAssertFalse(controller.speak(request(sentence, " \n\t ")))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(fake.spoken.count, 1)
    }

    func testEdgeCaseLanguageWithoutAVoiceIsNotSpoken() async {
        let controller = await makeController()
        XCTAssertFalse(controller.canSpeak(language: "ja"))
        XCTAssertFalse(controller.speak(request(word, "こんにちは", "ja")))
        XCTAssertEqual(controller.state, .idle)
        XCTAssertTrue(fake.spoken.isEmpty)
    }

    func testEdgeCaseLongTextIsCappedAtTheModelInputBound() async {
        let controller = await makeController()
        let long = String(repeating: "a", count: RefinePrompt.maxSourceChars + 50)
        controller.speak(request(sentence, long))
        XCTAssertEqual(fake.last?.utterance.speechString.count, RefinePrompt.maxSourceChars)
    }

    // MARK: Ranges

    func testExpectedBehaviourRangesAreReportedInTheOriginalTextAfterTrimming() async {
        let controller = await makeController()
        let text = "  The colour faded.  "
        controller.speak(request(sentence, text))
        fake.send(.willSpeak(fake.last!.token, NSRange(location: 4, length: 6)))
        guard case .speaking(_, let range?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[range], "colour")
    }

    func testExpectedBehaviourSymbolsAreSpokenAsWordsAndHighlightedAsSymbols() async {
        let controller = await makeController()
        let text = " Add 2 µg of the μ sample."
        let mu = text.range(of: "μ")!
        controller.speak(SpeechRequest(id: sentence, text: text, language: "en", spans: [
            SpeechTranscriptionSpan(range: mu, transcription: "mjuː"),
        ]))
        let utterance = fake.last!.utterance
        XCTAssertEqual(utterance.speechString, "Add 2 micrograms of the mu sample.")
        let spoken = utterance.speechString as NSString
        fake.send(.willSpeak(fake.last!.token, spoken.range(of: "micrograms")))
        guard case .speaking(_, let unit?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[unit], "µg")
        fake.send(.willSpeak(fake.last!.token, spoken.range(of: "sample")))
        guard case .speaking(_, let word?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[word], "sample")
        controller.speak(request(sentence, "小于0.5的μ值", "zh-Hans"))
        XCTAssertEqual(fake.last!.utterance.speechString, "小于0.5的缪值")
    }

    func testExpectedBehaviourRangesMapCJKAndNonBMPCharacters() async {
        let controller = await makeController()
        let text = "𠮷野家的会议🙂很长"
        controller.speak(request(sentence, text, "zh-Hans"))
        let token = fake.last!.token
        let ns = text as NSString

        fake.send(.willSpeak(token, ns.range(of: "会议")))
        guard case .speaking(_, let cjk?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[cjk], "会议")

        // Half of the surrogate pair for 𠮷 widens to the whole character.
        fake.send(.willSpeak(token, NSRange(location: 1, length: 1)))
        guard case .speaking(_, let astral?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[astral], "𠮷")

        fake.send(.willSpeak(token, ns.range(of: "🙂")))
        guard case .speaking(_, let emoji?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(text[emoji], "🙂")
    }

    func testEdgeCaseUnusableRangesClearTheHighlight() async {
        let controller = await makeController()
        controller.speak(request(word, "colour"))
        let token = fake.last!.token
        for bad in [NSRange(location: NSNotFound, length: 0), NSRange(location: 40, length: 2), NSRange(location: 2, length: 0)] {
            fake.send(.willSpeak(token, bad))
            XCTAssertEqual(controller.state, .speaking(id: word, range: nil))
        }
        fake.send(.willSpeak(token, NSRange(location: 3, length: 99)))
        guard case .speaking(_, let clamped?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual("colour"[clamped], "our")
    }

    // MARK: Voices

    func testExpectedBehaviourVoicesStartEmptyAndArriveAsynchronously() async {
        let controller = makeUnloadedController()
        XCTAssertFalse(controller.hasLoadedVoices)
        XCTAssertTrue(controller.voices.isEmpty)
        XCTAssertFalse(controller.canSpeak(language: "en"))
        XCTAssertFalse(controller.speak(request(word, "colour")))
        XCTAssertTrue(fake.spoken.isEmpty)

        await controller.loadVoices().value
        XCTAssertTrue(controller.hasLoadedVoices)
        XCTAssertEqual(controller.voices.count, voices.count)
        XCTAssertTrue(controller.canSpeak(language: "en"))
    }

    func testExpectedBehaviourVoiceListReloadsOnTheSystemNotification() async {
        let kyoko = SpeechVoice(identifier: "com.apple.voice.compact.ja-JP.Kyoko", language: "ja-JP",
                                name: "Kyoko", quality: .standard, isSystemDefault: true,
                                isNovelty: false, isPersonal: false)
        let box = VoiceBox(voices)
        let controller = makeUnloadedController(loader: { box.value })
        await controller.loadVoices().value
        XCTAssertFalse(controller.canSpeak(language: "ja"))

        box.value = voices + [kyoko]
        XCTAssertFalse(controller.canSpeak(language: "ja"), "the list is cached until the system reports a change")
        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        await controller.latestVoiceLoad?.value
        XCTAssertTrue(controller.canSpeak(language: "ja"))
    }

    func testExpectedBehaviourBurstOfVoiceReloadRequestsSharesOneFollowUp() async {
        let gate = LoadGate()
        let controller = makeUnloadedController(loader: { await gate.next() })
        let first = controller.loadVoices()
        guard await XCTWaiter.fulfillment(of: [gate.firstStarted], timeout: 2) == .completed else {
            await gate.open(with: voices)
            return XCTFail("The first voice load did not start")
        }
        let requests = (0..<20).map { _ in controller.loadVoices() }

        await gate.answerFirst(with: [])
        await gate.open(with: voices)
        await first.value
        for request in requests { await request.value }

        let loadCount = await gate.loadCount
        let peakInFlight = await gate.peakInFlight
        XCTAssertEqual(loadCount, 2)
        XCTAssertEqual(peakInFlight, 1)
        XCTAssertEqual(controller.voices, voices)
    }

    func testExpectedBehaviourQueuedVoiceReloadCompletesAfterItsListIsPublished() async {
        let gate = LoadGate()
        let controller = makeUnloadedController(loader: { await gate.next() })
        controller.loadVoices()
        guard await XCTWaiter.fulfillment(of: [gate.firstStarted], timeout: 2) == .completed else {
            await gate.open(with: voices)
            return XCTFail("The first voice load did not start")
        }
        let reload = controller.loadVoices()
        let completed = XCTestExpectation(description: "Queued voice reload completed")
        let voicesAtCompletion = Task {
            await reload.value
            let published = controller.voices
            completed.fulfill()
            return published
        }

        await gate.answerFirst(with: [])
        guard await XCTWaiter.fulfillment(of: [gate.secondStarted], timeout: 2) == .completed else {
            await gate.open(with: voices)
            return XCTFail("The follow-up voice load did not start")
        }
        let whileParked = await XCTWaiter.fulfillment(of: [completed], timeout: 0.1)
        XCTAssertEqual(whileParked, .timedOut)

        await gate.open(with: voices)
        let published = await voicesAtCompletion.value
        XCTAssertEqual(published, voices)
    }

    func testExpectedBehaviourVoiceChangeNotificationBurstSharesOneFollowUp() async {
        let gate = LoadGate()
        let controller = makeUnloadedController(loader: { await gate.next() })
        controller.loadVoices()
        guard await XCTWaiter.fulfillment(of: [gate.firstStarted], timeout: 2) == .completed else {
            await gate.open(with: voices)
            return XCTFail("The first voice load did not start")
        }
        for _ in 0..<20 {
            center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        }
        let latest = controller.latestVoiceLoad

        await gate.answerFirst(with: [])
        await gate.open(with: voices)
        await latest?.value

        let loadCount = await gate.loadCount
        let peakInFlight = await gate.peakInFlight
        XCTAssertEqual(loadCount, 2)
        XCTAssertEqual(peakInFlight, 1)
        XCTAssertEqual(controller.voices, voices)
    }

    func testExpectedBehaviourCanSpeakFollowsAccentFallback() async {
        installed = voices.filter { $0.language != "en-GB" }
        let controller = await makeController()
        XCTAssertTrue(controller.canSpeak(language: "en", accent: .british))
        XCTAssertEqual(controller.voice(language: "en", accent: .british)?.name, "Samantha")
        XCTAssertTrue(controller.canSpeak(language: "zh-Hans"))
    }

    // MARK: Transcription

    private func ipa(of utterance: AVSpeechUtterance) -> (String?, NSRange) {
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        var effective = NSRange()
        let value = utterance.attributedSpeechString.attribute(key, at: 0, effectiveRange: &effective) as? String
        return (value, effective)
    }

    func testExpectedBehaviourCalibratedVoiceReceivesTheNormalisedTranscription() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        await calibrations(of: controller)
        controller.speak(request(word, "lead", ipa: "lɛd"))
        let (value, range) = ipa(of: fake.last!.utterance)
        XCTAssertEqual(value, "ˈlɛd")
        XCTAssertEqual(range, NSRange(location: 0, length: 4))
        controller.speak(request(word, "lead", accent: .american, ipa: "lid"))
        XCTAssertEqual(ipa(of: fake.last!.utterance).0, "ˈlid")
    }

    func testEdgeCaseAVoiceTheSystemNoLongerFindsIsNotSpokenAndTheListReloads() async {
        renderer = FakeSampleRenderer.agreeing()
        let loads = LoadCounter()
        let snapshot = installed
        let controller = makeUnloadedController(loader: { loads.count(); return snapshot })
        await controller.loadVoices().value
        await calibrations(of: controller)
        fake.missing = ["com.apple.voice.compact.en-GB.Daniel"]
        let spokenBefore = fake.spoken.count
        XCTAssertFalse(controller.speak(request(word, "lead", ipa: "lɛd")))
        XCTAssertEqual(controller.state, .idle)
        await controller.latestVoiceLoad?.value
        XCTAssertEqual(loads.value, 2, "a refused request starts a reload")
        XCTAssertFalse(controller.speak(request(word, "lead")))
        await controller.latestVoiceLoad?.value
        XCTAssertEqual(fake.spoken.count, spokenBefore, "no utterance goes out without a resolved voice")
        XCTAssertEqual(controller.state, .idle)
    }

    func testEdgeCaseAVoiceChangeStopsSpeechPronouncedFromATranscription() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        await calibrations(of: controller)
        controller.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertNotNil(ipa(of: fake.last!.utterance).0)
        let stops = fake.stopCount
        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        XCTAssertEqual(controller.state, .idle)
        XCTAssertEqual(fake.stopCount, stops + 1)
        await controller.latestVoiceLoad?.value

        // Plain speech is left alone.
        controller.speak(request(sentence, "The colour faded."))
        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        XCTAssertEqual(controller.state, .speaking(id: sentence, range: nil))
        await controller.latestVoiceLoad?.value
    }

    func testEdgeCaseUncalibratedOrFailedVoiceReadsThePlainText() async {
        let gate = RenderGate()
        let gated = GatedSampleRenderer(gate: gate)
        let snapshot = installed
        let pending = SpeechController<TestSpeechID>(
            synthesiser: fake, voiceLoader: { snapshot }, preferences: { [unowned self] in self.preferences },
            calibrator: IPACalibrator(renderer: gated), notificationCenter: center
        )
        made.append(pending)
        await pending.loadVoices().value
        // Calibration has started but cannot finish until the gate opens: requests are read plainly.
        pending.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertNil(ipa(of: fake.last!.utterance).0)
        await gate.open()
        await calibrations(of: pending)
        pending.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertEqual(ipa(of: fake.last!.utterance).0, "ˈlɛd")

        renderer = FakeSampleRenderer.disagreeing(on: ["cat", "time", "hair"])
        let failed = await makeController()
        await calibrations(of: failed)
        failed.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertNil(ipa(of: fake.last!.utterance).0)
        XCTAssertEqual(fake.last!.utterance.speechString, "lead")
    }

    /// Awaits the calibrations the latest voice load started, without starting any.
    private func calibrations(of controller: SpeechController<TestSpeechID>) async {
        for task in controller.latestCalibrations { _ = await task.value }
    }

    func testExpectedBehaviourLoadingVoicesStartsTheCalibrationOfTheVoicesBothAccentsUse() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        XCTAssertEqual(controller.latestCalibrations.count, 2, "Daniel and Samantha")
        await calibrations(of: controller)
        XCTAssertEqual(calibrator.verdict(for: "com.apple.voice.compact.en-GB.Daniel"), .passed)
        XCTAssertEqual(calibrator.verdict(for: "com.apple.voice.compact.en-US.Samantha"), .passed)
        XCTAssertEqual(renderer.calls, FakeSampleRenderer.rendersPerVoice * 2, "each voice once")
        controller.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertEqual(ipa(of: fake.last!.utterance).0, "ˈlɛd")

        installed = voices.filter { $0.language != "en-GB" }
        renderer = FakeSampleRenderer.agreeing()
        let single = await makeController()
        XCTAssertEqual(single.latestCalibrations.count, 1, "both accents resolve to the same voice")
        await calibrations(of: single)
    }

    func testEdgeCaseAVoiceChangeWithdrawsTrustAtOnceAndCalibratesAgain() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        await calibrations(of: controller)
        let before = renderer.calls
        XCTAssertTrue(calibrator.trustsTranscriptions(for: voices[0]))

        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        // Withdrawn before the reload has published anything, although the list itself is unchanged.
        XCTAssertFalse(calibrator.trustsTranscriptions(for: voices[0]))
        controller.speak(request(word, "lead", ipa: "lɛd"))
        XCTAssertNil(ipa(of: fake.last!.utterance).0)

        await controller.latestVoiceLoad?.value
        await calibrations(of: controller)
        XCTAssertTrue(calibrator.trustsTranscriptions(for: voices[0]))
        XCTAssertEqual(renderer.calls - before, FakeSampleRenderer.rendersPerVoice * 2, "both voices are judged again")
    }

    // MARK: Spans

    func testExpectedBehaviourSpansAreAttachedForACalibratedVoiceAndRangesStayInTheOriginalText() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        await calibrations(of: controller)
        let text = "  🙂 We record the record. "
        let verb = text.range(of: "record")!
        let noun = text.range(of: "record", options: .backwards)!
        controller.speak(SpeechRequest(id: sentence, text: text, language: "en", spans: [
            SpeechTranscriptionSpan(range: verb, transcription: "rɪˈkɔːd"),
            SpeechTranscriptionSpan(range: noun, transcription: "ˈrɛkɔːd"),
        ]))
        let attributed = fake.last!.utterance.attributedSpeechString
        XCTAssertEqual(attributed.string, "🙂 We record the record.")
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        var runs: [(String, String)] = []
        attributed.enumerateAttribute(key, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            if let value = value as? String { runs.append(((attributed.string as NSString).substring(with: range), value)) }
        }
        XCTAssertEqual(runs.map(\.0), ["record", "record"])
        XCTAssertEqual(runs.map(\.1), ["rɪ.ˈkɔd", "ˈrɛ.kɔd"])

        // The synthesiser reports ranges in the spoken string; the state maps them into the request's text.
        let spokenNoun = (attributed.string as NSString).range(of: "record", options: .backwards)
        fake.send(.willSpeak(fake.last!.token, spokenNoun))
        guard case .speaking(_, let range?) = controller.state else { return XCTFail("no range") }
        XCTAssertEqual(range, noun)
    }

    func testEdgeCaseSpansAreReadFromTheSpellingUntilTheVoiceIsCalibrated() async {
        let controller = await makeController()     // the default renderer never completes calibration
        await calibrations(of: controller)
        let text = "We record it."
        controller.speak(SpeechRequest(id: sentence, text: text, language: "en", spans: [
            SpeechTranscriptionSpan(range: text.range(of: "record")!, transcription: "rɪˈkɔːd"),
        ]))
        XCTAssertFalse(SpeechUtteranceFactory.carriesTranscription(fake.last!.utterance))
        XCTAssertEqual(fake.last!.utterance.speechString, text)
    }

    func testEdgeCaseAVoiceChangeStopsAPassageWithSpans() async {
        renderer = FakeSampleRenderer.agreeing()
        let controller = await makeController()
        await calibrations(of: controller)
        let text = "We record it."
        controller.speak(SpeechRequest(id: sentence, text: text, language: "en", spans: [
            SpeechTranscriptionSpan(range: text.range(of: "record")!, transcription: "rɪˈkɔːd"),
        ]))
        XCTAssertTrue(SpeechUtteranceFactory.carriesTranscription(fake.last!.utterance))
        center.post(name: AVSpeechSynthesizer.availableVoicesDidChangeNotification, object: nil)
        XCTAssertEqual(controller.state, .idle)
        await controller.latestVoiceLoad?.value
    }
}
