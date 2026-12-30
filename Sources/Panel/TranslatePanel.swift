import AppKit
import SwiftUI
import Synchronization

enum CardAction: Equatable { case none, openAccessibility, openSettings, aiDictionary, compareWords, findWordings, openScreenRecording }
enum AIDictState: Equatable { case none, loading, done, failed }
enum ResultActionErrorKind: Equatable { case copy, vocabulary, enrichment, dictionaryLink }

struct ResultActionFailure: Equatable {
    let kind: ResultActionErrorKind
    let message: String
}

struct WordCardHeadword: Equatable {
    let text: String
    let pronunciation: String
}

/// On-device instant translation shown at the top of a word/phrase card when the system dictionary
/// has no entry while the AI dictionary loads (or if it fails).
struct QuickTranslation: Equatable, Sendable {
    let text: String
    let label: String
    var isFinished: Bool
}

// Observable card state — lets instant→refine stream into the SAME card (PLAN §2.2/§2.5).
@MainActor @Observable
final class PanelModel {
    var instant: String = ""        // a message line (prompts/errors); plain results stream into `refined`
    var refined: String = ""        // refined translation; streams in, empty until refine starts
    var subtitle: String = ""
    var action: CardAction = .none
    var refining: Bool = false      // show a small spinner while refine streams
    // M3.5 input-aware structured output (sentence syntax; word/phrase entries live in aiEntry below)
    var structured: Bool = false
    var analysis: SentenceAnalysis?
    // Word/phrase lookup: a combined card = macOS system section (instant/offline) or quick on-device
    // translation + AI bilingual section.
    var systemEntry: SystemDictionary.Entry?
    var quickTranslation: QuickTranslation?
    /// Likely spellings of a word the dictionary does not have. They belong to the card: resetting it for
    /// the same request keeps them.
    var spellingSuggestions: [String] = []
    var aiEntry: DictionaryEntry?          // AI bilingual dictionary result
    var aiState: AIDictState = .none       // AI section: none / loading / done / failed
    var aiWaitingLong: Bool = false        // set after 10 s while the AI dictionary is still loading
    var aiProvenance: String = ""          // " · 云" / " · 本机" for the AI section label
    var aiNote: String = ""                // failed-state explanation (未配置 / 失败 / 暂无结果)
    /// The comparison of a word's translations, asked for with its own button below either dictionary.
    var comparison: SentenceAnalysis?
    var comparisonState: AIDictState = .none
    var comparisonProvenance: String = ""
    var comparisonNote: String = ""        // why it failed
    var essentialSubtitle: Bool = false    // failure/interruption notes must survive 简洁浮窗
    var compact: Bool                        // mirrored so an OPEN panel re-renders when toggled
    var context: PanelRequestContext?
    var copyText: String?
    var vocabularyDraft: VocabularyDraft?
    var isVocabularySaved = false
    var copyConfirmed = false
    /// The wording whose own copy button was used last; the footer button confirms only its own copy.
    var copiedWording: String?
    private(set) var copyFeedbackGeneration: UInt64 = 0
    private(set) var resultActionError: ResultActionFailure?
    /// System dictionary pronunciation groups of the headword; nil until known for this card.
    var pronunciationGroups: [PronunciationGroup]?
    /// Transcriptions of an inflected headword the dictionary files under its base form; printed only.
    var inflection: [PronunciationVariant] = []
    var scrollsHeadword = false
    @ObservationIgnored let wordCardMeasurements = WordCardViewportMeasurements()
    /// The translation once it has finished streaming; nil before that and on word cards.
    var finishedTranslation: String?
    /// After a failed or interrupted translation the card starts no automatic reading; its footer speaker still works.
    @ObservationIgnored var sentenceAutoReadFailed = false
    /// Which reading the last tapped word was spoken with ("record · verb · /rɪˈkɔːd/").
    var wordCaption: String?
    /// Whether a long source line above the translation shows in full rather than its first lines.
    var sourceExpanded = false
    @ObservationIgnored private var runsCache = SentenceRunsCache()
    /// The card whose speech this is; it outlives `context`, which a cancelled request clears first.
    @ObservationIgnored private var speechCardID: UUID?
    private let maxTokenisedWords: Int
    /// Orders speech actions so a late word lookup cannot override a newer action.
    @ObservationIgnored var speechActions = SpeechActionGeneration()
    /// Exact text of the passage request that was started on this card (see
    /// `SentenceSpeech.startedPassageText`).
    var startedPassageText: String?

    /// The side whose words can be tapped, or nil when the card shows its text plainly.
    var tokenisedSide: TokenisedSide? {
        guard let context else { return nil }
        let choice = passageChoice
        guard let picked = SentenceSpeech.tokenisedText(
            kind: context.kind,
            isWordCard: isWordCard,
            choice: choice,
            source: context.source,
            translationUnderWay: refining,
            finishedTranslation: finishedTranslation,
            hasVoice: choice.map { speech?.canSpeak(language: $0.language) ?? false } ?? false
        ) else { return nil }
        guard let runs = runs(of: picked.text, language: picked.language) else { return nil }
        return TokenisedSide(side: picked.side, language: picked.language, text: picked.text, runs: runs)
    }

    /// Tokenising runs on every render otherwise; the text only changes when a card does.
    private func runs(of text: String, language: String) -> [SentenceRun]? {
        let limit = maxTokenisedWords
        return runsCache.runs(of: text, language: language) {
            SentenceTokens.runs(of: $0, language: $1, maxWords: limit)
        }
    }

    /// The app's speech controller. Cards read it for speaking state; a new card stops it.
    @ObservationIgnored var speech: SpeechController<CardSpeechID>?
    /// Which accents the word card shows; injected so tests and rendering aids pass a fixed value.
    @ObservationIgnored var accentDisplay: () -> AccentDisplay
    var isWordCard: Bool { systemEntry != nil || quickTranslation != nil || aiState != .none }
    /// A result, one on its way, or a message; false before the first request.
    var hasContent: Bool { context != nil || !instant.isEmpty }

    /// Whether the system dictionary answered the selection with another entry's headword
    /// (e.g. "ordering" → "order").
    var systemEntryIsRedirect: Bool {
        guard let systemEntry, let context else { return false }
        let source = context.source.trimmingCharacters(in: .whitespacesAndNewlines)
        return SystemDictionary.isRedirect(headword: systemEntry.headword, from: source)
    }

    /// The word card's headword, pinned above the scroll view when space allows.
    /// Uses the trimmed selection when the system entry redirected to another headword,
    /// else the system entry's headword if present, else the AI entry's once shown,
    /// else the trimmed selection while a quick translation or AI section is shown.
    var pinnedHeadword: WordCardHeadword? {
        if let systemEntry {
            if systemEntryIsRedirect,
               let source = context?.source.trimmingCharacters(in: .whitespacesAndNewlines) {
                return WordCardHeadword(text: source, pronunciation: "")
            }
            return WordCardHeadword(text: systemEntry.headword, pronunciation: systemEntry.pronunciation)
        }
        if aiState == .done, let aiEntry {
            return WordCardHeadword(text: aiEntry.headword, pronunciation: aiEntry.pronunciation)
        }
        if quickTranslation != nil || aiState != .none,
           let source = context?.source.trimmingCharacters(in: .whitespacesAndNewlines),
           !source.isEmpty {
            return WordCardHeadword(text: source, pronunciation: "")
        }
        return nil
    }

    /// What the headword speaker buttons read, and so what auto-play reads: the pinned headword, shortened
    /// to the surname before ", " when a biography headword ("Nehru, Jawaharlal", "Cervantes, Miguel de")
    /// matches the selection under `SystemDictionary.phraseNorm`, or the trimmed selection when the pinned
    /// text is blank; nil while the card pins no headword. Lower-case variant lists ("crêpe, crepe",
    /// "naive, naïve") are spoken as pinned.
    var spokenHeadword: String? {
        guard let headword = pinnedHeadword, let context else { return nil }
        let trimmed = headword.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.first?.isUppercase == true, let comma = trimmed.range(of: ", ") {
            let surname = String(trimmed[..<comma.lowerBound])
            if SystemDictionary.phraseNorm(surname) == SystemDictionary.phraseNorm(context.source) {
                return surname.isEmpty ? nil : surname
            }
        }
        let spoken = trimmed.isEmpty ? context.source.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
        return spoken.isEmpty ? nil : spoken
    }

    /// The request automatic word reading makes on this card now, or nil when it must not read
    /// (`HeadwordReadings.shouldAutoPlay`): the headword the speaker buttons read, from the moment the card
    /// shows it, with the speaker the card draws for `readingAccent`. The caller passes the settings and
    /// what the card cannot know.
    func autoPlayRequest(
        enabled: Bool,
        isAid: Bool,
        readingAccent: EnglishAccent,
        lastAutoPlayedCardID: UUID?
    ) -> CardSpeechRequest? {
        guard let context, let groups = pronunciationGroups else { return nil }
        let headword = spokenHeadword
        let language = headword.flatMap {
            HeadwordReadings.language(sourceLanguage: context.sourceLanguage, headword: $0, groups: groups)
        }
        guard HeadwordReadings.shouldAutoPlay(
            enabled: enabled,
            isAid: isAid,
            kind: context.kind,
            isWordCard: isWordCard,
            headwordVisible: headword != nil,
            voicesReady: speech?.hasLoadedVoices ?? false,
            manualActionOnCard: speechActions.hadManualAction(on: context.cardID),
            language: language,
            groupsKnown: true,
            cardID: context.cardID,
            lastAutoPlayedCardID: lastAutoPlayedCardID
        ), let headword else { return nil }
        return HeadwordReadings.autoPlayRequest(
            cardID: context.cardID, headword: headword, groups: groups, accent: readingAccent,
            accents: HeadwordReadings.labelledAccents(in: speech?.voices ?? []), shown: accentDisplay().shownAccents
        )
    }

    /// The Cambridge Dictionary search term of this card: the headword shown (else the selection) on a word
    /// or phrase card, the selection on a sentence card that reads like a phrase ("give up"); nil when the
    /// selection cannot be an English headword, for other sentences and for a card without a context.
    /// An undetected selection ("auto") with English pronunciation groups already reads as English and
    /// also gets a link ("naïve", "jalapeño").
    var dictionaryTerm: String? {
        guard let context, let selection = CambridgeDictionaryLink.term(context.source) else { return nil }
        let hasEnglishReadings = context.sourceLanguage == "auto" && !(pronunciationGroups ?? []).isEmpty
        guard hasEnglishReadings || CambridgeDictionaryLink.looksEnglish(selection, sourceLanguage: context.sourceLanguage) else {
            return nil
        }
        switch context.kind {
        case .word, .phrase:
            return CambridgeDictionaryLink.term(spokenHeadword ?? selection) ?? selection
        case .sentence, .expression, .comparison:
            return CambridgeDictionaryLink.isPhraseLike(context.source) ? selection : nil
        }
    }

    /// Whether the AI section shows a separate headword beneath the pinned headword.
    /// True only when a system entry is present, the AI result is shown, and its headword is a different word.
    var showsAIHeadword: Bool {
        guard systemEntry != nil, let pinned = pinnedHeadword, aiState == .done, let aiEntry else { return false }
        return SystemDictionary.phraseNorm(pinned.text) != SystemDictionary.phraseNorm(aiEntry.headword)
    }

    /// Passage spans of this card, computed ahead of the passage button.
    @ObservationIgnored let passageSpans: PassageSpansStore

    /// Settings are read here only through the defaults, so tests and rendering aids can pass fixed
    /// values instead of this machine's.
    init(
        compact: Bool = PanelConfig.compact,
        accentDisplay: @escaping () -> AccentDisplay = { SpeechConfig.accentDisplay },
        passageSpans: PassageSpansStore = PassageSpansStore(),
        maxTokenisedWords: Int = SentenceTokens.maxWords
    ) {
        self.compact = compact
        self.accentDisplay = accentDisplay
        self.passageSpans = passageSpans
        self.maxTokenisedWords = maxTokenisedWords
        passageSpans.isCurrent = { [weak self] cardID, text in
            guard let self else { return false }
            return SentenceSpeech.acceptsTap(
                cardID: cardID, text: text, currentCardID: self.context?.cardID, current: self.tokenisedSide
            )
        }
    }

    /// Starts computing the passage spans of the tokenised side in `accent` unless they are kept or
    /// under way already; a card without a tokenised English side keeps none.
    func preparePassageSpans(accent: EnglishAccent) {
        guard let context else {
            passageSpans.clear()
            return
        }
        passageSpans.prepare(cardID: context.cardID, side: tokenisedSide, accent: accent)
    }

    /// The footer speaker's side and language (`PassageSpeechPolicy`: the source).
    private var passageChoice: PassageSpeechPolicy.Choice? {
        guard let context else { return nil }
        return PassageSpeechPolicy.choice(
            sourceLanguage: context.sourceLanguage, likelyLanguage: context.likelySourceLanguage
        )
    }

    /// The footer passage request of a translation card, or nil when the card offers none.
    var passageRequest: CardSpeechRequest? {
        guard !isWordCard, let context, let choice = passageChoice else { return nil }
        return PassageSpeechPolicy.request(
            cardID: context.cardID,
            choice: choice,
            source: context.source,
            finishedTranslation: finishedTranslation
        )
    }

    /// Stops what this card reads aloud, not what the other surface does: they share one voice.
    func stopOwnSpeech() {
        if let cardID = speechCardID, speech?.state.speakingID?.cardID == cardID { speech?.stop() }
        speechActions.invalidate()
    }

    func stopCardSpeech() {
        stopOwnSpeech()
        passageSpans.clear()
    }

    func beginCard(context: PanelRequestContext?) {
        stopCardSpeech()
        runsCache.clear()
        startedPassageText = nil
        if context == nil || context?.cardID != self.context?.cardID { spellingSuggestions = [] }
        self.context = context
        speechCardID = context?.cardID
        instant = ""
        refined = ""
        subtitle = ""
        action = .none
        refining = false
        structured = false
        analysis = nil
        systemEntry = nil
        quickTranslation = nil
        aiEntry = nil
        aiState = .none
        aiWaitingLong = false
        aiProvenance = ""
        aiNote = ""
        comparison = nil
        comparisonState = .none
        comparisonProvenance = ""
        comparisonNote = ""
        essentialSubtitle = false
        copyText = nil
        vocabularyDraft = nil
        isVocabularySaved = false
        copyConfirmed = false
        copiedWording = nil
        copyFeedbackGeneration &+= 1
        resultActionError = nil
        pronunciationGroups = nil
        inflection = []
        wordCaption = nil
        sourceExpanded = false
        finishedTranslation = nil
        sentenceAutoReadFailed = false
    }

    func invalidateResultActions() {
        context = nil
        copyText = nil
        vocabularyDraft = nil
        isVocabularySaved = false
        copyConfirmed = false
        copyFeedbackGeneration &+= 1
        resultActionError = nil
    }

    @discardableResult
    func applyResultActionOutcome(_ outcome: PanelResultActionOutcome, wording: String? = nil) -> UInt64 {
        switch outcome {
        case .ignored:
            break
        case .copied:
            clearResultActionError(kind: .copy)
            copyFeedbackGeneration &+= 1
            copyConfirmed = true
            copiedWording = wording
        case let .saved(saved):
            clearResultActionError(kind: .vocabulary)
            clearResultActionError(kind: .enrichment)
            isVocabularySaved = saved
        }
        return copyFeedbackGeneration
    }

    func setResultActionError(_ message: String, kind: ResultActionErrorKind) {
        if kind == .copy {
            copyFeedbackGeneration &+= 1
            copyConfirmed = false
        }
        resultActionError = ResultActionFailure(kind: kind, message: message)
    }

    func clearResultActionError(kind: ResultActionErrorKind) {
        if resultActionError?.kind == kind {
            resultActionError = nil
        }
    }
}

// Near-cursor, non-activating result panel (PLAN §5.3). Borderless + .nonactivatingPanel — M0 confirmed
// it doesn't steal focus and the source selection survives. Card updates in place via PanelModel;
// dismiss monitors are transient (installed only while visible). The card grows DOWNWARD on streaming.
@MainActor
final class TranslatePanelController: ResultSurface {
    let model = PanelModel()
    let speech: SpeechController<CardSpeechID>?
    var onDismiss: (() -> Void)?
    var onAction: ((CardAction) -> Void)?
    var onResultEvent: ((ResultCardEvent) -> Void)?
    var speechSelfTestFrames: SpeechSelfTestFrameRecorder?

    /// The look-up window while it is open: its card hangs below it instead of opening at the pointer, and
    /// the window, not the card, decides when both close.
    weak var anchorWindow: NSWindow?

    private var panel: NSPanel?
    private var hosting: NSHostingView<ResultCard>?
    private let monitorsDismissal: Bool
    private var monitors: [Any] = []
    private var escKey: HotKey?
    private let streamingRefreshClock = ContinuousClock()
    private var streamingRefreshPacer = StreamingRefreshPacer()
    private var streamingRefreshTask: Task<Void, Never>?
    private var lastStreamingResizeFinishedAt: ContinuousClock.Instant?

    init(speech: SpeechController<CardSpeechID>? = nil, monitorsDismissal: Bool = true) {
        self.speech = speech
        self.monitorsDismissal = monitorsDismissal
        model.speech = speech
    }

    /// First show for a request: set the model fields, then call this.
    func present() {
        cancelStreamingRefresh()
        model.compact = PanelConfig.compact   // pick up the Settings toggle for each new card
        model.scrollsHeadword = false
        let panel = panelInstance()
        resize(anchorTop: false)
        if anchorWindow == nil { positionNearCursor() } else { followAnchor() }
        panel.orderFrontRegardless()
        if anchorWindow != nil { removeMonitors() } else if monitorsDismissal { installDismissMonitors() }
    }

    /// Puts the card directly below the look-up window.
    func followAnchor() {
        guard let anchorWindow, let panel else { return }
        panel.setFrameOrigin(Self.origin(below: anchorWindow.frame, size: panel.frame.size))
    }

    static func origin(below anchor: NSRect, size: NSSize) -> NSPoint {
        NSPoint(x: anchor.minX, y: anchor.minY - 8 - size.height)
    }

    /// Resizes immediately, keeping the top edge fixed.
    func refresh() {
        cancelStreamingRefresh()
        resize(anchorTop: true)
    }

    func refreshWhileStreaming() {
        guard isVisible else { return }
        let clock = streamingRefreshClock
        switch streamingRefreshPacer.requestUpdate(now: clock.now, lastUpdateFinishedAt: lastStreamingResizeFinishedAt) {
        case .updateNow:
            cancelStreamingRefresh()
            resizeWhileStreaming()
        case .scheduleUpdate(let deadline):
            streamingRefreshTask = Task { @MainActor [weak self] in
                do { try await clock.sleep(until: deadline) } catch { return }
                guard !Task.isCancelled, let self,
                      self.streamingRefreshPacer.consumeScheduledUpdate(at: deadline) else { return }
                self.streamingRefreshTask = nil
                guard self.isVisible else { return }
                self.resizeWhileStreaming()
            }
        case .keepScheduledUpdate:
            break
        }
    }

    private func cancelStreamingRefresh() {
        streamingRefreshTask?.cancel()
        streamingRefreshTask = nil
        streamingRefreshPacer.cancelScheduledUpdate()
    }

    private func resizeWhileStreaming() {
        resize(anchorTop: true)
        lastStreamingResizeFinishedAt = streamingRefreshClock.now
    }

    /// Dev aid (--demo-card): keep the card up while screenshots are taken — no dismiss monitors.
    func disarmDismissForDemo() { removeMonitors() }

    func dismiss() {
        cancelStreamingRefresh()
        model.stopOwnSpeech()
        removeMonitors()
        panel?.orderOut(nil)
        onDismiss?()
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    var windowForSpeechSelfTest: NSWindow? { panel }

    // MARK: - Panel

    private func panelInstance() -> NSPanel {
        if let panel { return panel }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 64),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ResultCard(
            model: model,
            onAction: { [weak self] action in self?.onAction?(action) },
            onResultEvent: { [weak self] event in self?.onResultEvent?(event) },
            speechSelfTestFrames: speechSelfTestFrames))
        PanelChrome.configure(p, hosting: host)
        hosting = host
        panel = p
        return p
    }

    private func resize(anchorTop: Bool) {
        guard let panel, let hosting else { return }
        func fittingHeight() -> CGFloat {
            hosting.layoutSubtreeIfNeeded()
            return min(max(hosting.fittingSize.height, 56), ResultCardHeight.maximumPanel)
        }

        let idealHeight = fittingHeight()
        var height = idealHeight
        let oldTop = panel.frame.maxY
        if anchorTop, let vf = (anchorWindow?.screen ?? screenForCursor())?.visibleFrame {
            // Grow downwards from the fixed top edge, limited by the bottom of the screen. Moving the
            // panel upwards to fit the AI result made the card jump. Excess content scrolls inside the card.
            let availableHeight = max(oldTop - vf.minY, 56)
            height = min(idealHeight, availableHeight)
            if !model.scrollsHeadword, model.pinnedHeadword != nil,
               let measured = model.wordCardMeasurements.idealHeights,
               !ResultCardHeight.keepsHeadwordPinned(
                   targetPanelHeight: height, idealPanelHeight: idealHeight,
                   headwordHeight: measured.headword, scrollContentHeight: measured.scroll
               ) {
                model.scrollsHeadword = true
                height = min(fittingHeight(), availableHeight)
            }
        }
        if anchorTop, panel.isVisible {
            // Streaming growth eases instead of snapping. Top edge stays fixed, so reading
            // mid-animation maxY is stable; repeated calls retarget the same animator.
            let target = NSRect(x: panel.frame.minX, y: oldTop - height, width: 360, height: height)
            guard abs(target.height - panel.frame.height) > 0.5 else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setContentSize(NSSize(width: 360, height: height))
            if anchorTop {
                var f = panel.frame
                f.origin.y = oldTop - f.height             // keep the top edge fixed → grow downward
                panel.setFrameOrigin(f.origin)
            }
        }
    }

    private func positionNearCursor() {
        guard let panel else { return }
        let size = panel.frame.size
        let mouse = NSEvent.mouseLocation
        let screen = screenForCursor()
        var origin = NSPoint(x: mouse.x + 12, y: mouse.y - size.height - 12)
        if let vf = screen?.visibleFrame {
            // FLIP to the other side of the cursor when there's no room (like system popovers), instead of
            // clamping the card ONTO the cursor/selection.
            if origin.y < vf.minY { origin.y = mouse.y + 12 }
            if origin.x + size.width > vf.maxX { origin.x = mouse.x - size.width - 12 }
            origin.x = min(max(origin.x, vf.minX), vf.maxX - size.width)
            origin.y = min(max(origin.y, vf.minY), vf.maxY - size.height)
        }
        panel.setFrameOrigin(origin)
    }

    private func screenForCursor() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    }

    // MARK: - Transient dismiss monitors (Esc + outside click)

    private func installDismissMonitors() {
        removeMonitors()
        // Outside click OR scrolling the page behind dismisses — exactly the system Look Up behaviour.
        // (Global monitors never see events delivered to our own panel, so scrolling INSIDE the card is safe.)
        let outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
            self?.dismiss()
        }
        // GlossPop's own windows send theirs here instead; the card itself is a panel.
        let ownWindowClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            if let window = event.window, !(window is NSPanel) { self?.dismiss() }
            return event
        }
        let localEsc = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            // Esc while the card or one of GlossPop's windows has the keyboard, unless an input method wants it.
            guard event.keyCode == 53, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
                  (event.window?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            self?.dismiss()
            return nil
        }
        monitors = [outsideClick, ownWindowClick, localEsc].compactMap { $0 }
        // The card never has the keyboard, so in other apps Esc is a hotkey while it is open. It must not reach the
        // app as well: an input method, Find bar or dialog there would act on it.
        escKey = HotKey(escape: { [weak self] in self?.dismiss() })
    }

    private func removeMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
        escKey = nil
    }
}

// MARK: - Card

enum ResultCardHeight {
    static let maximumPanel: CGFloat = 520
    static let maximumScrollViewport: CGFloat = 440
    static let wordCardSpacing: CGFloat = 6

    static func keepsHeadwordPinned(
        targetPanelHeight: CGFloat, idealPanelHeight: CGFloat, headwordHeight: CGFloat, scrollContentHeight: CGFloat
    ) -> Bool {
        if targetPanelHeight >= idealPanelHeight { return true }
        let idealScrollHeight = min(scrollContentHeight, maximumScrollViewport - headwordHeight - wordCardSpacing)
        let visibleScrollHeight = idealScrollHeight - (idealPanelHeight - targetPanelHeight)
        return visibleScrollHeight >= min(scrollContentHeight, 60)
    }
}

@MainActor
final class WordCardViewportMeasurements {
    // Layout writes these heights from a nonisolated callback before resize reads them.
    private nonisolated let heights = Mutex<(headword: CGFloat, scroll: CGFloat)?>(nil)

    var idealHeights: (headword: CGFloat, scroll: CGFloat)? {
        heights.withLock { $0 }
    }

    nonisolated func record(headword: CGFloat, scroll: CGFloat) {
        heights.withLock { $0 = (headword, scroll) }
    }
}

/// Allocates the viewport height after measuring the headword at its full height.
struct WordCardViewport: Layout {
    var measurements: WordCardViewportMeasurements? = nil

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let headword = subviews[0].sizeThatFits(.init(width: proposal.width, height: nil))
        let scroll = subviews[1].sizeThatFits(.init(width: headword.width, height: nil))
        measurements?.record(headword: headword.height, scroll: scroll.height)
        let idealHeight = headword.height + ResultCardHeight.wordCardSpacing + scroll.height
        let availableHeight = proposal.height ?? idealHeight
        let height = min(idealHeight, availableHeight, ResultCardHeight.maximumScrollViewport)
        return CGSize(width: headword.width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let headwordProposal = ProposedViewSize(width: bounds.width, height: nil)
        let scrollOffset = subviews[0].sizeThatFits(headwordProposal).height + ResultCardHeight.wordCardSpacing
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: headwordProposal)
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + scrollOffset), anchor: .topLeading,
            proposal: .init(width: bounds.width, height: max(0, bounds.height - scrollOffset))
        )
    }
}

struct ResultCard: View {
    let model: PanelModel
    let onAction: (CardAction) -> Void
    let onResultEvent: (ResultCardEvent) -> Void
    let speechSelfTestFrames: SpeechSelfTestFrameRecorder?

    var body: some View {
        if let speechSelfTestFrames {
            card.recordSpeechSelfTestFrames(in: speechSelfTestFrames, cardID: model.context?.cardID)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            ResultCardNote(model: model)
            ScrollViewReader { proxy in
                viewport.onChange(of: model.aiState) {
                    if model.aiState == .done, model.systemEntry != nil {
                        // A long system entry can hide the AI section below the fold. Bring it into view
                        // when the result arrives so the user sees it. Defer one tick and scroll without animation
                        // because animating the scroll during the panel resize made the card bounce.
                        DispatchQueue.main.async { proxy.scrollTo("aiSection", anchor: .top) }
                    }
                }
                .onChange(of: model.comparisonState) {
                    guard model.comparisonState != .none else { return }
                    DispatchQueue.main.async { proxy.scrollTo("comparison", anchor: .top) }
                }
            }
            // provenance + spinner always visible
            ResultCardFooter(model: model, onAction: onAction, onResultEvent: onResultEvent)
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
        // chrome (blur/glass + corner) now lives on the WINDOW (NSGlassEffectView / NSVisualEffectView) —
        // a SwiftUI material here can't sample behind the window and double-draws over the real one
    }

    @ViewBuilder private var viewport: some View {
        let headword = model.pinnedHeadword
        // Keep the headword and its speaker buttons above the scroll view so they stay visible
        // when scrolling to the AI section. The headword scrolls with the content if too little
        // height remains for the scroll area.
        if let headword, !model.scrollsHeadword {
            WordCardViewport(measurements: model.wordCardMeasurements) {
                PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: onResultEvent)
                scrollingContent()
            }
            .clipped()
        } else {
            scrollingContent(headword: headword)
        }
    }

    private func scrollingContent(headword: WordCardHeadword? = nil) -> some View {
        let content = ResultCardContent(model: model, onResultEvent: onResultEvent)
        // Only the content scrolls. The footer stays pinned.
        return ScrollView {
            if let headword {
                VStack(alignment: .leading, spacing: ResultCardHeight.wordCardSpacing) {
                    PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: onResultEvent)
                    content
                }
            } else {
                content
            }
        }
        // Hide the bulky legacy scroller, as in Apple's Look Up popover. Wheel and trackpad scrolling still work.
        .scrollIndicators(.never)
        .frame(width: 332)
        .frame(maxHeight: ResultCardHeight.maximumScrollViewport)
    }
}

/// Says what the card shows when that is not the selection.
struct ResultCardNote: View {
    @Environment(\.cardStyle) private var cardStyle
    let model: PanelModel

    var body: some View {
        if let note = model.context?.sourceNote {
            Text(note).font(cardStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The scrolling part of the result card, separate so the rendering aids can draw it without a
/// scroll view.
struct ResultCardContent: View {
    @Environment(\.cardStyle) private var cardStyle
    let model: PanelModel
    let onResultEvent: (ResultCardEvent) -> Void

    var body: some View {
        let tokenised = model.isWordCard ? nil : model.tokenisedSide
        let tokenisedTranslation = tokenised.flatMap { $0.side == .translation ? tokens($0) : nil }
        VStack(alignment: .leading, spacing: 8) {
            if model.isWordCard {
                spellings
                WordPhraseCard(model: model, onResultEvent: onResultEvent)
            } else {
                if let tokenised, tokenised.side == .source {
                    tokens(tokenised)
                }
                if model.structured, let analysis = model.analysis {
                    SentenceCard(analysis: analysis, translation: tokenisedTranslation)
                    if !analysis.alternatives.isEmpty, let cardID = model.context?.cardID {
                        Divider()
                        WordingList(
                            wordings: analysis.alternatives,
                            copied: model.copyConfirmed ? model.copiedWording : nil,
                            onCopy: { onResultEvent(.copyWording(cardID: cardID, text: $0)) }
                        )
                    }
                } else {
                    plainBody(translation: tokenisedTranslation)
                }
                spellings   // after the message that the word is missing
            }
        }
        .textSelection(.enabled)   // the WHOLE card is copyable, not a lucky subset
        .cardWidth(cardStyle)
    }

    @ViewBuilder private var spellings: some View {
        if !model.spellingSuggestions.isEmpty, let cardID = model.context?.cardID {
            SpellingSuggestions(suggestions: model.spellingSuggestions) {
                onResultEvent(.lookUp(cardID: cardID, text: $0))
            }
        }
    }

    private func tokens(_ side: TokenisedSide) -> TokenisedTextView? {
        guard let context = model.context else { return nil }
        return TokenisedTextView(
            side: side,
            cardID: context.cardID,
            style: side.side == .source ? .source : .translation,
            speech: model.speech,
            passageText: model.startedPassageText,
            caption: model.wordCaption,
            onTap: { run in onResultEvent(.tapWord(cardID: context.cardID, side: side.side, run: run)) },
            collapse: side.side == .source ? .source(isExpanded: model.sourceExpanded) : nil,
            onToggleCollapse: { onResultEvent(.toggleSource(cardID: context.cardID)) }
        )
    }

    private var showsInlineLoader: Bool { ResultCardFooter.showsInlineLoader(model) }

    @ViewBuilder private func plainBody(translation: TokenisedTextView?) -> some View {
        if showsInlineLoader {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                if !model.compact {
                    Text("Translating…").font(cardStyle.callout).foregroundStyle(.secondary)
                }
            }
        } else if !model.refined.isEmpty {
            if let translation {
                translation
            } else {
                Text(model.refined).font(cardStyle.body).fixedSize(horizontal: false, vertical: true)
            }
            if !model.instant.isEmpty {
                Text(model.instant).font(cardStyle.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(model.instant).font(cardStyle.body).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Provenance line, spinner, card action and the result buttons.
struct ResultCardFooter: View {
    @Environment(\.cardStyle) private var cardStyle
    let model: PanelModel
    let onAction: (CardAction) -> Void
    let onResultEvent: (ResultCardEvent) -> Void

    /// Nothing has arrived yet → show the loader on the FIRST content line, not buried in the footer
    /// (user feedback: a long sentence request looked like an empty box with a tiny corner spinner).
    static func showsInlineLoader(_ model: PanelModel) -> Bool {
        model.refining && model.refined.isEmpty && model.instant.isEmpty
    }

    private var actionTitle: String? {
        switch model.action {
        case .openAccessibility, .openSettings: return String(localized: "Open Settings")
        case .aiDictionary: return String(localized: "Explain with AI")
        case .compareWords: return String(localized: "Compare Words")
        case .findWordings: return String(localized: "Other Wordings")
        case .openScreenRecording: return String(localized: "Open Settings")
        case .none: return nil
        }
    }

    /// The passage button's request, when a voice exists for its language.
    private var passageRequest: CardSpeechRequest? {
        guard let speech = model.speech, let request = model.passageRequest,
              speech.canSpeak(language: request.language) else { return nil }
        return request
    }

    private var confirmsCopy: Bool { model.copyConfirmed && model.copiedWording == nil }

    private var hasResultActions: Bool {
        model.context != nil && (
            model.copyText != nil || model.vocabularyDraft != nil || passageRequest != nil
                || model.dictionaryTerm != nil
        )
    }

    /// The card carries an actual RESULT (vs a message/error card whose guidance lives in the subtitle).
    private var hasResultContent: Bool {
        model.isWordCard || (model.structured && model.analysis != nil) || !model.refined.isEmpty
    }
    /// 简洁浮窗: hide the provenance/hint line on result cards only — message cards keep their guidance,
    /// and failure/interruption notes (essentialSubtitle) always show even on a result card.
    /// `refining` counts as a result card too: the initial "… 翻译中…" line is exactly the hint the user
    /// opted out of — the footer keeps its spinner, so the card still visibly works (user feedback).
    private var showSubtitle: Bool {
        !(model.compact && (hasResultContent || model.refining) && !model.essentialSubtitle)
    }

    var body: some View {
        // The footer spinner is redundant while the inline first-line loader is up; compact result cards
        // with nothing else to show get no footer row at all.
        let footerSpinner = model.refining && !Self.showsInlineLoader(model)
        if showSubtitle || model.resultActionError != nil || footerSpinner || actionTitle != nil || hasResultActions {
            HStack(spacing: 8) {
                if let resultActionError = model.resultActionError {
                    Text(resultActionError.message)
                        .font(cardStyle.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if showSubtitle {
                    Text(model.subtitle)
                        .font(cardStyle.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if footerSpinner { ProgressView().controlSize(.mini) }
                Spacer()
                if let actionTitle {
                    let action = model.action
                    Button(actionTitle) { onAction(action) }
                        .controlSize(.small)
                }
                if let request = passageRequest {
                    let readsSource = request.id == .passage(card: request.id.cardID, side: .source)
                    SpeakerButton(
                        isSpeaking: model.speech?.isSpeaking(request.id) ?? false,
                        title: readsSource
                            ? String(localized: "Listen to the Original")
                            : String(localized: "Listen to the Translation")
                    ) {
                        onResultEvent(.toggleSpeech(request))
                    }
                    .recordSpeechSelfTestFrame(.passage)
                }
                if let context = model.context, model.copyText != nil {
                    Button {
                        onResultEvent(.copy(cardID: context.cardID))
                    } label: {
                        Image(systemName: confirmsCopy ? "checkmark" : "doc.on.doc")
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(confirmsCopy ? Color.accentColor : .secondary)
                    .help(String(localized: "Copy Result"))
                    .accessibilityLabel(String(localized: "Copy Result"))
                }
                if let context = model.context, model.vocabularyDraft != nil {
                    let title = model.isVocabularySaved
                        ? String(localized: "Remove from Vocabulary")
                        : String(localized: "Save to Vocabulary")
                    Button {
                        onResultEvent(
                            .setSaved(
                                cardID: context.cardID,
                                saved: !model.isVocabularySaved
                            )
                        )
                    } label: {
                        Image(systemName: model.isVocabularySaved ? "bookmark.fill" : "bookmark")
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.isVocabularySaved ? Color.accentColor : .secondary)
                    .help(title)
                    .accessibilityLabel(title)
                }
                if let context = model.context, model.dictionaryTerm != nil {
                    let title = String(localized: "Open in Cambridge Dictionary")
                    Button {
                        onResultEvent(.openDictionary(cardID: context.cardID))
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(title)
                    .accessibilityLabel(title)
                }
            }
        }
    }
}

// MARK: - Input-aware cards (M3.5)

struct DictionaryCard: View {
    @Environment(\.cardStyle) private var cardStyle
    let entry: DictionaryEntry
    var showsHeadword = true
    // Drop placeholder entries the model echoes from the schema (empty phrase+meaning rendered as a stray ":").
    private var idioms: [Idiom] { entry.idioms.filter { !$0.phrase.isEmpty || !$0.meaning.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsHeadword {
                HeadwordHeader(headword: entry.headword, pronunciation: entry.pronunciation)
            }
            ForEach(Array(entry.senses.enumerated()), id: \.offset) { _, sense in
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if !sense.partOfSpeech.isEmpty {
                            Text(sense.partOfSpeech).font(cardStyle.caption2).padding(.horizontal, 5).padding(.vertical, 1)
                                .background(.quaternary, in: Capsule())
                        }
                        Text(sense.translation).font(cardStyle.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    // Only show the definition when it adds something beyond the translation (no duplicate line).
                    if !sense.definition.isEmpty, sense.definition != sense.translation {
                        Text(sense.definition).font(cardStyle.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(sense.examples.filter { !$0.source.isEmpty || !$0.target.isEmpty }.prefix(2).enumerated()), id: \.offset) { _, ex in
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("·").font(cardStyle.caption).foregroundStyle(.secondary)
                            Text([ex.source, ex.target].filter { !$0.isEmpty }.joined(separator: " — "))
                                .font(cardStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if sense.synonyms.contains(where: { !$0.isEmpty }) {
                        Text("≈ " + sense.synonyms.filter { !$0.isEmpty }.joined(separator: ", "))
                            .font(cardStyle.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !idioms.isEmpty {
                Divider()
                ForEach(Array(idioms.enumerated()), id: \.offset) { _, idiom in
                    Text(keyValue(idiom.phrase, idiom.meaning))
                        .font(cardStyle.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// "Did you mean" and the likely spellings of a word the dictionary does not have, each a link that looks
/// it up. They wrap like running text.
struct SpellingSuggestions: View {
    @Environment(\.cardStyle) private var cardStyle
    let suggestions: [String]
    let onChoose: (String) -> Void

    var body: some View {
        TokenFlowLayout(lineSpacing: 4) {
            Text("Did you mean").foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { suggestion in
                Text("  ").layoutValue(key: TokenFlowLayout.RoleKey.self, value: .space)
                Button { onChoose(suggestion) } label: {
                    Text(suggestion).foregroundStyle(Color(nsColor: .linkColor))
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)
                .help(String(localized: "Look up “\(suggestion)”"))
            }
        }
        .font(cardStyle.callout)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// Word/phrase: macOS system section (instant/offline) or quick on-device translation on top,
// AI bilingual section below (loading→result/fail). The top section is NEVER replaced by AI.
struct WordPhraseCard: View {
    @Environment(\.cardStyle) private var cardStyle
    let model: PanelModel
    let onResultEvent: (ResultCardEvent) -> Void

    var body: some View {
        let hasTopSection = model.systemEntry != nil || model.quickTranslation != nil
        VStack(alignment: .leading, spacing: 8) {
            if let sys = model.systemEntry {
                let isRedirect = model.systemEntryIsRedirect
                SystemDictionaryCard(entry: sys, showsHeadword: isRedirect, headwordPrefix: isRedirect ? "→ " : "")
            } else if let quick = model.quickTranslation {
                VStack(alignment: .leading, spacing: 2) {
                    Text(quick.text)
                        .font(cardStyle.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if !model.compact {
                        Text(quick.label)
                            .font(cardStyle.caption2)
                            .foregroundStyle(.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if model.aiState != .none {
                if hasTopSection { Divider() }
                Group {
                    switch model.aiState {
                    case .loading:
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            if model.aiWaitingLong {
                                Text("Still waiting for the AI dictionary…")
                                    .font(cardStyle.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if !model.compact, model.subtitle.isEmpty {
                                // Compact mode shows the spinner alone until the request runs long; so does a
                                // footer that already says the AI dictionary is being asked.
                                Text("Loading the AI dictionary…").font(cardStyle.caption).foregroundStyle(.secondary)
                            }
                        }
                    case .failed:   // say WHY (未配置 / 失败 / 暂无结果), not a uniform shrug
                        Text(model.aiNote.isEmpty ? String(localized: "AI: no result") : model.aiNote)
                            .font(cardStyle.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    case .done:
                        if let ai = model.aiEntry {
                            VStack(alignment: .leading, spacing: 6) {
                                if hasTopSection, !model.compact {   // 简洁浮窗 hides the section label
                                    Text("AI dictionary\(model.aiProvenance)").font(cardStyle.caption2).foregroundStyle(.tertiary)
                                }
                                DictionaryCard(entry: ai, showsHeadword: model.showsAIHeadword)
                            }
                        }
                    case .none: EmptyView()
                    }
                }
                .id("aiSection")   // scroll anchor — the appended AI result must be brought into view
            }
            if model.comparisonState != .none {
                Divider()
                comparison.id("comparison")
            }
        }
    }
}

private extension WordPhraseCard {
    @ViewBuilder var comparison: some View {
        switch model.comparisonState {
        case .loading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                if !model.compact {
                    Text("Comparing words…").font(cardStyle.caption).foregroundStyle(.secondary)
                }
            }
        case .failed:
            Text(model.comparisonNote).font(cardStyle.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .done:
            if let comparison = model.comparison, let cardID = model.context?.cardID {
                VStack(alignment: .leading, spacing: 8) {
                    if !model.compact {
                        Text("Which word to use\(model.comparisonProvenance)").font(cardStyle.caption2).foregroundStyle(.tertiary)
                    }
                    ForEach(Array(comparison.notes.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, note in
                        Text(note).font(cardStyle.callout).fixedSize(horizontal: false, vertical: true)
                    }
                    WordingList(
                        wordings: comparison.alternatives,
                        copied: model.copyConfirmed ? model.copiedWording : nil,
                        onCopy: { onResultEvent(.copyWording(cardID: cardID, text: $0)) }
                    )
                }
            }
        case .none: EmptyView()
        }
    }
}

struct SystemDictionaryCard: View {
    @Environment(\.cardStyle) private var cardStyle
    let entry: SystemDictionary.Entry
    var showsHeadword = true
    var headwordPrefix = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsHeadword {
                HeadwordHeader(
                    headword: entry.headword.isEmpty ? "" : headwordPrefix + entry.headword,
                    pronunciation: LearnerIPA.labelled(entry.pronunciation)
                )
            }
            if !entry.body.isEmpty {
                Text(Self.styled(entry.body, font: cardStyle.callout)).font(cardStyle.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Look Up-like hierarchy instead of one flat run: bold POS/section headers and sense markers,
    /// secondary-coloured example lines (classification lives in SystemDictionary — unit-tested).
    private static func styled(_ body: String, font: Font) -> AttributedString {
        var out = AttributedString()
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        for (i, sub) in lines.enumerated() {
            let line = String(sub)
            var a = AttributedString(line)
            switch SystemDictionary.classifyLine(line) {
            case .example:
                a.foregroundColor = .secondary
            case .posHeader, .sectionHeader:
                a.font = font.bold()
            case .sense:
                let t = line.drop(while: { $0 == " " })
                if let marker = t.split(separator: " ").first,
                   let r = a.range(of: String(marker)) { a[r].font = font.bold() }
            case .plain:
                break
            }
            out += a
            if i < lines.count - 1 { out += AttributedString("\n") }
        }
        return out
    }
}

// Pick a "key: value" colon that fits the text's script: a full-width "：" for CJK (it carries its own
// spacing) but an ASCII ": " for Latin — a full-width colon between Latin words renders as an oversized,
// lopsided gap. Shared by the sentence grammar points and the word-card idioms.
private func scriptColon(for text: String) -> String {
    let isCJK = text.unicodeScalars.contains { scalar in
        switch scalar.value {
        case 0x3040...0x30FF,   // Hiragana + Katakana
             0x3400...0x4DBF,   // CJK Ext-A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xAC00...0xD7A3,   // Hangul syllables
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0xFF00...0xFFEF:   // Full-/half-width forms
            return true
        default:
            return false
        }
    }
    return isCJK ? "：" : ": "
}

// Join a label and its detail with a script-appropriate colon, dropping the colon if either side is empty.
private func keyValue(_ key: String, _ detail: String) -> String {
    let parts = [key, detail].filter { !$0.isEmpty }
    guard parts.count == 2 else { return parts.joined() }
    return parts[0] + scriptColon(for: parts[0] + parts[1]) + parts[1]
}

/// Which parts of a sentence analysis the card renders.
enum SentenceCardContent {
    /// The analysis prompt asks for every useful point, and the card body scrolls, so all of them are
    /// shown. The bound only guards the layout against pathological model output.
    static let maxGrammarPoints = 50

    /// Every grammar point with a label or an explanation, in model order, up to `maxGrammarPoints`.
    static func displayedGrammarPoints(_ points: [GrammarPoint]) -> [GrammarPoint] {
        Array(points.filter { !$0.point.isEmpty || !$0.explanation.isEmpty }.prefix(maxGrammarPoints))
    }
}

// 直译 was dropped on user request: the streamed stage-1 translation is already on screen, and the
// literal variant arrived late (with the syntax JSON) only to occupy a near-duplicate line.
struct SentenceCard: View {
    @Environment(\.cardStyle) private var cardStyle
    let analysis: SentenceAnalysis
    /// Tappable words in place of the plain translation, when the translation is the side read aloud.
    var translation: TokenisedTextView?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let translation {
                translation
            } else {
                Text(analysis.refinedTranslation).font(cardStyle.body).fixedSize(horizontal: false, vertical: true)
            }
            if !analysis.syntax.isEmpty {
                Divider()
                let s = analysis.syntax
                if !s.subject.isEmpty || !s.predicate.isEmpty {
                    Text("S: \(s.subject)   V: \(s.predicate)\(s.objects.isEmpty ? "" : String(localized: "   O: ") + s.objects.joined(separator: ", "))")
                        .font(cardStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                let points = SentenceCardContent.displayedGrammarPoints(s.grammarPoints)
                if !points.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {   // tight rows so the points read as one list
                        ForEach(Array(points.enumerated()), id: \.offset) { _, gp in
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("·").font(cardStyle.caption).foregroundStyle(.secondary)
                                Text(keyValue(gp.point, gp.explanation))
                                    .font(cardStyle.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
            let notes = analysis.notes.filter { !$0.isEmpty }
            if !notes.isEmpty {
                // Each note is a complete sentence — stack them as a quiet footnote instead of fusing them
                // with " · ", which collided with the grammar bullets and read as a run-on. The colour is
                // .secondary dimmed with .opacity, NOT .tertiary: over the behind-window vibrancy material
                // SwiftUI's tertiary hierarchy uses a darker blend that renders heavier than .secondary, so
                // the meant-to-be-faintest tier came out the loudest. Explicit opacity blends toward the
                // material predictably, keeping the notes the quietest tier.
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                        Text(note).font(cardStyle.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .opacity(0.7)
                .padding(.top, 2)
            }
        }
    }
}

/// Other ways to say the sentence, each with its tone, when to use it and its own copy button.
struct WordingList: View {
    @Environment(\.cardStyle) private var cardStyle
    let wordings: [Wording]
    let copied: String?
    let onCopy: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(wordings.enumerated()), id: \.offset) { _, wording in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wording.text).font(cardStyle.body).fixedSize(horizontal: false, vertical: true)
                        let detail = keyValue(wording.register, wording.usage)
                        if !detail.isEmpty {
                            Text(detail).font(cardStyle.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !wording.example.isEmpty {
                            Text(wording.example).font(cardStyle.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                    Button {
                        onCopy(wording.text)
                    } label: {
                        Image(systemName: copied == wording.text ? "checkmark" : "doc.on.doc")
                            .font(cardStyle.callout)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(copied == wording.text ? Color.accentColor : .secondary)
                    .help(String(localized: "Copy This Wording"))
                    .accessibilityLabel(String(localized: "Copy This Wording"))
                }
            }
        }
    }
}

// Dev aid (--render-card): render the sentence card to a PNG offscreen via ImageRenderer, so its layout
// and typography can be verified without screen-recording permission (an asleep/headless display denies it).
@MainActor func renderSentenceCardPNG(_ analysis: SentenceAnalysis, to path: String) -> Bool {
    let view = SentenceCard(analysis: analysis)
        .frame(width: 320, alignment: .leading)
        .padding(16)
        .background(Color(nsColor: .windowBackgroundColor))
    let renderer = ImageRenderer(content: view)
    renderer.scale = 2
    guard let img = renderer.nsImage,
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { return false }
    return (try? png.write(to: URL(fileURLWithPath: path))) != nil
}
