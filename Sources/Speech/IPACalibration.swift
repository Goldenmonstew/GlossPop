import Foundation

/// Silent self-check that decides whether a voice may be given IPA input.
///
/// The normaliser is tuned to how the macOS 27 default English voices read IPA. Another system release
/// or another voice may read the same symbols differently, so a voice is trusted only after a fixed
/// set of words, rendered to memory both spelled and from their normalised dictionary transcriptions,
/// comes out the same, and a word written under another word's transcription comes out as that other
/// word. On the measured voices every such render is sample-identical to the expected spelled word.
enum IPACalibration {
    enum Verdict: String, Equatable, Sendable {
        case passed
        case failed
        /// A render returned nothing or stalled, or the run was cancelled, so the voice was not judged.
        case incomplete
    }

    /// A word with its Oxford transcriptions as the bilingual dictionary prints them. Together the set
    /// exercises every rewrite the voices need: TRAP, PRICE, SQUARE, NURSE and GOAT spellings, length
    /// marks, stress on monosyllables, syllable boundaries before a stress mark and between unstressed
    /// syllables, syllabic consonants, optional sounds, American STRUT and NEAR.
    struct Word: Equatable, Sendable {
        let text: String
        let british: String
        let american: String

        func transcription(for accent: EnglishAccent) -> String {
            accent == .british ? british : american
        }
    }

    static let words: [Word] = [
        Word(text: "cat", british: "kat", american: "kæt"),
        Word(text: "time", british: "tʌɪm", american: "taɪm"),
        Word(text: "hair", british: "hɛː", american: "hɛr"),
        Word(text: "bird", british: "bəːd", american: "bərd"),
        Word(text: "home", british: "həʊm", american: "hoʊm"),
        Word(text: "money", british: "ˈmʌni", american: "ˈməni"),
        Word(text: "about", british: "əˈbaʊt", american: "əˈbaʊt"),
        Word(text: "little", british: "ˈlɪtl", american: "ˈlɪd(ə)l"),
        Word(text: "near", british: "nɪə", american: "nɪr"),
    ]

    /// A sentence, the word in it that carries another word's transcription, and the sentence with that
    /// other word written in its place.
    static let sentenceProbe = (
        written: "The cat sat.", writtenWord: "cat",
        word: Word(text: "time", british: "tʌɪm", american: "taɪm"), spoken: "The time sat."
    )

    /// Synthesis is deterministic, so matching renders are identical; the tolerance only absorbs
    /// rounding in a non-float sample format.
    static let tolerance: Float = 1e-4

    /// The accent whose notation a voice is calibrated for, from its language; nil for other voices
    /// (en-AU, en-IE …), which are never given IPA.
    static func accent(of voice: SpeechVoice) -> EnglishAccent? {
        switch SpeechVoicePolicy.canonicalVoiceLanguage(voice.language) {
        case EnglishAccent.british.voiceLanguage: return .british
        case EnglishAccent.american.voiceLanguage: return .american
        default: return nil
        }
    }

    /// A render whose loudest sample is below this is silence, not speech.
    static let silenceFloor: Float = 1e-3

    /// A render worth comparing: some samples, all of them finite, and not silent.
    static func isUsable(_ samples: [Float]) -> Bool {
        !samples.isEmpty && samples.allSatisfy(\.isFinite) && samples.contains { abs($0) >= silenceFloor }
    }

    /// Equal length and every sample within the tolerance. Written so a NaN never counts as close.
    static func samplesMatch(_ a: [Float]?, _ b: [Float]?) -> Bool {
        guard let a, let b, isUsable(a), isUsable(b), a.count == b.count else { return false }
        for i in a.indices where !(abs(a[i] - b[i]) <= tolerance) { return false }
        return true
    }

    /// Renders the set for `voiceIdentifier` and judges it. Every probe must pass:
    /// - each word's transcription must sound exactly like the spelled word (the rewrites are right);
    /// - each word's text carrying the next word's transcription must sound like the next word and not
    ///   like the word written. The voices ignore the text under the IPA attribute, so this proves the
    ///   transcription is honoured; a voice that ignored the attribute would pass the first kind alone;
    /// - a sentence with another word's transcription on one of its words must sound exactly like the
    ///   sentence with that other word written, so transcriptions on part of a text can be trusted too.
    /// A missing, empty, silent or non-finite render leaves the voice unjudged. Renders run one after
    /// another and the check stops as soon as the verdict is certain.
    static func run(
        accent: EnglishAccent,
        voiceIdentifier: String,
        renderer: any SpeechSampleRendering,
        words: [Word] = IPACalibration.words
    ) async -> Verdict {
        guard words.count >= 2 else { return .failed }
        var transcriptions: [String] = []
        for word in words {
            guard let ipa = IPANormaliser.normalise(word.transcription(for: accent), for: accent) else { return .failed }
            transcriptions.append(ipa)
        }
        func render(_ text: String, _ ipa: String?) async -> [Float]? {
            guard !Task.isCancelled, !renderer.hasAbandonedRenders,
                  let samples = await renderer.samples(text: text, ipa: ipa, voiceIdentifier: voiceIdentifier),
                  isUsable(samples) else { return nil }
            return samples
        }
        var spelled: [[Float]] = []
        for (word, ipa) in zip(words, transcriptions) {
            guard let plain = await render(word.text, nil), let transcribed = await render(word.text, ipa) else {
                return .incomplete
            }
            if !samplesMatch(plain, transcribed) { return .failed }
            spelled.append(plain)
        }
        for i in words.indices {
            let next = (i + 1) % words.count
            guard let crossed = await render(words[i].text, transcriptions[next]) else { return .incomplete }
            if !samplesMatch(crossed, spelled[next]) || samplesMatch(crossed, spelled[i]) { return .failed }
        }
        // A transcription on one word of a sentence must be honoured there and leave the rest alone: the
        // sentence must sound exactly like the one that has the other word written in its place.
        let probe = sentenceProbe
        guard let ipa = IPANormaliser.normalise(probe.word.transcription(for: accent), for: accent) else { return .failed }
        let range = NSRange(probe.written.range(of: probe.writtenWord)!, in: probe.written)
        guard let expected = await render(probe.spoken, nil),
              let written = await render(probe.written, nil),
              !Task.isCancelled, !renderer.hasAbandonedRenders,
              let spanned = await renderer.samples(text: probe.written, ipa: ipa, on: range, voiceIdentifier: voiceIdentifier),
              isUsable(spanned) else { return .incomplete }
        if !samplesMatch(spanned, expected) || samplesMatch(spanned, written) { return .failed }
        // A call that hung after delivering its samples leaves the voice unjudged as well.
        return renderer.hasAbandonedRenders ? .incomplete : .passed
    }
}

/// Runs and remembers calibrations, one per voice for the life of the process. Nothing is kept across
/// launches: a voice is trusted only after it passed in this process.
///
/// Calibrations run one at a time at background priority. `reset()` drops every verdict and cancels
/// every queued or running calibration; a result is committed only if its task was not cancelled and
/// no reset happened since it was queued. A render cancelled by a reset keeps its system call until
/// that call returns, and the next calibration's renders wait for it; only a call that runs past its
/// time-out is abandoned, and then no further calibration runs in this process.
@MainActor
final class IPACalibrator {
    static let shared = IPACalibrator()

    private let renderer: any SpeechSampleRendering
    private var verdicts: [String: IPACalibration.Verdict] = [:]
    private var queued: [String: Task<IPACalibration.Verdict, Never>] = [:]
    /// The most recently queued calibration, which the next one waits for.
    private var queueTail: Task<Void, Never>?
    private var generation = 0

    init(renderer: any SpeechSampleRendering = SystemSpeechSampleRenderer()) {
        self.renderer = renderer
    }

    var isSuspended: Bool { renderer.hasAbandonedRenders }

    /// The verdict for a voice, nil while it has not been calibrated or is still queued.
    func verdict(for voiceIdentifier: String) -> IPACalibration.Verdict? {
        verdicts[voiceIdentifier]
    }

    /// Whether `voice` may be given IPA: only after its calibration passed in this process.
    func trustsTranscriptions(for voice: SpeechVoice) -> Bool {
        verdicts[voice.identifier] == .passed
    }

    /// Queues the calibration of `voice` unless it already has a verdict or is queued, and returns the
    /// task that yields its verdict. A voice that is not a system voice or has no calibrated accent
    /// fails at once.
    @discardableResult
    func calibrate(_ voice: SpeechVoice) -> Task<IPACalibration.Verdict, Never> {
        let id = voice.identifier
        if let verdict = verdicts[id] { return Task { verdict } }
        if let task = queued[id] { return task }
        // Only the system's own voices are ever rendered; another voice is never trusted.
        guard voice.isSystemVoice, let accent = IPACalibration.accent(of: voice) else {
            verdicts[id] = .failed
            return Task { .failed }
        }
        let renderer = renderer
        let previous = queueTail
        let generation = generation
        let task = Task { () -> IPACalibration.Verdict in
            // However the task ends, its entry goes, unless a reset has already replaced the table.
            defer { if generation == self.generation { self.queued[id] = nil } }
            await previous?.value
            guard !Task.isCancelled, !renderer.hasAbandonedRenders else { return .incomplete }
            let work = Task.detached(priority: .background) {
                await IPACalibration.run(accent: accent, voiceIdentifier: id, renderer: renderer)
            }
            let verdict = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            // Committed only when nothing invalidated it while it ran.
            if generation == self.generation, !Task.isCancelled { self.verdicts[id] = verdict }
            return verdict
        }
        queued[id] = task
        queueTail = Task { _ = await task.value }
        return task
    }

    /// Forgets every verdict and cancels every queued or running calibration, so no transcription is
    /// trusted until the voices have passed again.
    func reset() {
        generation += 1
        verdicts.removeAll()
        for task in queued.values { task.cancel() }
        queued.removeAll()
    }
}
