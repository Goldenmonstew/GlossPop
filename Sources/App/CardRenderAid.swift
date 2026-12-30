import AppKit
import AVFAudio
import SwiftUI

/// Accepts requests and never produces sound; the rendering aids use it to show a speaking state.
@MainActor
final class SilentSpeechSynthesiser: SpeechSynthesising {
    var eventHandler: (@MainActor (SpeechSynthesisEvent) -> Void)?
    private var lastToken: SpeechUtteranceToken?
    func speak(_ utterance: AVSpeechUtterance, voice: SpeechVoice, token: SpeechUtteranceToken) { lastToken = token }
    func stop() {}

    /// Reports that the current utterance is about to speak `range` (UTF-16, in the spoken string).
    func report(_ range: NSRange) {
        guard let lastToken else { return }
        eventHandler?(.willSpeak(lastToken, range))
    }
}

/// Renders nothing, so a calibrator built on it never reaches the system synthesiser.
struct SilentSampleRenderer: SpeechSampleRendering {
    func samples(text: String, ipa: String?, voiceIdentifier: String) async -> [Float]? { nil }

    /// A calibrator that renders nothing. The single place the rendering aid and the card speech tests
    /// build one, so a change to the calibrator's initialiser is made here only.
    @MainActor
    static func isolatedCalibrator() -> IPACalibrator {
        IPACalibrator(renderer: SilentSampleRenderer())
    }
}

// Dev aid (--render-card <directory>): renders word cards with their pronunciation rows and translation
// footers with the speaker button to PNG files, in light and dark, from fixtures, without a window,
// sound, updater or hotkey.
@MainActor
enum CardRenderAid {
    private static let renderScale: CGFloat = 2
    private static let tokenLayoutSampleCount = 7

    private struct Fixture {
        let name: String
        let model: PanelModel
        /// Rendered at the compact setting as well, because it changes this card's layout.
        var compactDiffers = false
        /// Puts the speech controller into the state the render shows; nil uses the name convention.
        var prepare: (@MainActor (SpeechController<CardSpeechID>, SilentSpeechSynthesiser) -> Void)?
    }

    static let fixtureVoices = [
        SpeechVoice(identifier: "fixture.en-GB", language: "en-GB", name: "British", quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false),
        SpeechVoice(identifier: "fixture.en-US", language: "en-US", name: "American", quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false),
        SpeechVoice(identifier: "fixture.zh-CN", language: "zh-CN", name: "Chinese", quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false),
    ]

    /// Writes every fixture and returns the files written.
    @discardableResult
    static func renderAll(into directory: String) async -> [URL] {
        let voices = fixtureVoices
        let synthesiser = SilentSpeechSynthesiser()
        let speech = SpeechController<CardSpeechID>(
            synthesiser: synthesiser,
            voiceLoader: { voices },
            preferences: { SpeechPreferences(accent: .british, rate: .normal) },
            // No system renders and no stored verdicts: the aid must not touch the machine's state.
            calibrator: SilentSampleRenderer.isolatedCalibrator(),
            notificationCenter: NotificationCenter()
        )
        await speech.loadVoices().value
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var written: [URL] = []

        for fixture in fixtures(speech: speech) {
            for dark in [false, true] {
                for compact in fixture.compactDiffers ? [false, true] : [false] {
                    fixture.model.compact = compact
                    if let prepare = fixture.prepare {
                        speech.stop()
                        prepare(speech, synthesiser)
                    } else if let request = speakingRequest(for: fixture) {
                        speech.speak(request)
                    } else {
                        speech.stop()
                    }
                    let name = fixture.name + (compact ? "-compact" : "") + (dark ? "-dark" : "-light") + ".png"
                    let file = url.appendingPathComponent(name)
                    if render(fixture.model, dark: dark, to: file) { written.append(file) }
                }
            }
        }
        speech.stop()
        return written
    }

    /// Fixtures whose name ends in "-speaking" show their first speaker button in the speaking state.
    private static func speakingRequest(for fixture: Fixture) -> CardSpeechRequest? {
        guard fixture.name.hasSuffix("-speaking"), let context = fixture.model.context else { return nil }
        if let request = fixture.model.passageRequest { return request }
        return HeadwordReadings.request(
            cardID: context.cardID, headword: context.source, language: "en",
            groups: fixture.model.pronunciationGroups ?? [], group: 0,
            button: ReadingButton(accent: .british)
        )
    }

    static func render(_ model: PanelModel, dark: Bool, to url: URL) -> Bool {
        let view = renderView(model, dark: dark)
        let appearance = drawingAppearance(dark: dark)
        var png: Data?
        appearance.performAsCurrentDrawingAppearance {
            if let image = makeRenderer(for: view).nsImage, let rep = bitmap(of: image) {
                png = rep.representation(using: .png, properties: [:])
            }
        }
        guard let png else { return false }
        return (try? png.write(to: url)) != nil
    }

    private static func renderView(_ model: PanelModel, dark: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ResultCardNote(model: model)
            VStack(alignment: .leading, spacing: 6) {
                if let headword = model.pinnedHeadword {
                    PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in })
                }
                ResultCardContent(model: model, onResultEvent: { _ in })
            }
            ResultCardFooter(model: model, onAction: { _ in }, onResultEvent: { _ in })
        }
        .padding(14)
        .frame(width: 360, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.colorScheme, dark ? .dark : .light)
    }

    private static func makeRenderer<Content: View>(for view: Content) -> ImageRenderer<Content> {
        let renderer = ImageRenderer(content: view)
        renderer.scale = renderScale
        return renderer
    }

    private static func drawingAppearance(dark: Bool) -> NSAppearance {
        NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
    }

    private static func bitmap(of image: NSImage) -> NSBitmapImageRep? {
        guard let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }

    // MARK: Token layout measurements

    private struct TokenLayoutReport: Encodable {
        let warmUpRuns = 1
        let measuredRuns: Int
        let maximumPanelHeightPoints = Double(ResultCardHeight.maximumPanel)
        let maximumScrollViewportHeightPoints = Double(ResultCardHeight.maximumScrollViewport)
        let contentScrolls = true
        let footerPinned = true
        let panelHeightCanBeReducedByScreenPosition = true
        let results: [TokenLayoutOutcome]
    }

    private struct TokenLayoutResult: Encodable {
        let wordCount: Int
        let tokenisingMedianMilliseconds: Double
        let firstRenderMedianMilliseconds: Double
        let highlightRefreshMedianMilliseconds: Double
        let passageSpansMedianMilliseconds: Double
        let passageSpanCount: Int
        let renderedCardHeightPoints: Double
        let contentHeightPoints: Double
        let contentExceedsViewport: Bool
    }

    private enum TokenLayoutOutcome: Encodable {
        case measured(TokenLayoutResult)
        case failed(TokenLayoutFailure)

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .measured(let result): try result.encode(to: encoder)
            case .failed(let failure): try failure.encode(to: encoder)
            }
        }
    }

    private struct TokenLayoutFailure: LocalizedError, Encodable {
        let wordCount: Int
        let reason: String
        var errorDescription: String? { "\(wordCount) words: \(reason)" }

        private enum CodingKeys: String, CodingKey {
            case wordCount
            case reason = "error"
        }
    }

    private struct NoTokenLayoutMeasurements: LocalizedError {
        let report: URL
        var errorDescription: String? { "No word counts could be measured. See \(report.path)." }
    }

    static func measureTokenLayout(into directory: String) async throws {
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let voices = fixtureVoices
        let speech = SpeechController<CardSpeechID>(
            synthesiser: SilentSpeechSynthesiser(),
            voiceLoader: { voices },
            preferences: { SpeechPreferences(accent: .british, rate: .normal) },
            calibrator: SilentSampleRenderer.isolatedCalibrator(),
            notificationCenter: NotificationCenter()
        )
        await speech.loadVoices().value
        for calibration in speech.latestCalibrations { _ = await calibration.value }

        let appearance = drawingAppearance(dark: false)
        var results: [TokenLayoutOutcome] = []
        var measuredCount = 0
        for wordCount in [60, 120, 240, 480, 960] {
            do {
                let result = try await measureTokenLayout(
                    wordCount: wordCount, directory: url, speech: speech, appearance: appearance
                )
                results.append(.measured(result))
                measuredCount += 1
            } catch let failure as TokenLayoutFailure {
                results.append(.failed(failure))
            } catch {
                results.append(.failed(TokenLayoutFailure(wordCount: wordCount, reason: error.localizedDescription)))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let report = try encoder.encode(TokenLayoutReport(measuredRuns: tokenLayoutSampleCount, results: results))
        let reportURL = url.appendingPathComponent("token-layout.json")
        try report.write(to: reportURL, options: .atomic)
        if measuredCount == 0 { throw NoTokenLayoutMeasurements(report: reportURL) }
    }

    private static func measureTokenLayout(
        wordCount: Int, directory: URL, speech: SpeechController<CardSpeechID>, appearance: NSAppearance
    ) async throws -> TokenLayoutResult {
        let clock = ContinuousClock()
        let text = measurementText(wordCount: wordCount)
        var tokenising: [Double] = []
        for run in 0...tokenLayoutSampleCount {
            let start = clock.now
            let runs = SentenceTokens.runs(of: text, language: "en", maxWords: wordCount)
            let elapsed = milliseconds(start.duration(to: clock.now))
            guard runs?.filter({ $0.kind == .word }).count == wordCount else {
                throw TokenLayoutFailure(wordCount: wordCount, reason: "Unexpected token count.")
            }
            if run > 0 { tokenising.append(elapsed) }
        }

        @MainActor func finishedCard() -> PanelModel {
            let model = sentenceModel(speech: speech, source: text, sourceLanguage: "en", targetLanguage: "zh-Hans",
                                      translation: "请把会议录下来，这样我们以后可以播放这段录音。",
                                      maxTokenisedWords: wordCount)
            // Measure every word laid out, not the collapsed first lines.
            model.sourceExpanded = true
            return model
        }
        let snapshot = [60, 480].contains(wordCount) ? directory.appendingPathComponent("card-\(wordCount).png") : nil
        let firstRender = try measureFirstRender(
            wordCount: wordCount, snapshot: snapshot, appearance: appearance, makeCard: finishedCard
        )

        let model = finishedCard()
        guard let side = model.tokenisedSide, side.side == .source,
              side.runs.filter({ $0.kind == .word }).count == wordCount else {
            throw TokenLayoutFailure(wordCount: wordCount, reason: "The card did not expose every word.")
        }
        let contentHeight = contentHeight(of: model, appearance: appearance)
        guard contentHeight > 0, firstRender.height >= contentHeight else {
            throw TokenLayoutFailure(wordCount: wordCount, reason: "The card height could not be measured.")
        }
        let highlight = try await measureHighlightRefresh(
            model, side: side, wordCount: wordCount, height: firstRender.height, appearance: appearance
        )

        var passageTimes: [Double] = []
        var spanCount = 0
        for run in 0...tokenLayoutSampleCount {
            let start = clock.now
            let spans = await Task.detached(priority: .userInitiated) {
                await PassageSpans.spans(for: side, accent: .british)
            }.value
            let elapsed = milliseconds(start.duration(to: clock.now))
            if run > 0 { passageTimes.append(elapsed) }
            spanCount = spans.count
        }
        return TokenLayoutResult(
            wordCount: wordCount,
            tokenisingMedianMilliseconds: median(tokenising),
            firstRenderMedianMilliseconds: firstRender.milliseconds,
            highlightRefreshMedianMilliseconds: highlight,
            passageSpansMedianMilliseconds: median(passageTimes),
            passageSpanCount: spanCount,
            renderedCardHeightPoints: firstRender.height,
            contentHeightPoints: contentHeight,
            contentExceedsViewport: contentHeight > Double(ResultCardHeight.maximumScrollViewport)
                || firstRender.height > Double(ResultCardHeight.maximumPanel)
        )
    }

    private static func measureFirstRender(
        wordCount: Int, snapshot: URL?, appearance: NSAppearance, makeCard: @MainActor () -> PanelModel
    ) throws -> (milliseconds: Double, height: Double) {
        let clock = ContinuousClock()
        var samples: [Double] = []
        var height: Double = 0
        for run in 0...tokenLayoutSampleCount {
            // A fresh card makes the first layout pay for an empty runs cache.
            let view = renderView(makeCard(), dark: false)
            try autoreleasepool {
                var image: NSImage?
                let start = clock.now
                appearance.performAsCurrentDrawingAppearance { image = makeRenderer(for: view).nsImage }
                let elapsed = milliseconds(start.duration(to: clock.now))
                guard let image else {
                    throw TokenLayoutFailure(wordCount: wordCount, reason: "The card did not render.")
                }
                if run > 0 { samples.append(elapsed) }
                guard run == tokenLayoutSampleCount else { return }
                guard let rep = bitmap(of: image) else {
                    throw TokenLayoutFailure(wordCount: wordCount, reason: "The card has no bitmap.")
                }
                height = Double(rep.pixelsHigh) / Double(renderScale)
                if let snapshot {
                    guard let png = rep.representation(using: .png, properties: [:]) else {
                        throw TokenLayoutFailure(wordCount: wordCount, reason: "The card could not be encoded.")
                    }
                    try png.write(to: snapshot, options: .atomic)
                }
            }
        }
        return (median(samples), height)
    }

    private static func contentHeight(of model: PanelModel, appearance: NSAppearance) -> Double {
        let content = ResultCardContent(model: model, onResultEvent: { _ in })
            .environment(\.colorScheme, .light)
        var height: CGFloat = 0
        appearance.performAsCurrentDrawingAppearance {
            ImageRenderer(content: content).render(rasterizationScale: renderScale) { size, _ in
                height = size.height
            }
        }
        return Double(height)
    }

    private static func measureHighlightRefresh(
        _ model: PanelModel, side: TokenisedSide, wordCount: Int, height: Double, appearance: NSAppearance
    ) async throws -> Double {
        guard let speech = model.speech, let request = model.passageRequest,
              let spoken = SpeechText.spokenSlice(of: request.text) else {
            throw TokenLayoutFailure(wordCount: wordCount, reason: "The card has no spoken passage.")
        }
        guard SentenceSpeech.sameRepresentation(request.text, side.text) else {
            throw TokenLayoutFailure(wordCount: wordCount, reason: "The passage text differed from the tokenised text.")
        }
        let words = side.runs.indices.filter { index in
            let run = side.runs[index]
            return run.kind == .word && run.range.lowerBound >= spoken.startIndex && run.range.upperBound <= spoken.endIndex
        }
        let runs = words.dropFirst(words.count / 2).prefix(tokenLayoutSampleCount + 2)
        guard runs.count == tokenLayoutSampleCount + 2 else {
            throw TokenLayoutFailure(wordCount: wordCount, reason: "The passage did not have enough words to sample.")
        }
        speech.setRenderingState(.speaking(id: request.id, range: nil))
        defer { speech.setRenderingState(.idle) }
        model.startedPassageText = SentenceSpeech.startedPassageText(
            after: request, isSpeaking: speech.isSpeaking(request.id), previous: model.startedPassageText
        )

        let read = HighlightReadRecorder()
        // Keep one graph mounted so a range change reaches the word view through observation.
        let host = NSHostingView(rootView: renderView(model, dark: false)
            .environment(\.recordTokenHighlight, { read.latest = $0 }))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: CGFloat(height)),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = host
        defer { window.close() }
        let clock = ContinuousClock()

        @MainActor func captureFrame(since start: ContinuousClock.Instant) -> (milliseconds: Double, pixels: Data?) {
            autoreleasepool {
                var rep: NSBitmapImageRep?
                appearance.performAsCurrentDrawingAppearance {
                    host.layoutSubtreeIfNeeded()
                    let bounds = host.bounds
                    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: bounds) else { return }
                    host.cacheDisplay(in: bounds, to: bitmap)
                    rep = bitmap
                }
                let elapsed = milliseconds(start.duration(to: clock.now))
                let data = rep?.cgImage?.dataProvider?.data
                return (milliseconds: elapsed, pixels: data.map { $0 as Data })
            }
        }

        var samples: [Double] = []
        var previousPixels: Data?
        var previousRun: Int?
        for (sample, index) in runs.enumerated() {
            let state = SpeechState<CardSpeechID>.speaking(id: request.id, range: side.runs[index].range)
            @MainActor func readExpectedRun() -> Bool { read.latest?.state == state && read.latest?.run == index }

            let start = clock.now
            speech.setRenderingState(state)
            await withCheckedContinuation { continuation in
                DispatchQueue.main.async { continuation.resume() }
            }
            var frame = captureFrame(since: start)
            if !readExpectedRun() || frame.pixels == nil || frame.pixels == previousPixels {
                // A pending view or display update may need another turn of the run loop.
                try await Task.sleep(for: .milliseconds(16))
                frame = captureFrame(since: start)
            }
            guard let pixels = frame.pixels, readExpectedRun(), pixels != previousPixels else {
                let reason: String
                if !readExpectedRun() {
                    reason = "The card did not read the requested highlight."
                } else if frame.pixels == nil {
                    reason = "The highlighted card has no bitmap."
                } else {
                    reason = "Moving the highlight did not change the image."
                }
                let detail = highlightDiagnostic(
                    state: state, requestText: request.text, run: index, previousRun: previousRun,
                    passageText: model.startedPassageText, read: read.latest
                )
                throw TokenLayoutFailure(wordCount: wordCount, reason: "\(reason) \(detail)")
            }
            previousPixels = pixels
            previousRun = index
            // The first frame mounts the speaking card. The first move warms up the refresh.
            if sample > 1 { samples.append(frame.milliseconds) }
        }
        return median(samples)
    }

    @MainActor
    private final class HighlightReadRecorder {
        var latest: TokenHighlightRead?
    }

    private static func highlightDiagnostic(
        state: SpeechState<CardSpeechID>, requestText: String, run: Int, previousRun: Int?,
        passageText: String?, read: TokenHighlightRead?
    ) -> String {
        func describe(_ state: SpeechState<CardSpeechID>?) -> String {
            guard let state else { return "nil" }
            switch state {
            case .idle: return "idle"
            case .speaking(let id, let range):
                let utf16Range = range.map { NSStringFromRange(NSRange($0, in: requestText)) } ?? "nil"
                return "speaking(id=\(id), UTF-16 range=\(utf16Range))"
            }
        }
        let previous = previousRun.map { String($0) } ?? "nil"
        let set = "Set state=\(describe(state)), startedPassageText=\(String(reflecting: passageText)), "
            + "expected run=\(run), previous run=\(previous)."
        guard let read else { return "\(set) The token view has not read a highlight." }
        let highlighted = read.run.map { String($0) } ?? "nil"
        let latest = "Card last read state=\(describe(read.state)), cardID=\(read.cardID), side=\(read.side), "
            + "startedPassageText=\(String(reflecting: read.passageText)), "
            + "tokenisedText=\(String(reflecting: read.tokenisedText)), highlighted run=\(highlighted)."
        return "\(set) \(latest)"
    }

    private static func measurementText(wordCount: Int) -> String {
        let seed = """
        Please record the meeting, so we can play the record later. The lead singer will lead the group
        past the old factory, where scraps of lead still lie by the gate. At present, the chair plans
        to present a gift to the team. After lunch, we can walk down to the river and watch the boats.
        If the weather holds, we will stay until the last light fades behind the trees. Before we go,
        check that the lights are off and put the key back on the hook by the door.
        """.split(whereSeparator: \.isWhitespace)
        let words = (0..<wordCount).map { seed[$0 % seed.count] }
        return words.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters) + "."
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let elapsed = duration.components
        return Double(elapsed.seconds) * 1_000 + Double(elapsed.attoseconds) / 1e15
    }

    private static func median(_ samples: [Double]) -> Double {
        samples.sorted()[samples.count / 2]
    }

    // MARK: Fixtures

    private static func wordModel(
        speech: SpeechController<CardSpeechID>,
        source: String,
        kind: InputKind = .word,
        sourceLanguage: String = "en",
        targetLanguage: String = "zh-Hans",
        entry: SystemDictionary.Entry?,
        quickTranslation: QuickTranslation? = nil,
        aiEntry: DictionaryEntry? = nil,
        aiState: AIDictState? = nil,
        groups: [PronunciationGroup],
        accentDisplay: AccentDisplay = .both
    ) -> PanelModel {
        let model = PanelModel(compact: false, accentDisplay: { accentDisplay })
        model.speech = speech
        let context = PanelRequestContext(
            cardID: UUID(), source: source, kind: kind,
            sourceLanguage: sourceLanguage, targetLanguage: targetLanguage
        )
        model.beginCard(context: context)
        model.systemEntry = entry
        model.quickTranslation = quickTranslation
        if let aiEntry {
            model.aiEntry = aiEntry
            model.aiState = aiState ?? .done
        } else if let aiState {
            model.aiState = aiState
        }
        model.pronunciationGroups = groups
        if let payload = PanelResultActionBuilder.word(context: context, systemEntry: entry, aiEntry: aiEntry) {
            model.copyText = payload.copyText
            model.vocabularyDraft = payload.vocabularyDraft
        } else if let quickTranslation,
                  let payload = PanelResultActionBuilder.plain(
                      context: context, text: quickTranslation.text, allowsVocabulary: model.aiState == .failed
                  ) {
            model.copyText = payload.copyText
            model.vocabularyDraft = payload.vocabularyDraft
        }
        model.subtitle = String(localized: "System dictionary · offline")
        return model
    }

    private static func entry(_ headword: String, _ pronunciation: String, _ body: String,
                              hasCJK: Bool = false) -> SystemDictionary.Entry {
        SystemDictionary.Entry(headword: headword, pronunciation: pronunciation, body: body, hasCJK: hasCJK)
    }

    private static func v(_ accent: EnglishAccent?, _ ipa: String) -> PronunciationVariant {
        PronunciationVariant(accent: accent, ipa: ipa)
    }

    private static func fixtures(speech: SpeechController<CardSpeechID>) -> [Fixture] {
        let record = [
            PronunciationGroup(label: "noun", variants: [v(.british, "ˈrɛkɔːd"), v(.american, "ˈrɛkərd")]),
            PronunciationGroup(label: "verb", variants: [v(.british, "rɪˈkɔːd"), v(.american, "rəˈkɔrd")]),
        ]
        let schedule = [
            PronunciationGroup(label: "", variants: [
                v(.british, "ˈʃɛdjuːl"), v(.british, "ˈskɛdjuːl"), v(.american, "ˈskɛˌdʒul"), v(.american, "ˈskɛdʒəl"),
            ]),
        ]
        let present = [
            PronunciationGroup(label: "adjective, noun", variants: [v(.american, "ˈprɛznt")]),
            PronunciationGroup(label: "verb", variants: [v(.british, "prɪˈzɛnt"), v(.american, "priˈzɛnt")]),
        ]
        let read = [
            PronunciationGroup(label: "verb, noun", variants: [v(.british, "riːd"), v(.american, "rid")]),
            PronunciationGroup(label: "past tense, past participle read", variants: [v(nil, "red")]),
        ]
        let tomato = [PronunciationGroup(label: "", variants: [v(nil, "təˈmɑːtəʊ")])]

        let recordEntry = entry("record", "BrE ˈrɛkɔːd, AmE ˈrɛkərd",
                                "A. noun\n① a written note kept for later\nB. transitive verb\n① to write something down")
        var fixtures = [
            Fixture(name: "word-record", model: wordModel(speech: speech, source: "record", entry: recordEntry, groups: record)),
            Fixture(name: "word-record-speaking", model: wordModel(speech: speech, source: "record", entry: recordEntry, groups: record)),
            Fixture(name: "word-schedule", model: wordModel(
                speech: speech, source: "schedule",
                entry: entry("schedule", "BrE ˈʃɛdjuːl", "noun\n① a plan of times for things to happen"),
                groups: schedule)),
            Fixture(name: "word-present", model: wordModel(
                speech: speech, source: "present",
                entry: entry("present", "AmE ˈprɛznt", "A. adjective\n① here, now\nB. transitive verb\n① to hand over"),
                groups: present)),
            Fixture(name: "word-read", model: wordModel(
                speech: speech, source: "read",
                entry: entry("read", "BrE riːd, AmE rid", "A. transitive verb\n① to look at words and understand them"),
                groups: read)),
            Fixture(name: "word-tomato-monolingual", model: wordModel(
                speech: speech, source: "tomato",
                entry: entry("tomato", "təˈmɑːtəʊ", "noun\n1 a soft red fruit eaten as a vegetable"),
                groups: tomato)),
            Fixture(name: "word-chinese", model: wordModel(
                speech: speech, source: "会议", sourceLanguage: "zh-Hans", targetLanguage: "en",
                entry: entry("会议", "huìyì", "noun\n① 集会 gathering\n② 机构 council", hasCJK: true),
                groups: [])),
        ]
        var noGroups = DictionaryEntry()
        noGroups.headword = "glosspop"
        noGroups.pronunciation = "/ˈɡlɒspɒp/"
        noGroups.senses = [Sense(partOfSpeech: "noun", definition: "a small card that explains a word",
                                 translation: "释义小卡片")]
        let aiOnly = wordModel(speech: speech, source: "glosspop", entry: nil, aiEntry: noGroups, groups: [])
        aiOnly.subtitle = String(localized: "AI dictionary")
        fixtures.append(Fixture(name: "word-no-groups", model: aiOnly))
        var recordAI = DictionaryEntry()
        recordAI.headword = "record"
        recordAI.pronunciation = "/ˈrɛkɔːd/"
        recordAI.senses = [Sense(partOfSpeech: "noun", definition: "information kept for later use", translation: "记录")]
        fixtures.append(Fixture(name: "word-system-and-ai", model: wordModel(
            speech: speech, source: "record", entry: recordEntry, aiEntry: recordAI, groups: record)))
        let orderEntry = entry(
            "order", "BrE ˈɔːdə, AmE ˈɔrdər",
            "A. noun\n① (arrangement) 条理；顺序\n② (command) 命令；指令",
            hasCJK: true
        )
        func awkward(_ state: AIDictState) -> PanelModel {
            let model = wordModel(
                speech: speech, source: "尴尬", sourceLanguage: "zh-Hans", targetLanguage: "en",
                entry: entry("尴尬", "gāngà", "adjective\n① （难以处理） awkward\n▸ 处境尴尬 be in an awkward position", hasCJK: true),
                groups: []
            )
            model.comparisonState = state
            if state == .none { model.action = .compareWords }
            return model
        }
        let compared = awkward(.done)
        compared.comparisonProvenance = " · Cloud"
        var comparison = SentenceAnalysis()
        comparison.notes = ["形容场面用 awkward，形容人的感受用 embarrassed。"]
        comparison.alternatives = [
            Wording(text: "awkward", register: "形容词", usage: "场面、气氛或处境让人不自在。", example: "There was an awkward silence."),
            Wording(text: "embarrassed", register: "形容词", usage: "人因出丑而难为情。", example: "I was so embarrassed that I left early."),
        ]
        compared.comparison = comparison
        fixtures.append(Fixture(name: "word-comparison-offered", model: awkward(.none)))
        fixtures.append(Fixture(name: "word-comparison", model: compared))
        fixtures.append(Fixture(name: "word-redirect", model: wordModel(
            speech: speech, source: "ordering", entry: orderEntry, groups: [])))
        var orderingAI = DictionaryEntry()
        orderingAI.headword = "ordering"
        orderingAI.pronunciation = "/ˈɔːdərɪŋ/"
        orderingAI.senses = [
            Sense(partOfSpeech: "noun", definition: "the arrangement of things in a sequence", translation: "排序；排列"),
            Sense(partOfSpeech: "verb", definition: "requesting goods or giving a command", translation: "订购；命令"),
        ]
        let hedging = wordModel(
            speech: speech, source: "hedging",
            entry: entry("hedge", "BrE hɛdʒ, AmE hɛdʒ", "A. noun\n① (line of bushes) 树篱", hasCJK: true), groups: []
        )
        hedging.inflection = [v(.british, "ˈhedʒɪŋ"), v(.american, "ˈhedʒɪŋ")]
        fixtures.append(Fixture(name: "word-redirect-inflection", model: hedging))
        fixtures.append(Fixture(name: "word-redirect-ai", model: wordModel(
            speech: speech, source: "ordering", entry: orderEntry, aiEntry: orderingAI, groups: [])))
        // Too wide for one line: the accents stack.
        let long = [PronunciationGroup(label: "", variants: [
            v(.british, "ˌantɪdɪsɪˌstablɪʃmənˈtɛːrɪənɪz(ə)m"), v(.american, "ˌæn(t)iˌdɪsəˌstæblɪʃmənˈtɛriəˌnɪzəm"),
        ])]
        fixtures.append(Fixture(name: "word-long-transcriptions", model: wordModel(
            speech: speech, source: "antidisestablishmentarianism",
            entry: entry("antidisestablishmentarianism", "", "noun\n① opposition to a made-up idea"),
            groups: long)))
        fixtures.append(Fixture(name: "word-record-american-only", model: wordModel(
            speech: speech, source: "record", entry: recordEntry, groups: record, accentDisplay: .american)))
        fixtures.append(Fixture(name: "word-present-british-only", model: wordModel(
            speech: speech, source: "present",
            entry: entry("present", "AmE ˈprɛznt", "A. adjective\n① here, now\nB. transitive verb\n① to hand over"),
            groups: present, accentDisplay: .british)))
        // A dictionary miss in offline mode: a message card that keeps the selection, so its footer offers the
        // speaker for the original and the Cambridge Dictionary link next to "Explain with AI".
        let miss = PanelModel(compact: false, accentDisplay: { .both })
        miss.speech = speech
        miss.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: "glosspop", kind: .word, sourceLanguage: "en", targetLanguage: "zh-Hans"
        ))
        miss.instant = String(localized: "“\("glosspop")” isn't in the system dictionary.")
        miss.subtitle = String(localized: "Enable more dictionaries in Dictionary.app, or —")
        miss.action = .aiDictionary
        fixtures.append(Fixture(name: "word-offline-miss", model: miss))

        let copiedWord = wordModel(
            speech: speech, source: "schedule",
            entry: entry("schedule", "BrE ˈʃɛdjuːl", "noun\n① a plan of times for things to happen"), groups: schedule
        )
        copiedWord.context?.sourceNote = CopiedText.note(appName: "Pages")
        fixtures.append(Fixture(name: "word-copied", model: copiedWord))

        for (name, hasChosenApps) in [("permission", false), ("permission-more", true)] {
            let permission = AccessibilityPermission.card(
                appName: "Pages", hasChosenApps: hasChosenApps, hotKey: "⌃⌘T",
                on: .init(majorVersion: 27, minorVersion: 3, patchVersion: 0)
            )
            let refused = PanelModel(compact: false, accentDisplay: { .both })
            refused.instant = permission.title
            refused.subtitle = permission.detail
            refused.action = .openAccessibility
            fixtures.append(Fixture(name: name, model: refused))
        }

        let phrase = "substantial intellectual contribution"
        let quickLabel = SentenceTranslationPolicy.instantEngineLabel(for: .macOS)
        let quick = QuickTranslation(text: "实质性的智力贡献", label: quickLabel, isFinished: true)
        let cloudProvenance = String(localized: " · cloud")

        let quickLoading = wordModel(
            speech: speech, source: phrase, kind: .phrase, entry: nil,
            quickTranslation: quick, aiState: .loading, groups: []
        )
        quickLoading.subtitle = String(localized: "Querying the AI dictionary…")
        fixtures.append(Fixture(name: "word-quick-loading", model: quickLoading, compactDiffers: true))

        let quickFailed = wordModel(
            speech: speech, source: phrase, kind: .phrase, entry: nil,
            quickTranslation: quick, aiState: .failed, groups: []
        )
        quickFailed.aiNote = String(localized: "AI dictionary failed")
        quickFailed.essentialSubtitle = true
        quickFailed.subtitle = String(
            localized: "\(quickLabel) · AI dictionary failed\(cloudProvenance) · \("HTTP 503 from relay.example.com")"
        )
        fixtures.append(Fixture(name: "word-quick-failed", model: quickFailed, compactDiffers: true))

        var phraseAI = DictionaryEntry()
        phraseAI.headword = phrase
        phraseAI.senses = [
            Sense(
                partOfSpeech: "noun phrase",
                definition: "a significant original effort of thought or scholarship",
                translation: "实质性的学术或智力贡献"
            ),
        ]
        let quickAI = wordModel(
            speech: speech, source: phrase, kind: .phrase, entry: nil,
            quickTranslation: quick, aiEntry: phraseAI, groups: []
        )
        quickAI.aiProvenance = cloudProvenance
        quickAI.subtitle = String(localized: "\(quickLabel) + AI dictionary\(cloudProvenance)")
        fixtures.append(Fixture(name: "word-quick-ai", model: quickAI, compactDiffers: true))

        let aiWaiting = wordModel(
            speech: speech, source: phrase, kind: .phrase, entry: nil,
            aiState: .loading, groups: []
        )
        aiWaiting.aiWaitingLong = true
        aiWaiting.subtitle = String(localized: "Querying the AI dictionary…")
        fixtures.append(Fixture(name: "word-ai-waiting", model: aiWaiting, compactDiffers: true))

        fixtures += sentenceFixtures(speech: speech)
        fixtures.append(Fixture(name: "footer-translation", model: translationModel(speech: speech), compactDiffers: true))
        fixtures.append(Fixture(name: "footer-translation-speaking", model: translationModel(speech: speech), compactDiffers: true))
        fixtures.append(Fixture(name: "sentence-system-translation", model: instantTranslationModel(speech: speech, engine: .macOS)))
        fixtures.append(Fixture(name: "sentence-local-translation", model: instantTranslationModel(speech: speech, engine: .localModel)))
        return fixtures
    }

    private static func instantTranslationModel(
        speech: SpeechController<CardSpeechID>, engine: InstantSentenceEngine
    ) -> PanelModel {
        let translation = InstantSentenceTranslation(
            text: "公交车每十分钟一班。", sourceCode: "en", targetCode: "zh-Hans"
        )
        let model = sentenceModel(
            speech: speech, source: "The bus runs every ten minutes.",
            sourceLanguage: translation.sourceCode, targetLanguage: translation.targetCode, translation: translation.text
        )
        model.subtitle = SentenceTranslationPolicy.instantSubtitle(for: translation, engine: engine).text
        return model
    }

    private static func translationModel(speech: SpeechController<CardSpeechID>) -> PanelModel {
        let model = PanelModel(compact: false)
        model.speech = speech
        let context = PanelRequestContext(
            cardID: UUID(), source: "The team decided to call it a day.", kind: .sentence,
            sourceLanguage: "en", targetLanguage: "zh-Hans"
        )
        model.beginCard(context: context)
        let translation = "团队决定今天就到此为止。"
        model.refined = translation
        model.finishedTranslation = translation
        model.copyText = translation
        model.subtitle = "en → zh-Hans · Model"
        return model
    }

    // MARK: Sentence fixtures

    private static func sentenceModel(
        speech: SpeechController<CardSpeechID>,
        source: String,
        sourceLanguage: String,
        targetLanguage: String,
        translation: String,
        analysis: SentenceAnalysis? = nil,
        maxTokenisedWords: Int = SentenceTokens.maxWords
    ) -> PanelModel {
        let model = PanelModel(compact: false, maxTokenisedWords: maxTokenisedWords)
        model.speech = speech
        model.beginCard(context: PanelRequestContext(
            cardID: UUID(), source: source, kind: .sentence,
            sourceLanguage: sourceLanguage, targetLanguage: targetLanguage
        ))
        model.refined = translation
        model.finishedTranslation = translation
        model.copyText = translation
        if let analysis {
            model.analysis = analysis
            model.structured = true
        }
        model.subtitle = "\(sourceLanguage) → \(targetLanguage) · Model"
        return model
    }

    private static func sentenceFixtures(speech: SpeechController<CardSpeechID>) -> [Fixture] {
        let english = "Please record the meeting so we can play the record later."
        let chineseTranslation = "请把会议录下来，这样我们以后可以播放这段录音。"
        func englishModel() -> PanelModel {
            sentenceModel(speech: speech, source: english, sourceLanguage: "en", targetLanguage: "zh-Hans",
                          translation: chineseTranslation)
        }

        let highlighted = englishModel()
        let captioned = englishModel()
        captioned.wordCaption = "record · verb · /rɪˈkɔːd/"
        let copied = englishModel()
        copied.context?.sourceNote = CopiedText.note(appName: "Pages")
        let translating = englishModel()
        translating.refining = true
        translating.refined = "请把会议录下来，"
        translating.finishedTranslation = nil
        translating.copyText = nil
        translating.subtitle = "en → zh-Hans · Model translating…"

        var analysis = SentenceAnalysis()
        analysis.refinedTranslation = "We are meeting tomorrow afternoon to discuss this plan."
        analysis.syntax.subject = "我们"
        analysis.syntax.predicate = "开会讨论"
        analysis.syntax.objects = ["这个计划"]
        analysis.syntax.grammarPoints = [.init(point: "开会讨论", explanation: "two verbs in a row: meet in order to discuss")]
        let chinese = sentenceModel(
            speech: speech, source: "我们明天下午开会讨论这个计划。", sourceLanguage: "zh-Hans", targetLanguage: "en",
            translation: analysis.refinedTranslation, analysis: analysis
        )

        var wordings = SentenceAnalysis()
        wordings.refinedTranslation = "Could I book an appointment for tomorrow afternoon?"
        wordings.alternatives = [
            Wording(text: "Can I come in tomorrow afternoon?", register: "口语", usage: "对诊所、理发店等打电话时最自然。"),
            Wording(text: "I would like to schedule an appointment for tomorrow afternoon.", register: "正式",
                    usage: "适合写邮件，或与公司、机构联系。"),
        ]
        wordings.notes = ["“预约”用 appointment；订餐厅或酒店要说 reservation。"]
        let expressed = sentenceModel(
            speech: speech, source: "我想预约明天下午", sourceLanguage: "zh-Hans", targetLanguage: "en",
            translation: wordings.refinedTranslation, analysis: wordings
        )

        func longModel() -> PanelModel {
            sentenceModel(
                speech: speech,
                source: "When the committee finally reconvened after a long and rather contentious break, "
                    + "the chair asked everyone to set aside their disagreements (at least for the afternoon) "
                    + "and to consider the Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogochuchaf report on its merits.",
                sourceLanguage: "en", targetLanguage: "zh-Hans",
                translation: "委员会在一段漫长而颇具争议的休会后终于复会，主席请大家暂时放下分歧，就报告本身进行审议。"
            )
        }
        let long = longModel()
        let longExpanded = longModel()
        longExpanded.sourceExpanded = true
        let lineBreak = sentenceModel(
            speech: speech, source: "The first line ends here.\nThe second line follows it.",
            sourceLanguage: "en", targetLanguage: "zh-Hans", translation: "第一行到此结束。\n第二行紧随其后。"
        )
        // Keep the original fixture text on the plain-text path.
        let overBound = sentenceModel(
            speech: speech,
            source: Array(repeating: "Every word here counts towards the bound.", count: 9).joined(separator: " "),
            sourceLanguage: "en", targetLanguage: "zh-Hans",
            translation: "这里的每个词都计入上限。",
            maxTokenisedWords: 60
        )

        return [
            Fixture(name: "sentence-en-source", model: englishModel(), compactDiffers: true),
            Fixture(name: "sentence-en-source-highlight", model: highlighted) { speech, synthesiser in
                guard let request = highlighted.passageRequest else { return }
                speech.speak(request)
                highlighted.startedPassageText = request.text
                synthesiser.report((english as NSString).range(of: "meeting"))
            },
            Fixture(name: "sentence-en-source-caption", model: captioned) { speech, _ in
                guard let side = captioned.tokenisedSide, let context = captioned.context,
                      let run = side.runs.firstIndex(where: { $0.kind == .word && $0.text == "record" }),
                      let request = SentenceSpeech.tokenRequest(
                          cardID: context.cardID, side: side, run: run, accent: .british, reading: nil
                      ) else { return }
                speech.speak(request)
            },
            Fixture(name: "sentence-en-source-translating", model: translating),
            Fixture(name: "sentence-copied", model: copied),
            Fixture(name: "sentence-zh-source", model: chinese, compactDiffers: true),
            Fixture(name: "sentence-wordings", model: expressed),
            Fixture(name: "sentence-long", model: long),
            Fixture(name: "sentence-long-expanded", model: longExpanded),
            Fixture(name: "sentence-line-break", model: lineBreak),
            Fixture(name: "sentence-over-bound", model: overBound),
        ]
    }
}
