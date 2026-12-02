import Foundation

/// What a set of passage spans was computed for. Equal only for the same accent and the exact UTF-8
/// of the text: the spans' ranges are indices into that very string, so a canonically equal string
/// with another representation does not qualify.
struct PassageSpansKey: Equatable, Sendable {
    let text: String
    let accent: EnglishAccent

    static func == (lhs: PassageSpansKey, rhs: PassageSpansKey) -> Bool {
        lhs.accent == rhs.accent && SentenceSpeech.sameRepresentation(lhs.text, rhs.text)
    }
}

/// The readings the passage button gives heteronyms inside its sentence: one span per word whose
/// reading the dictionary and the sentence settle, the rest left to the voice.
enum PassageSpans {
    /// Blocking dictionary and tagger work for one word run of a text in a language.
    typealias LookUp = @Sendable (_ run: SentenceRun, _ text: String, _ language: String) -> TokenContext

    struct Settings: Equatable {
        let accent: EnglishAccent
        let firstLanguage: String
    }

    /// Each lookup tags the sentence and reads the dictionary; limiting concurrency keeps the shared
    /// executor from being flooded.
    static let maxConcurrentLookups = 4
    /// How long a press waits for spans still being computed before it reads without them.
    static let pressWait: Duration = .milliseconds(150)
    /// Automatic reading gives spans more time to finish because nobody is waiting for press feedback.
    static let automaticWait: Duration = .milliseconds(500)

    static func waitDuration(automatic: Bool) -> Duration {
        automatic ? automaticWait : pressWait
    }

    static let systemLookUp: LookUp = { run, text, language in
        TokenContext.lookUp(run: run, in: text, language: language)
    }

    /// The key of the spans for `side` in `accent`, or nil when the side gets none: no tokenised side
    /// (over the word bound, right to left, a message card) or a language other than English.
    static func key(side: TokenisedSide?, accent: EnglishAccent) -> PassageSpansKey? {
        guard let side, HeadwordReadings.isEnglish(side.language),
              side.runs.contains(where: { $0.kind == .word }) else { return nil }
        return PassageSpansKey(text: side.text, accent: accent)
    }

    /// Checks cancellation before starting the word's lookup, even if the job was already queued.
    static func span(for run: SentenceRun, accent: EnglishAccent, lookUp: () -> TokenContext) -> SpeechTranscriptionSpan? {
        guard !Task.isCancelled, run.kind == .word else { return nil }
        let reading = SentenceSpeech.reading(word: run.text, context: lookUp(), accent: accent)
        guard let transcription = reading.transcription,
              !transcription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return SpeechTranscriptionSpan(range: run.range, transcription: transcription)
    }

    /// Spans for every word of `side` with a chosen reading, in text order. Runs the lookups at most
    /// `maxConcurrent` at a time and stops starting new ones once cancelled. Empty for a side that
    /// gets no spans.
    static func spans(
        for side: TokenisedSide,
        accent: EnglishAccent,
        maxConcurrent: Int = PassageSpans.maxConcurrentLookups,
        lookUp: @escaping LookUp = PassageSpans.systemLookUp
    ) async -> [SpeechTranscriptionSpan] {
        guard key(side: side, accent: accent) != nil else { return [] }
        let words = side.runs.filter { $0.kind == .word }
        let text = side.text
        let language = side.language
        var found: [SpeechTranscriptionSpan] = []
        await withTaskGroup(of: SpeechTranscriptionSpan?.self) { group in
            var next = 0
            func startNext() {
                guard next < words.count, !Task.isCancelled else { return }
                let run = words[next]
                next += 1
                group.addTask {
                    span(for: run, accent: accent) { lookUp(run, text, language) }
                }
            }
            for _ in 0..<max(1, maxConcurrent) { startNext() }
            while let result = await group.next() {
                if let result { found.append(result) }
                startNext()
            }
        }
        guard !Task.isCancelled else { return [] }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The passage request carrying `spans` when they belong to it: a passage of the tokenised side,
    /// whose text has exactly the representation the spans were computed on, in English. The id and
    /// the text stay as they are; the accent is fixed to the one the transcriptions are written in.
    /// Anything else returns `request` unchanged.
    static func request(
        _ request: CardSpeechRequest,
        side: TokenisedSide?,
        key: PassageSpansKey?,
        spans: [SpeechTranscriptionSpan]?
    ) -> CardSpeechRequest {
        guard case .passage(_, let spokenSide) = request.id,
              let side, side.side == spokenSide,
              let key, let spans, !spans.isEmpty,
              PassageSpans.key(side: side, accent: key.accent) == key,
              SentenceSpeech.sameRepresentation(request.text, key.text),
              HeadwordReadings.isEnglish(request.language) else { return request }
        var withSpans = request
        withSpans.spans = spans
        withSpans.accent = key.accent
        return withSpans
    }

    /// Resolves a passage after waiting against the request and accent now in effect.
    static func requestAfterWait(
        _ pressed: CardSpeechRequest,
        current: CardSpeechRequest?,
        side: TokenisedSide?,
        accent: EnglishAccent,
        key: PassageSpansKey,
        spans: [SpeechTranscriptionSpan]?
    ) -> CardSpeechRequest? {
        guard let current, pressed.id == current.id, pressed.language == current.language,
              SentenceSpeech.sameRepresentation(pressed.text, current.text) else { return nil }
        guard key.accent == accent else { return current }
        return request(current, side: side, key: key, spans: spans)
    }
}

/// Keeps the passage spans of the card on screen: computed ahead of time off the main actor, one entry
/// per card, replaced when the text or the accent changes and dropped when a new card begins.
@MainActor
final class PassageSpansStore {
    typealias Compute = @Sendable (TokenisedSide, EnglishAccent) async -> [SpeechTranscriptionSpan]

    private struct Entry {
        let cardID: UUID
        let key: PassageSpansKey
        let generation: UInt64
        var task: Task<Void, Never>?
        var spans: [SpeechTranscriptionSpan]?
    }

    private struct Waiter {
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<[SpeechTranscriptionSpan]?, Never>
        let timeout: Task<Void, Never>
    }

    private let compute: Compute
    private let now: @MainActor () -> ContinuousClock.Instant
    private let sleepUntil: @MainActor (ContinuousClock.Instant) async -> Void
    /// Whether text of a card is still what the card shows; a result for anything else is dropped.
    var isCurrent: @MainActor (_ cardID: UUID, _ text: String) -> Bool
    private var entry: Entry?
    private var generation: UInt64 = 0
    private var waiters: [UInt64: Waiter] = [:]
    private var nextWaiter: UInt64 = 0
    /// The most recently started computation, so a test can await it.
    private(set) var latestTask: Task<Void, Never>?

    init(
        compute: @escaping Compute = { await PassageSpans.spans(for: $0, accent: $1) },
        isCurrent: @escaping @MainActor (_ cardID: UUID, _ text: String) -> Bool = { _, _ in true },
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock().now },
        sleepUntil: @escaping @MainActor (ContinuousClock.Instant) async -> Void = { deadline in
            try? await ContinuousClock().sleep(until: deadline, tolerance: nil)
        }
    ) {
        self.compute = compute
        self.isCurrent = isCurrent
        self.now = now
        self.sleepUntil = sleepUntil
    }

    /// Starts computing the spans of `side` on `cardID` in `accent`, unless they are ready or under
    /// way for exactly that. A side that gets no spans drops what was kept.
    func prepare(cardID: UUID, side: TokenisedSide?, accent: EnglishAccent) {
        guard let side, let key = PassageSpans.key(side: side, accent: accent) else {
            clear()
            return
        }
        if let entry, entry.cardID == cardID, entry.key == key { return }
        clear()
        let generation = self.generation
        let compute = self.compute
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let spans = await compute(side, accent)
            guard !Task.isCancelled else { return }
            self?.finish(spans, cardID: cardID, key: key, generation: generation)
        }
        entry = Entry(cardID: cardID, key: key, generation: generation, task: task, spans: nil)
        latestTask = task
    }

    /// The spans for `key` on `cardID` when they are ready; nil while computing or for anything else.
    func spans(cardID: UUID, key: PassageSpansKey) -> [SpeechTranscriptionSpan]? {
        guard let entry, entry.cardID == cardID, entry.key == key else { return nil }
        return entry.spans
    }

    /// Whether spans for `key` on `cardID` are still being computed.
    func isComputing(cardID: UUID, key: PassageSpansKey) -> Bool {
        guard let entry, entry.cardID == cardID, entry.key == key else { return false }
        return entry.spans == nil
    }

    /// The spans for `key` on `cardID` if available before the deadline.
    func spans(
        cardID: UUID, key: PassageSpansKey, waitingUntil deadline: ContinuousClock.Instant
    ) async -> [SpeechTranscriptionSpan]? {
        guard !Task.isCancelled, now() < deadline else { return nil }
        if let ready = spans(cardID: cardID, key: key) { return ready }
        guard isComputing(cardID: cardID, key: key) else { return nil }
        nextWaiter &+= 1
        let waiter = nextWaiter
        let expected = generation
        let sleepUntil = self.sleepUntil
        let spans: [SpeechTranscriptionSpan]? = await withCheckedContinuation { continuation in
            let timeout = Task { [weak self] in
                await sleepUntil(deadline)
                self?.timeOut(waiter)
            }
            waiters[waiter] = Waiter(deadline: deadline, continuation: continuation, timeout: timeout)
        }
        // Spans of a passage that replaced this one during the wait are not its spans.
        return expected == generation ? spans : nil
    }

    /// Forgets the kept spans and stops computing them (a new card, or a side without spans).
    func clear() {
        entry?.task?.cancel()
        entry = nil
        generation &+= 1
        resumeAll(with: nil)
    }

    private func finish(_ spans: [SpeechTranscriptionSpan], cardID: UUID, key: PassageSpansKey, generation: UInt64) {
        guard generation == self.generation, var entry, entry.generation == generation else { return }
        guard isCurrent(cardID, key.text) else {
            clear()
            return
        }
        entry.spans = spans
        entry.task = nil
        self.entry = entry
        resumeAll(with: spans)
    }

    private func timeOut(_ waiter: UInt64) {
        waiters.removeValue(forKey: waiter)?.continuation.resume(returning: nil)
    }

    private func resumeAll(with spans: [SpeechTranscriptionSpan]?) {
        guard !waiters.isEmpty else { return }
        // The timeout task and the computation can both be ready when the main actor resumes.
        let arrivedAt = now()
        let pending = waiters
        waiters = [:]
        for waiter in pending.values {
            waiter.timeout.cancel()
            waiter.continuation.resume(returning: arrivedAt < waiter.deadline ? spans : nil)
        }
    }
}
