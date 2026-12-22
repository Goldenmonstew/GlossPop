import AVFAudio
import Foundation
import Observation

/// A part of a request's text to pronounce from its own transcription, such as a heteronym in a passage.
struct SpeechTranscriptionSpan: Equatable, Sendable {
    /// The part, in the request's `text`.
    var range: Range<String.Index>
    /// As `HeadwordReadings.transcription` returns it: in the notation of the request's accent.
    var transcription: String
}

/// Something the card wants read aloud.
struct SpeechRequest<ID: Hashable & Sendable>: Equatable, Sendable {
    /// Caller-defined identity, used to tell which control is speaking and to toggle it.
    var id: ID
    var text: String
    /// Content language code as `TargetLanguage` produces it (`en`, `zh-Hans`, `ja` …).
    var language: String
    /// English accent for this request; nil uses the configured accent.
    var accent: EnglishAccent?
    /// IPA transcription to pronounce instead of the spelling; nil or blank reads the text.
    var transcription: String?
    /// Parts of `text` pronounced from their own transcriptions; ignored when `transcription` is set.
    /// A span that does not qualify (outside the spoken part, empty, overlapping another, not on
    /// character boundaries, or not normalisable for the voice) is read from the spelling.
    var spans: [SpeechTranscriptionSpan]

    init(
        id: ID,
        text: String,
        language: String,
        accent: EnglishAccent? = nil,
        transcription: String? = nil,
        spans: [SpeechTranscriptionSpan] = []
    ) {
        self.id = id
        self.text = text
        self.language = language
        self.accent = accent
        self.transcription = transcription
        self.spans = spans
    }
}

enum SpeechState<ID: Hashable & Sendable>: Equatable, Sendable {
    case idle
    /// `range` is the part of the request's `text` being spoken right now (indices valid in that
    /// string), nil until the synthesiser reports one.
    case speaking(id: ID, range: Range<String.Index>?)

    var speakingID: ID? {
        if case .speaking(let id, _) = self { return id }
        return nil
    }
}

/// Produces the installed voices. Reading the system list costs tens of milliseconds or more, so the
/// controller awaits it instead of calling it on the main actor.
typealias SpeechVoiceLoader = @Sendable () async -> [SpeechVoice]

/// Reads one request at a time through a system voice and publishes what is being spoken.
///
/// The voice list starts empty and is filled by `loadVoices()`, which the app calls at launch and the
/// controller calls again when the system reports a change. `canSpeak` answers false until then, so
/// controls appear once the voices are known instead of the first card paying for the lookup.
@MainActor @Observable
final class SpeechController<ID: Hashable & Sendable> {
    private(set) var state: SpeechState<ID> = .idle
    /// The installed voices, as last loaded.
    private(set) var voices: [SpeechVoice] = []
    /// Whether a voice list has been published at least once.
    private(set) var hasLoadedVoices = false

    @ObservationIgnored private let synthesiser: any SpeechSynthesising
    @ObservationIgnored private let voiceLoader: SpeechVoiceLoader
    @ObservationIgnored private let preferences: @MainActor () -> SpeechPreferences
    @ObservationIgnored private let makeUtterance: SpeechUtteranceBuilder
    @ObservationIgnored private let calibrator: IPACalibrator
    @ObservationIgnored private var voiceObservation: NotificationObservation?
    @ObservationIgnored private var isLoadingVoices = false
    @ObservationIgnored private var voiceReloadRequested = false
    /// Completes after the latest request has been covered by a published voice list.
    @ObservationIgnored private(set) var latestVoiceLoad: Task<Void, Never>?
    /// The background calibrations started by the most recent publication.
    @ObservationIgnored private(set) var latestCalibrations: [Task<IPACalibration.Verdict, Never>] = []
    @ObservationIgnored private var nextToken: SpeechUtteranceToken = 0
    @ObservationIgnored private var current: Current?

    private struct Current {
        let token: SpeechUtteranceToken
        let id: ID
        let text: String
        let spoken: Substring
        /// What the voice was given for `spoken`.
        let form: SpokenForm
        let carriesTranscription: Bool
    }

    init(
        synthesiser: any SpeechSynthesising = SystemSpeechSynthesiser(),
        voiceLoader: @escaping SpeechVoiceLoader = { await SpeechVoice.loadInstalled() },
        preferences: @escaping @MainActor () -> SpeechPreferences = { SpeechConfig.preferences() },
        makeUtterance: @escaping SpeechUtteranceBuilder = { SpeechUtteranceFactory.utterance(for: $0) },
        calibrator: IPACalibrator? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.calibrator = calibrator ?? .shared
        self.synthesiser = synthesiser
        self.voiceLoader = voiceLoader
        self.preferences = preferences
        self.makeUtterance = makeUtterance
        synthesiser.eventHandler = { [weak self] event in self?.handle(event) }
        voiceObservation = NotificationObservation(
            center: notificationCenter,
            name: AVSpeechSynthesizer.availableVoicesDidChangeNotification
        ) { [weak self] in
            // A voice may have been replaced under the same identifier: nothing spoken during the reload
            // may carry a transcription, so trust is withdrawn before the reload starts.
            self?.calibrator.reset()
            self?.stopTranscribedSpeech()
            self?.loadVoices()
        }
    }

    /// Whether a voice exists for text of `language`; nil `accent` uses the configured accent.
    func canSpeak(language: String, accent: EnglishAccent? = nil) -> Bool {
        voice(language: language, accent: accent) != nil
    }

    /// The voice a request with these settings would use.
    func voice(language: String, accent: EnglishAccent? = nil) -> SpeechVoice? {
        SpeechVoicePolicy.voice(
            forContent: language,
            accent: accent ?? preferences().accent,
            in: voices
        )
    }

    func isSpeaking(_ id: ID) -> Bool { state.speakingID == id }

    /// Publishes the state of a displayed utterance without submitting speech.
    func setRenderingState(_ state: SpeechState<ID>) {
        guard current == nil else { return }
        self.state = state
    }

    /// Replaces whatever is being spoken with `request`. Returns false, and stops any current speech,
    /// when the request has nothing to say or no voice for its language.
    @discardableResult
    func speak(_ request: SpeechRequest<ID>) -> Bool {
        cancelCurrent()
        let settings = preferences()
        guard let spoken = SpeechText.spokenSlice(of: request.text),
              let voice = SpeechVoicePolicy.voice(
                  forContent: request.language,
                  accent: request.accent ?? settings.accent,
                  in: voices
              ) else { return false }

        let accent = request.accent ?? settings.accent
        // Looked up once and bound to the utterance. A voice the system cannot find any more would be
        // replaced by its default voice, which is not known to be the system's own: nothing is spoken,
        // and the list is reloaded so the controls catch up.
        guard let resolved = synthesiser.resolve(voice) else {
            loadVoices()
            return false
        }
        let wholeText = request.transcription?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        let form = SpokenForm(of: String(spoken), language: request.language)
        let spans = wholeText ? [] : SpeechText.utteranceSpans(request.spans, spoken: spoken, in: request.text)
        let utterance = makeUtterance(SpeechUtteranceInput(
            text: form.text,
            transcription: request.transcription,
            accent: accent,
            voice: voice,
            trustsTranscriptions: calibrator.trustsTranscriptions(for: voice),
            spans: spans.compactMap { span in
                form.spokenRange(ofSource: span.range).map { SpeechUtteranceSpan(range: $0, transcription: span.transcription) }
            }
        ))
        resolved.bind(utterance)
        utterance.rate = SpeechRate.utteranceRate(for: settings.rate)
        nextToken &+= 1
        let token = nextToken
        current = Current(token: token, id: request.id, text: request.text, spoken: spoken, form: form,
                          carriesTranscription: SpeechUtteranceFactory.carriesTranscription(utterance))
        state = .speaking(id: request.id, range: nil)
        synthesiser.speak(utterance, voice: voice, token: token)
        return true
    }

    /// Stops `request` if it is the one speaking; otherwise speaks it in place of anything else.
    func toggle(_ request: SpeechRequest<ID>) {
        if beginToggle(request.id) { speak(request) }
    }

    /// Stops any submitted utterance, including one still queued. Returns whether the new request
    /// should proceed, so callers can prepare it after stopping the old one.
    func beginToggle(_ id: ID) -> Bool {
        let shouldSpeak = !isSpeaking(id)
        stop()
        return shouldSpeak
    }

    func stop() {
        cancelCurrent()
    }

    /// Requests a fresh voice list. Requests during a load share one follow-up read, and the returned
    /// task completes after the last read is published. Publication starts background IPA calibration
    /// for the voices both English accents resolve to.
    @discardableResult
    func loadVoices() -> Task<Void, Never> {
        if isLoadingVoices, let latestVoiceLoad {
            voiceReloadRequested = true
            return latestVoiceLoad
        }

        let loader = voiceLoader
        isLoadingVoices = true
        let task = Task { [weak self] in
            while true {
                let loaded = await loader()
                guard let self else { return }
                if !self.voiceReloadRequested {
                    self.voices = loaded
                    self.hasLoadedVoices = true
                    self.latestCalibrations = self.calibrateEnglishVoices()
                }
                // Publication can synchronously trigger another request through observation.
                guard self.voiceReloadRequested else {
                    self.isLoadingVoices = false
                    return
                }
                self.voiceReloadRequested = false
            }
        }
        latestVoiceLoad = task
        return task
    }

    /// Starts (or joins) the calibration of the voices English requests would use now.
    private func calibrateEnglishVoices() -> [Task<IPACalibration.Verdict, Never>] {
        var seen = Set<String>()
        return EnglishAccent.allCases.compactMap { accent in
            guard let voice = SpeechVoicePolicy.voice(forContent: "en", accent: accent, in: voices),
                  seen.insert(voice.identifier).inserted else { return nil }
            return calibrator.calibrate(voice)
        }
    }

    /// Speech pronounced from a transcription was trusted to a voice that may have changed.
    private func stopTranscribedSpeech() {
        if current?.carriesTranscription == true { cancelCurrent() }
    }

    private func cancelCurrent() {
        guard current != nil else { return }
        current = nil
        state = .idle
        synthesiser.stop()
    }

    private func handle(_ event: SpeechSynthesisEvent) {
        guard let current, current.token == event.token else { return }
        switch event {
        case .started:
            break
        case .willSpeak(_, let reported):
            let range = SpeechText.range(of: current.form.sourceRange(ofSpoken: reported), spoken: current.spoken, in: current.text)
            state = .speaking(id: current.id, range: range)
        case .finished, .cancelled:
            self.current = nil
            state = .idle
        }
    }
}

/// A block-based notification observer that unregisters itself when released.
final class NotificationObservation: @unchecked Sendable {
    private let center: NotificationCenter
    private let token: any NSObjectProtocol

    @MainActor
    init(
        center: NotificationCenter, name: Notification.Name, queue: OperationQueue? = .main,
        handler: @escaping @MainActor () -> Void
    ) {
        self.center = center
        // The voice-change notification may be posted on any thread; the main queue makes it safe. Without a
        // queue the handler runs while the notification is being posted, which must be on the main thread.
        token = center.addObserver(forName: name, object: nil, queue: queue) { _ in
            MainActor.assumeIsolated { handler() }
        }
    }

    deinit {
        center.removeObserver(token)
    }
}
