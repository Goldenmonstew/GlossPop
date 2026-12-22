import AVFAudio
import Foundation

/// Identifies one utterance across the synthesiser boundary, so callbacks from an utterance that was
/// already replaced can be told apart from the current one.
typealias SpeechUtteranceToken = UInt64

/// What the synthesiser reports about an utterance, always delivered on the main actor.
enum SpeechSynthesisEvent: Equatable, Sendable {
    case started(SpeechUtteranceToken)
    /// The UTF-16 range of the utterance's speech string about to be spoken.
    case willSpeak(SpeechUtteranceToken, NSRange)
    case finished(SpeechUtteranceToken)
    case cancelled(SpeechUtteranceToken)

    var token: SpeechUtteranceToken {
        switch self {
        case .started(let token), .willSpeak(let token, _), .finished(let token), .cancelled(let token):
            return token
        }
    }
}

/// Tracks live utterances and whether the most recently submitted one has started.
struct SpeechUtteranceRegistry<Key: Hashable> {
    enum StopAction: Equatable {
        case none, stopInPlace, discard
    }

    private var tokens: [Key: SpeechUtteranceToken] = [:]
    private var latest: (key: Key, hasStarted: Bool)?

    var count: Int { tokens.count }

    mutating func register(_ key: Key, token: SpeechUtteranceToken) {
        tokens[key] = token
        latest = (key, false)
    }

    /// Records the start of a registered utterance and returns its token.
    mutating func markStarted(_ key: Key) -> SpeechUtteranceToken? {
        guard let token = tokens[key] else { return nil }
        if latest?.key == key { latest?.hasStarted = true }
        return token
    }

    /// The token for `key`, removed when `ending`; nil for an unknown or forgotten utterance.
    mutating func token(for key: Key, ending: Bool) -> SpeechUtteranceToken? {
        guard ending else { return tokens[key] }
        if latest?.key == key { latest = nil }
        return tokens.removeValue(forKey: key)
    }

    /// Forgets every registration because stopped utterances may never report an ending.
    mutating func prepareToStop() -> StopAction {
        defer { removeAll() }
        guard let latest else { return .none }
        return latest.hasStarted ? .stopInPlace : .discard
    }

    mutating func removeAll() {
        tokens.removeAll()
        latest = nil
    }
}

/// The part of `AVSpeechSynthesizer` the controller uses.
@MainActor
protocol SpeechSynthesising: AnyObject {
    /// Receives every event, on the main actor, in the order the synthesiser produced them.
    var eventHandler: (@MainActor (SpeechSynthesisEvent) -> Void)? { get set }
    /// Speaks `utterance`, tagging its events with `token`. The utterance already carries the voice
    /// `resolve(_:)` found; `voice` is the list entry it was resolved from.
    func speak(_ utterance: AVSpeechUtterance, voice: SpeechVoice, token: SpeechUtteranceToken)
    /// Stops at once and drops anything queued.
    func stop()
    /// Looks `voice` up once; nil when the system cannot find it any more (removed since the list was
    /// loaded), in which case nothing may be spoken.
    func resolve(_ voice: SpeechVoice) -> ResolvedSpeechVoice?
}

/// A voice looked up once, so the utterance built for it is spoken by exactly that voice object.
struct ResolvedSpeechVoice {
    /// The system's voice; nil for synthesisers that do not speak through the system.
    let system: AVSpeechSynthesisVoice?

    /// Sets the voice on `utterance`.
    func bind(_ utterance: AVSpeechUtterance) {
        if let system { utterance.voice = system }
    }
}

extension SpeechSynthesising {
    func resolve(_ voice: SpeechVoice) -> ResolvedSpeechVoice? { ResolvedSpeechVoice(system: nil) }
}

/// The real synthesiser. The delegate may be called on any thread, so a separate delegate object turns
/// each callback into a sendable event and posts it to the main queue, which keeps the order.
@MainActor
final class SystemSpeechSynthesiser: SpeechSynthesising {
    var eventHandler: (@MainActor (SpeechSynthesisEvent) -> Void)?

    private var playback: (synthesizer: AVSpeechSynthesizer, relay: DelegateRelay)?

    init() {
        playback = makePlayback()
    }

    func speak(_ utterance: AVSpeechUtterance, voice: SpeechVoice, token: SpeechUtteranceToken) {
        let playback = self.playback ?? makePlayback()
        self.playback = playback
        playback.relay.register(utterance, token: token)
        playback.synthesizer.speak(utterance)
    }

    func resolve(_ voice: SpeechVoice) -> ResolvedSpeechVoice? {
        guard voice.isSystemVoice, let system = AVSpeechSynthesisVoice(identifier: voice.identifier) else { return nil }
        return ResolvedSpeechVoice(system: system)
    }

    func stop() {
        guard let playback else { return }
        switch playback.relay.prepareToStop() {
        case .none:
            return
        case .stopInPlace:
            playback.synthesizer.stopSpeaking(at: .immediate)
        case .discard:
            // Releasing the synthesiser clears speech that stopSpeaking can leave queued.
            self.playback = nil
            playback.synthesizer.stopSpeaking(at: .immediate)
            playback.synthesizer.delegate = nil
        }
    }

    private func makePlayback() -> (synthesizer: AVSpeechSynthesizer, relay: DelegateRelay) {
        let synthesizer = AVSpeechSynthesizer()
        let relay = DelegateRelay()
        relay.sink = { [weak self, weak relay] event in
            DispatchQueue.main.async { [weak self, weak relay] in
                MainActor.assumeIsolated {
                    // An event may already be queued when its relay is discarded.
                    guard let self, let relay, self.playback?.relay === relay else { return }
                    self.eventHandler?(event)
                }
            }
        }
        synthesizer.delegate = relay
        return (synthesizer, relay)
    }

    /// Maps utterances to tokens under a lock. The lookup happens inside the delegate callback, while
    /// the synthesiser still holds the utterance, so its identity cannot have been reused yet.
    private final class DelegateRelay: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var tokens = SpeechUtteranceRegistry<ObjectIdentifier>()
        private var _sink: (@Sendable (SpeechSynthesisEvent) -> Void)?

        var sink: (@Sendable (SpeechSynthesisEvent) -> Void)? {
            get { lock.withLock { _sink } }
            set { lock.withLock { _sink = newValue } }
        }

        func register(_ utterance: AVSpeechUtterance, token: SpeechUtteranceToken) {
            lock.withLock { tokens.register(ObjectIdentifier(utterance), token: token) }
        }

        func prepareToStop() -> SpeechUtteranceRegistry<ObjectIdentifier>.StopAction {
            lock.withLock { tokens.prepareToStop() }
        }

        private func token(for utterance: AVSpeechUtterance, ending: Bool) -> SpeechUtteranceToken? {
            lock.withLock {
                let key = ObjectIdentifier(utterance)
                return tokens.token(for: key, ending: ending)
            }
        }

        private func emit(_ utterance: AVSpeechUtterance, ending: Bool, _ make: (SpeechUtteranceToken) -> SpeechSynthesisEvent) {
            guard let token = token(for: utterance, ending: ending), let sink else { return }
            sink(make(token))
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
            let token = lock.withLock { tokens.markStarted(ObjectIdentifier(utterance)) }
            guard let token, let sink else { return }
            sink(.started(token))
        }

        func speechSynthesizer(
            _ synthesizer: AVSpeechSynthesizer,
            willSpeakRangeOfSpeechString characterRange: NSRange,
            utterance: AVSpeechUtterance
        ) {
            emit(utterance, ending: false) { .willSpeak($0, characterRange) }
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            emit(utterance, ending: true) { .finished($0) }
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            emit(utterance, ending: true) { .cancelled($0) }
        }
    }
}

/// Renders speech to memory. Used for silent self-checks of a voice; never plays anything.
protocol SpeechSampleRendering: Sendable {
    /// The mono samples `voiceIdentifier` produces for `text`, pronounced as `ipa` when given (the IPA
    /// attribute over the whole string). nil when the voice is missing or rendering fails or stalls.
    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]?
    /// The same, with the IPA attribute on `range` (UTF-16, in `text`) only. nil by default: a renderer
    /// that cannot render part of a text with a transcription leaves its voices unjudged.
    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]?
    /// Whether a render's system call ever ran past its time-out. Such a call may never return, so no
    /// further render should be started.
    var hasAbandonedRenders: Bool { get }
}

extension SpeechSampleRendering {
    var hasAbandonedRenders: Bool { false }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? { nil }
}

/// `AVSpeechSynthesizer.write(_:toBufferCallback:)` into memory. Each call uses its own synthesiser,
/// so a render never competes with speech the user started.
struct SystemSpeechSampleRenderer: SpeechSampleRendering {
    /// A render that has not finished by then counts as failed.
    var timeout: TimeInterval = 10
    var ledger: AbandonmentLedger = .shared

    var hasAbandonedRenders: Bool { ledger.hasAbandoned }

    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? {
        await render(voiceIdentifier: voiceIdentifier) {
            SpeechUtteranceFactory.ipaAttributed(text: text, transcription: ipa)
        }
    }

    func samples(text: String, ipa: String, on range: NSRange, voiceIdentifier: String) async -> [Float]? {
        await render(voiceIdentifier: voiceIdentifier) {
            SpeechUtteranceFactory.attributed(text: text, spans: [SpeechUtteranceSpan(range: range, transcription: ipa)])
        }
    }

    private func render(
        voiceIdentifier: String,
        utterance makeUtterance: @escaping @Sendable () -> AVSpeechUtterance
    ) async -> [Float]? {
        guard SpeechVoice.isSystemVoiceIdentifier(voiceIdentifier) else { return nil }
        return await AbandonableRender.samples(timeout: timeout, ledger: ledger) { sink in
            // Everything that calls the system, the voice lookup included, happens here inside the timed
            // region, and the one voice object found is the one the utterance speaks with.
            guard let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) else { sink.fail(); return }
            let utterance = makeUtterance()
            utterance.voice = voice
            let synthesizer = AVSpeechSynthesizer()
            let ending = RenderEnding(sink: sink)
            synthesizer.delegate = ending
            sink.keepAlive(RenderCall(synthesizer: synthesizer, ending: ending))
            synthesizer.write(utterance) { buffer in sink.append(buffer) }
        }
    }

    /// Ends a render when the synthesiser reports it finished. macOS 27 no longer closes a render with
    /// an empty buffer; its finish arrives after the last buffer, on the same queue.
    private final class RenderEnding: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
        private let sink: SampleSink

        init(sink: SampleSink) { self.sink = sink }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            sink.finish()
        }

        func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            sink.fail()
        }
    }

    /// The synthesiser and its delegate, which it holds only weakly, kept alive together.
    private final class RenderCall {
        let synthesizer: AVSpeechSynthesizer
        let ending: RenderEnding

        init(synthesizer: AVSpeechSynthesizer, ending: RenderEnding) {
            self.synthesizer = synthesizer
            self.ending = ending
        }
    }
}

/// Serialises the system calls of all renders sharing it and remembers abandoned ones, for the life
/// of the process. At most one call is outstanding at any moment: a render whose caller stopped waiting
/// (a cancellation) keeps its call outstanding until it returns or its own time-out fires, and the next
/// render starts only then. A call whose time-out fired is abandoned; after that no render starts.
final class AbandonmentLedger: @unchecked Sendable {
    static let shared = AbandonmentLedger()

    private let lock = NSLock()
    private var abandoned = false
    private var outstanding = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var hasAbandoned: Bool { lock.withLock { abandoned } }

    /// Waits until no call is outstanding and claims the slot; false when a call was abandoned, in which
    /// case nothing may start.
    func acquire() async -> Bool {
        while true {
            let state: Bool? = lock.withLock {
                if abandoned { return false }
                if !outstanding { outstanding = true; return true }
                return nil
            }
            if let state { return state }
            await withCheckedContinuation { continuation in
                let ready = lock.withLock { () -> Bool in
                    if abandoned || !outstanding { return true }
                    waiters.append(continuation)
                    return false
                }
                if ready { continuation.resume() }
            }
        }
    }

    /// Frees the slot when the call returned (`timedOut` false) or its time-out fired (true, which
    /// records the abandonment).
    func release(timedOut: Bool) {
        let woken: [CheckedContinuation<Void, Never>] = lock.withLock {
            outstanding = false
            if timedOut { abandoned = true }
            defer { waiters.removeAll() }
            return waiters
        }
        woken.forEach { $0.resume() }
    }
}

/// Runs a render whose system call might never return. The call is started on a global queue, outside
/// the awaiting task, so a cancellation or the time-out ends the wait at once; the result is then nil.
/// The call itself stays outstanding in `ledger` until it returns or its time-out fires, and only a
/// fired time-out abandons it. A render cancelled before its call started never starts it.
enum AbandonableRender {
    static func samples(
        timeout: TimeInterval,
        ledger: AbandonmentLedger,
        start: @escaping @Sendable (SampleSink) -> Void
    ) async -> [Float]? {
        guard await ledger.acquire() else { return nil }
        let sink = SampleSink { timedOut in ledger.release(timedOut: timedOut) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                sink.whenFinished { continuation.resume(returning: $0) }
                DispatchQueue.global(qos: .utility).async {
                    guard sink.begin() else { return }
                    // The time-out runs from the moment the system call starts.
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { sink.timeOut() }
                    start(sink)
                    sink.startReturned()
                }
            }
        } onCancel: {
            sink.stopWaiting()
        }
    }
}

/// One render: gathers buffers until the end, which is the empty buffer older systems send or the
/// synthesiser's finish, whichever comes first. Every transition is one
/// locked decision:
/// - the first of the end, a failure, the time-out and the caller giving up decides what the caller
///   gets (samples only for the end), and only that one resumes it;
/// - the system call settles, freeing the ledger, once both the end (or a failure) arrived and the
///   start call returned, or when the time-out fires first, which abandons it. The ledger is updated
///   before the caller resumes.
final class SampleSink: @unchecked Sendable {
    private let lock = NSLock()
    private let onSettle: @Sendable (_ timedOut: Bool) -> Void
    private var samples: [Float] = []
    private var decided = false
    private var receiver: (([Float]?) -> Void)?
    private var decision: [Float]??
    private var retained: AnyObject?
    private var ended = false
    private var returned = false
    private var settled = false

    init(onSettle: @escaping @Sendable (_ timedOut: Bool) -> Void = { _ in }) {
        self.onSettle = onSettle
    }

    /// Marks the system call as started; false when the caller already stopped waiting, in which case
    /// the call is not started and the render settles at once.
    func begin() -> Bool {
        let begun = lock.withLock { () -> Bool in
            if decided {
                settled = true
                return false
            }
            return true
        }
        if !begun { onSettle(false) }
        return begun
    }

    /// Keeps `object` (the synthesiser) alive until the call settles.
    func keepAlive(_ object: AnyObject) {
        lock.withLock { if !settled { retained = object } }
    }

    func whenFinished(_ receive: @escaping ([Float]?) -> Void) {
        let ready: [Float]?? = lock.withLock {
            if let decision { return decision }
            receiver = receive
            return nil
        }
        if let ready { receive(ready) }
    }

    func append(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        if pcm.frameLength == 0 { finish(); return }
        append(Self.floats(of: pcm))
    }

    /// Adds samples to a render still under way.
    func append(_ more: [Float]) {
        lock.withLock {
            guard !decided else { return }
            samples.append(contentsOf: more)
        }
    }

    private static func floats(of pcm: AVAudioPCMBuffer) -> [Float] {
        let n = Int(pcm.frameLength)
        if let data = pcm.floatChannelData {
            return Array(UnsafeBufferPointer(start: data[0], count: n))
        } else if let data = pcm.int16ChannelData {
            return UnsafeBufferPointer(start: data[0], count: n).map { Float($0) / 32768 }
        } else if let data = pcm.int32ChannelData {
            return UnsafeBufferPointer(start: data[0], count: n).map { Float($0) / 2_147_483_648 }
        }
        return []
    }

    /// The render ended: the caller, if this decides, gets what was gathered.
    func finish() { transition(end: true, success: true) }

    /// The call failed (no voice, for instance); the caller, if this decides, gets nil.
    func fail() { transition(end: true, success: false) }

    /// The start call returned.
    func startReturned() { transition(returned: true) }

    /// The call's time-out fired: unless it already settled, it is abandoned.
    func timeOut() { transition(timedOut: true) }

    /// The caller stopped waiting; the call, if started, stays outstanding until it settles.
    func stopWaiting() { transition() }

    private func transition(end: Bool = false, success: Bool = false, returned: Bool = false, timedOut: Bool = false) {
        typealias Outcome = (receive: (([Float]?) -> Void)?, value: [Float]?, settle: Bool?, released: AnyObject?)
        let outcome: Outcome = lock.withLock {
            if end { ended = true }
            if returned { self.returned = true }
            // Settling: both halves of a normal end, or a time-out that came first.
            var settle: Bool?
            var released: AnyObject?
            if !settled, timedOut || (ended && self.returned) {
                settled = true
                settle = timedOut
                released = retained
                retained = nil
            }
            // Deciding what the caller gets: only the first event that can decide does.
            guard !decided, end || timedOut || (!returned) else { return (nil, nil, settle, released) }
            decided = true
            let value: [Float]? = end && success ? samples : nil
            decision = .some(value)
            defer { receiver = nil }
            return (receiver, value, settle, released)
        }
        withExtendedLifetime(outcome.released) {}
        if let timedOut = outcome.settle { onSettle(timedOut) }
        outcome.receive?(outcome.value)
    }
}
