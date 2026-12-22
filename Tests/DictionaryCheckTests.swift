import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import GlossPop

/// Runs a corpus of look-ups through the real flow on this Mac, with its dictionaries, spelling checkers and
/// voices, and writes what each card shows, what it would read aloud, a picture of it and whether it met
/// the case's expectations.
///
/// Opt-in: `GLOSSPOP_CHECK_CORPUS` names the corpus (a JSON array of cases) and `GLOSSPOP_CHECK_OUT` the
/// folder for the report; xcodebuild passes them when they are prefixed with `TEST_RUNNER_`. Without them
/// the test is skipped. `GLOSSPOP_CHECK_MODEL` and `GLOSSPOP_CHECK_SERVER` name a local model and its
/// llama-server for quick translations and sentences, `GLOSSPOP_CHECK_AI` a loopback AI endpoint
/// (Anthropic format) and `GLOSSPOP_CHECK_ONLY` a comma-separated list of case ids or areas to run.
///
/// Nothing is kept: the settings live in the argument domain for the run, history is off, the vocabulary
/// is in memory, and speech goes to a recorder; audio is only ever rendered to memory.
@MainActor
final class DictionaryCheckTests: XCTestCase {
    private final class Surface: ResultSurface {
        let model: PanelModel
        var isVisible = true
        init(compact: Bool) { model = PanelModel(compact: compact) }
        func present() {}
        func refresh() {}
        func refreshWhileStreaming() {}
        func dismiss() {}
    }

    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    func testCorpus() async throws {
        guard let corpusPath = environment["GLOSSPOP_CHECK_CORPUS"], let outPath = environment["GLOSSPOP_CHECK_OUT"] else {
            throw XCTSkip("Set GLOSSPOP_CHECK_CORPUS and GLOSSPOP_CHECK_OUT to run the dictionary check.")
        }
        let cases = try selected(JSONDecoder().decode([CheckCase].self, from: Data(contentsOf: URL(fileURLWithPath: corpusPath))))
        let out = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: out.appendingPathComponent("cards"), withIntermediateDirectories: true)

        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging(settings()) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }

        let recorder = FakeSpeechSynthesiser()
        let calibrator = IPACalibrator(renderer: SystemSpeechSampleRenderer(ledger: AbandonmentLedger()))
        let speech = SpeechController<CardSpeechID>(
            synthesiser: recorder, preferences: { SpeechPreferences(accent: .british, rate: .normal) },
            calibrator: calibrator, notificationCenter: NotificationCenter()
        )
        await speech.loadVoices().value
        var trusted: [String: Bool] = [:]
        for accent in [EnglishAccent.british, .american] {
            guard let voice = SpeechVoicePolicy.voice(forContent: "en", accent: accent, in: speech.voices) else { continue }
            _ = await calibrator.calibrate(voice).value
            trusted[voice.identifier] = calibrator.trustsTranscriptions(for: voice)
        }
        let services = TranslationServices(
            launchMode: AppLaunchMode(arguments: ["GlossPop"]), speech: speech,
            vocabularyStore: .transient(), openSettings: {}
        )
        defer { services.stopLocalServer() }
        let audio = AudioCheck(voices: speech.voices)
        let ear = SpeechCheck(speech: speech, recorder: recorder, listener: Listener())
        let hasRealAI = environment["GLOSSPOP_CHECK_REAL_AI"] == "1"

        var results: [CaseResult] = []
        for check in cases {
            if check.needsAI == true, !hasRealAI {
                var result = CaseResult(check: check, model: PanelModel(compact: true))
                result.outcome = .notRun
                results.append(result)
                continue
            }
            if check.route == "speech" {
                var result = CaseResult(check: check, model: PanelModel(compact: true))
                let language = check.language ?? services.classify(check.text).sourceCode
                result.problems = await ear.problems(of: check, language: language, result: &result)
                result.settle(check)
                results.append(result)
                continue
            }
            let surface = Surface(compact: true)
            surface.model.speech = speech
            let current = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            var ownServices: TranslationServices?
            if let changes = check.settings {
                UserDefaults.standard.setVolatileDomain(current.merging(changes) { $1 }, forName: UserDefaults.argumentDomain)
                ownServices = TranslationServices(
                    launchMode: AppLaunchMode(arguments: ["GlossPop"]), speech: speech, vocabularyStore: .transient(), openSettings: {}
                )
            }
            defer {
                ownServices?.stopLocalServer()
                if check.settings != nil { UserDefaults.standard.setVolatileDomain(current, forName: UserDefaults.argumentDomain) }
            }
            let services = ownServices ?? services
            let flow = TranslationFlow(surface: surface, services: services)
            let start = ContinuousClock().now
            let copied = check.route == "copied" ? CopiedTextPolicy.query(check.text) : nil
            let typed = check.route == "typing"
                ? LookUpSuggestions.suggestions(for: check.text, languages: ["en"], source: SystemSuggestionSource()).map(\.text)
                : nil
            let read = check.route == "ocr" ? try await recognised(check.text) : nil
            if check.route != "typing", check.route != "copied" || copied != nil {
                run(check, copied: copied ?? read, on: flow, services: services)
                await settle(flow, surface.model)
            }
            var result = CaseResult(check: check, model: surface.model)
            if check.route == "copied" { result.copied = copied ?? "" }
            result.read = read
            result.typed = typed
            let elapsed = (ContinuousClock().now - start).components
            result.seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            result.speech = spokenReadings(of: surface.model, speech: speech, recorder: recorder)
            result.tokens = tokenReadings(of: surface.model, speech: speech, recorder: recorder)
            result.given = textsGivenToTheVoice(of: surface.model, speech: speech, recorder: recorder)
            if let candidates = check.expect?.soundsLike {
                result.sounds = await audio.verdict(of: result, check: check, candidates: candidates)
            }
            result.problems = Expectations.problems(of: result, check: check)
            if let twin = check.expect?.sameAs ?? check.expect?.sameEntryAs {
                let other = Surface(compact: true)
                other.model.speech = speech
                let second = TranslationFlow(surface: other, services: services)
                var copy = check
                copy.text = twin
                run(copy, copied: nil, on: second, services: services)
                await settle(second, other.model)
                result.problems += Expectations.differences(
                    result, CaseResult(check: copy, model: other.model), entryOnly: check.expect?.sameAs == nil
                )
                second.cancel()
            }
            if let sounds = check.expect?.sounds, let side = surface.model.tokenisedSide {
                result.problems += await ear.readingProblems(sounds, in: side, notes: &result.readings)
            }
            result.settle(check)
            let picture = out.appendingPathComponent("cards/\(check.fileName).png")
            // The longest entries ("get", "go") scroll on screen, but are taller than one picture can be.
            let isTooTall = (surface.model.systemEntry?.body.split(separator: "\n").count ?? 0) > 300
            if surface.model.hasContent, !CardRenderAid.render(surface.model, dark: false, to: picture), !isTooTall {
                result.problems.append("render failed")
                result.outcome = .fail
            }
            flow.cancel()
            results.append(result)
        }

        let report = Report(
            date: ISO8601DateFormatter().string(from: Date()),
            system: ProcessInfo.processInfo.operatingSystemVersionString, preferredLanguages: Locale.preferredLanguages,
            trustedVoices: trusted,
            settings: settings().mapValues { "\($0)" }, results: results
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(report).write(to: out.appendingPathComponent("report.json"))
        try report.markdown.write(to: out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
        let failed = results.filter { $0.outcome == .fail }
        XCTAssertFalse(trusted.isEmpty, "no English voice to calibrate")
        XCTAssertTrue(trusted.values.allSatisfy { $0 }, "a voice failed calibration: \(trusted)")
        XCTAssertTrue(failed.isEmpty, "\(failed.count) of \(results.count) cases have problems; see report.md")
    }

    /// Opt-in (`GLOSSPOP_CHECK_SOAK`): many look-ups, renders and pictures in a row do not slow down or keep memory.
    func testSoak() async throws {
        guard let rounds = environment["GLOSSPOP_CHECK_SOAK"].flatMap(Int.init), rounds > 0 else {
            throw XCTSkip("Set GLOSSPOP_CHECK_SOAK to the number of look-ups for the soak test.")
        }
        let saved = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        UserDefaults.standard.setVolatileDomain(saved.merging(settings()) { $1 }, forName: UserDefaults.argumentDomain)
        defer { UserDefaults.standard.setVolatileDomain(saved, forName: UserDefaults.argumentDomain) }
        let speech = SpeechController<CardSpeechID>(synthesiser: FakeSpeechSynthesiser(), notificationCenter: NotificationCenter())
        await speech.loadVoices().value
        let services = TranslationServices(
            launchMode: AppLaunchMode(arguments: ["GlossPop"]), speech: speech, vocabularyStore: .transient(), openSettings: {}
        )
        defer { services.stopLocalServer() }
        let words = ["hedge", "went", "naïve", "give up", "银行", "对牛弹琴", "record", "μ", "check-in", "analyses"]
        let surface = Surface(compact: true)
        surface.model.speech = speech
        let flow = TranslationFlow(surface: surface, services: services)

        // The run loop is asked every 20 ms; the longest silence is the longest stall of the main thread.
        var last = ContinuousClock().now, stall = Duration.zero
        let pulse = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                let now = ContinuousClock().now
                stall = max(stall, now - last - .milliseconds(20))
                last = now
            }
        }
        defer { pulse.cancel() }
        func lookUp(_ index: Int) async -> Duration {
            let start = ContinuousClock().now
            flow.lookUp(words[index % words.count])
            await settle(flow, surface.model)
            return ContinuousClock().now - start
        }
        func average(_ times: ArraySlice<Duration>) -> Duration { times.reduce(.zero, +) / max(times.count, 1) }
        for index in 0..<50 { _ = await lookUp(index) }   // warm up
        let before = Self.memory()
        stall = .zero
        last = ContinuousClock().now
        var times: [Duration] = []
        for index in 0..<rounds { times.append(await lookUp(index)) }
        let after = Self.memory()
        let quarter = max(rounds / 4, 1)
        let early = average(times.prefix(quarter)), late = average(times.suffix(quarter))
        print("soak: \(rounds) look-ups, early \(early), late \(late), memory \(before) → \(after) MB, longest stall \(stall)")
        XCTAssertLessThan(late, early * 2 + .milliseconds(20), "look-ups slow down")
        XCTAssertLessThan(after - before, 60, "memory grows by \(after - before) MB")
        XCTAssertLessThan(stall, .milliseconds(250), "the main thread stalls")

        // Speech: time to the first sound, a hundred times.
        guard let voice = SpeechVoicePolicy.voice(forContent: "en", accent: .british, in: speech.voices) else { return }
        let renderer = SystemSpeechSampleRenderer(timeout: 8, ledger: AbandonmentLedger())
        var renders: [Duration] = []
        for index in 0..<100 {
            let start = ContinuousClock().now
            _ = await renderer.samples(text: words[index % 4], ipa: nil, voiceIdentifier: voice.identifier)
            renders.append(ContinuousClock().now - start)
        }
        print("soak: 100 renders, first ten \(average(renders.prefix(10))), last ten \(average(renders.suffix(10)))")
        XCTAssertLessThan(average(renders.suffix(10)), .milliseconds(300), "a word takes too long to say")
        XCTAssertLessThan(average(renders.suffix(10)), average(renders[5..<15]) * 2 + .milliseconds(20), "speech slows down")

        let ocrStart = Self.memory()
        for index in 0..<30 { _ = try await recognised("\(words[index % words.count]) and some more text") }
        XCTAssertLessThan(Self.memory() - ocrStart, 120, "screen text keeps memory")
    }

    /// The memory the system charges this process, in megabytes.
    private static func memory() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    private func selected(_ cases: [CheckCase]) -> [CheckCase] {
        guard let only = environment["GLOSSPOP_CHECK_ONLY"], !only.isEmpty else { return cases }
        let names = Set(only.split(separator: ",").map(String.init))
        return cases.filter { names.contains($0.id) || names.contains($0.area) }
    }

    /// The user's own choices: English first, Chinese second, the system dictionary first with AI for the
    /// rest, sentences offline, British readings shown and read automatically.
    private func settings() -> [String: Any] {
        var settings: [String: Any] = [
            "lang.first": "en", "lang.second": "zh-Hans",
            "dictionary.mode": DictionaryMode.offlineThenAI.rawValue,
            "translation.sentenceMode": SentenceTranslationMode.offlineOnly.rawValue,
            "speech.accentDisplay": "british", "speech.autoPlayWord": true,
            "history.enabled": false, "panel.compact": true,
        ]
        if let model = environment["GLOSSPOP_CHECK_MODEL"], let server = environment["GLOSSPOP_CHECK_SERVER"] {
            settings["translation.instantEngine"] = InstantSentenceEngine.localModel.rawValue
            settings["translation.localModelPath"] = model
            settings["translation.llamaServerPath"] = server
        } else {
            settings["translation.instantEngine"] = InstantSentenceEngine.macOS.rawValue
        }
        if let ai = environment["GLOSSPOP_CHECK_AI"] {
            settings["byok.baseURL"] = ai
            settings["byok.model"] = "check"
            settings["byok.apiFormat"] = BYOKAPIFormat.anthropic.rawValue
        } else {
            settings["byok.baseURL"] = ""
        }
        return settings
    }

    /// Hands the text over as the app does: a selection as the shortcut does, anything else (typed, pasted,
    /// copied or read from the screen) through the look-up field's own input.
    private func run(_ check: CheckCase, copied: String?, on flow: TranslationFlow, services: TranslationServices) {
        if copied == nil, check.route == "selection" {
            let prepared = SelectionText.prepared(check.text)
            let selection = prepared.isEmpty ? check.text : prepared
            let id = flow.begin()
            let classified = services.classify(selection)
            flow.translate(
                flow.context(for: selection, classified: classified), classified: classified, id: id,
                startedAt: ContinuousClock().now
            )
        } else {
            let input = LookUpInput()
            input.onSubmit = { flow.lookUp($0) }
            input.lookUp(copied ?? check.text)
        }
    }

    /// The text this Mac's Vision reads from `text` drawn as a label, as from a screenshot.
    private func recognised(_ text: String) async throws -> String {
        let label = NSAttributedString(
            string: text, attributes: [.font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black]
        )
        let size = label.boundingRect(with: NSSize(width: 860, height: 2000), options: [.usesLineFragmentOrigin]).size
        let image = NSImage(size: NSSize(width: 900, height: ceil(size.height) + 40), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            label.draw(with: rect.insetBy(dx: 20, dy: 20), options: [.usesLineFragmentOrigin])
            return true
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString).png")
        let bitmap = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let decoded = try XCTUnwrap(ScreenTextCapture.image(at: file))
        return try await ScreenTextRecogniser.text(in: decoded, languages: ["zh-Hans", "en"])
    }

    /// Waits for the request, the readings and anything still loading, up to a minute.
    private func settle(_ flow: TranslationFlow, _ model: PanelModel) async {
        await flow.currentTranslation?.value
        await flow.pronunciationLookup?.value
        let deadline = ContinuousClock().now.advanced(by: .seconds(60))
        while ContinuousClock().now < deadline {
            let busy = model.aiState == .loading || model.refining || model.comparisonState == .loading
                || model.quickTranslation?.isFinished == false
                || (model.isWordCard && model.context != nil && model.pronunciationGroups == nil
                    && flow.pronunciationLookup != nil)
            if !busy { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        await flow.pronunciationLookup?.value
    }

    /// What each headword speaker button reads, with the transcription the voice receives.
    private func spokenReadings(
        of model: PanelModel, speech: SpeechController<CardSpeechID>, recorder: FakeSpeechSynthesiser
    ) -> [SpokenReading] {
        guard let context = model.context, let headword = model.pinnedHeadword,
              let readings = PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: { _ in }).readings
        else { return [] }
        var spoken: [SpokenReading] = []
        for row in readings.rows {
            for button in row.items.compactMap(\.button) {
                let request = HeadwordReadings.request(
                    cardID: context.cardID, headword: readings.headword, language: readings.language,
                    groups: readings.groups, group: row.group, button: button
                )
                spoken.append(SpokenReading(
                    label: row.label, accent: button.accent.map { "\($0)" }, text: request.text,
                    transcription: request.transcription, applied: applied(request, speech: speech, recorder: recorder),
                    voice: recorder.last?.voice.identifier
                ))
            }
        }
        return spoken
    }

    /// What the voice is handed for the headword, or for the passage and its translation.
    private func textsGivenToTheVoice(
        of model: PanelModel, speech: SpeechController<CardSpeechID>, recorder: FakeSpeechSynthesiser
    ) -> [String] {
        guard let context = model.context else { return [] }
        let texts = model.isWordCard
            ? [(context.source, HeadwordReadings.language(
                sourceLanguage: context.sourceLanguage, headword: context.source, groups: model.pronunciationGroups ?? []
              ) ?? "en")]
            : [(context.source, context.sourceLanguage), (model.finishedTranslation ?? "", context.targetLanguage)]
        return texts.compactMap { text, language in
            let request = CardSpeechRequest(id: .passage(card: context.cardID, side: .source), text: text, language: language)
            guard speech.speak(request), let last = recorder.last else { return nil }
            recorder.send(.finished(last.token))
            return last.utterance.speechString
        }
    }

    /// The reading of every word of a sentence card's tokenised side, as a tap reads it.
    private func tokenReadings(
        of model: PanelModel, speech: SpeechController<CardSpeechID>, recorder: FakeSpeechSynthesiser
    ) -> [TokenResult] {
        guard !model.isWordCard, let context = model.context, let side = model.tokenisedSide else { return [] }
        return side.runs.indices.prefix(80).compactMap { index -> TokenResult? in
            let run = side.runs[index]
            guard run.kind == .word else { return nil }
            let tokenContext = TokenContext.lookUp(run: run, in: side.text, language: side.language)
            let reading = SentenceSpeech.reading(word: run.text, context: tokenContext, accent: .british)
            guard let request = SentenceSpeech.tokenRequest(
                cardID: context.cardID, side: side, run: index, accent: .british, reading: reading
            ) else { return nil }
            return TokenResult(
                word: run.text, side: "\(side.side)", label: reading.label, transcription: request.transcription,
                applied: applied(request, speech: speech, recorder: recorder), printed: reading.printed
            )
        }
    }

    /// Speaks `request` to the recorder and returns the transcription its utterance carries, if any.
    private func applied(
        _ request: CardSpeechRequest, speech: SpeechController<CardSpeechID>, recorder: FakeSpeechSynthesiser
    ) -> String? {
        let before = recorder.spoken.count
        guard speech.speak(request), recorder.spoken.count > before, let last = recorder.last else { return nil }
        recorder.send(.finished(last.token))
        let text = last.utterance.attributedSpeechString
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        var found: [String] = []
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let ipa = value as? String { found.append(ipa) }
        }
        return found.isEmpty ? nil : found.joined(separator: " | ")
    }
}

// MARK: - Corpus

struct CheckCase: Decodable {
    let id: String
    let area: String
    var text: String
    /// How the text arrives: typed (nil), "selection", "copied", "typing", "ocr", or "speech" for a passage that
    /// is only read aloud.
    var route: String?
    /// Route "speech": the language of the text, when it is not left to detection.
    var language: String?
    var expect: Expectation?
    var note: String?
    /// Why the case is expected to fail for now: a limit of the system, the model or the app that is not fixed.
    var known: String?
    /// Judges what the AI dictionary writes, which the loopback stand-in cannot.
    var needsAI: Bool?
    /// Settings for this case only, over those of the run: an AI model that refuses the key, a local model that is gone.
    var settings: [String: String]?

    var fileName: String { id.replacingOccurrences(of: "/", with: "-") }
}

/// What a case must show. Every field is optional; only those given are checked.
struct Expectation: Decodable {
    /// word, phrase, sentence, expression or comparison.
    var kind: String?
    var kindIn: [String]?
    /// Nothing is looked up at all (white space).
    var notLookedUp: Bool?
    var sourceLanguage: String?
    var targetLanguage: String?
    var asksForWordings: Bool?
    /// Whether the system dictionary answers.
    var system: Bool?
    /// The entry the word leads to is headed by one of these ("go" for "went").
    var lemma: [String]?
    /// The dictionary's entry names each of these too, as another entry the form may belong to.
    var mentions: [String]?
    /// The entry's headword with this very spelling and case, and headwords it must not have.
    var exactLemma: String?
    var lemmaNot: [String]?
    /// The card says what the text means, not only "past tense → go".
    var hasMeaning: Bool?
    /// Kind, entry and readings are the same as for this text; or only the entry is.
    var sameAs: String?
    var sameEntryAs: String?
    /// The headword the card pins, compared case-insensitively.
    var headword: String?
    /// The same with its case, accents and marks; and headwords it must not pin.
    var exactHeadword: String?
    var headwordNot: [String]?
    /// Every one of these is offered under "Did you mean".
    var suggests: [String]?
    /// One of these is offered, or the dictionary has an entry anyway.
    var suggestsOrEntry: [String]?
    var noSuggestions: Bool?
    /// Each appears in the printed pronunciation rows.
    var printed: [String]?
    /// The transcription of the first British speaker button, as the dictionary gives it; "" for none.
    var speaks: String?
    /// Per word of a sentence: the transcription its tap carries, as the dictionary gives it, or null for none.
    var tokens: [String: String?]?
    /// The British and American transcriptions of the headword, in any notation.
    var ipa: String?
    var ipaUS: String?
    var ipaNot: String?
    /// The printed pinyin, whatever its spaces.
    var pinyin: String?
    /// Each of these is among the readings a Chinese word is printed with, the first one first.
    var readings: [String]?
    /// Per word of a sentence, how it must sound when tapped and when the sentence is read, and the other reading
    /// it must not be taken for.
    var sounds: [String: [String]]?
    /// Each appears in the translation or the quick translation.
    var translationHas: [String]?
    /// One of these regular expressions is found in the translation or the quick translation.
    var translationMatches: [String]?
    /// None of these regular expressions is.
    var translationLacks: [String]?
    /// One of these regular expressions is found in the entry, the translation or the quick translation; none of
    /// `meaningLacks` is.
    var meaningMatches: [String]?
    var meaningLacks: [String]?
    /// The same for what the AI dictionary wrote.
    var cardMatches: [String]?
    /// The card has an entry, a translation or a quick translation.
    var translates: Bool?
    /// How many paragraphs, lines or sentences the translation keeps.
    var paragraphs: Int?
    var lines: Int?
    var sentences: Int?
    /// A long text is translated whole, or the card says that it is not.
    var completeOrNoted: Bool?
    /// No quick translation is shown.
    var noQuick: Bool?
    /// Route "speech": the passage is heard as one of these wordings, and as none of `saysNot`.
    var says: [String]?
    var saysNot: [String]?
    /// Beside `says`: patterns for what is heard, where several wordings are fine.
    var hears: [String]?
    /// Route "speech": the samples must be the very same as one of these, where a transcription would not tell
    /// ("zed" and "zee").
    var saysExactly: [String]?
    /// Route "speech": it sounds more like this than like any of `thanTo`: homophones that show which reading of a
    /// Chinese character the voice took.
    var closerTo: String?
    var thanTo: [String]?
    /// The Cambridge Dictionary term; "" for no link.
    var cambridge: String?
    var hasCambridge: Bool?
    /// The term the bookmark saves.
    var vocabulary: String?
    /// The card says that something failed, in a sentence, and is not left empty.
    var failureShown: Bool?
    /// Route "speech": the language of the voice that reads it.
    var voice: String?
    /// The first word's reading (or the headword's) sounds the same as one of these texts read plainly.
    var soundsLike: [String]?
    /// Each appears in the text the voice is given for the headword, or for the passage or its translation.
    var given: [String]?
    /// The word of a sentence whose tap `soundsLike` judges; the first with a transcription when nil.
    var soundsOf: String?
    /// The text may come back unchanged, in its own script (an address, a file name, code).
    var mayEcho: Bool?
    /// The numbers may be rewritten ("1990s" as "20世纪90年代").
    var mayRewriteNumbers: Bool?
    /// Something on the card (message, translation, entry) contains each of these.
    var shows: [String]?
    /// Route "copied": whether the text is looked up when copied.
    var lookedUp: Bool?
    /// Route "typing": each of these is offered while typing the text.
    var offers: [String]?
    /// Route "ocr": the text read from the picture, with white space collapsed.
    var reads: String?
}

// MARK: - Results

struct SpokenReading: Encodable {
    let label: String
    let accent: String?
    let text: String
    let transcription: String?
    let applied: String?
    let voice: String?
}

struct TokenResult: Encodable {
    let word: String
    let side: String
    let label: String?
    let transcription: String?
    let applied: String?
    let printed: String?
}

enum Outcome: String, Encodable {
    case pass, fail
    /// Fails for the reason the case gives.
    case known
    /// Expected to fail, but passes now: the reason can go.
    case fixed
    case notRun
}

struct CaseResult: Encodable {
    var id: String
    var area: String
    var text: String
    var note: String?
    var kind: String?
    var sourceLanguage: String?
    var targetLanguage: String?
    var asksForWordings: Bool?
    var systemHeadword: String?
    var redirect: Bool
    var systemBody: String?
    var headword: String?
    var spokenHeadword: String?
    var groups: [String]
    var printed: [String]
    var quick: String?
    var aiState: String
    var aiHeadword: String?
    var aiNote: String?
    var message: String?
    var translation: String?
    var subtitle: String
    var suggestions: [String]
    var cambridge: String?
    var vocabulary: String?
    var autoPlay: String?
    var speech: [SpokenReading] = []
    var tokens: [TokenResult] = []
    var given: [String] = []
    var sounds: String?
    /// Route "copied": what was looked up, "" when nothing.
    var copied: String?
    /// Route "typing": the suggestions offered.
    var typed: [String]?
    /// Route "ocr": the text read from the picture.
    var read: String?
    /// Route "speech": what the voice was heard to say.
    var heard: String?
    /// How the words of `sounds` were read.
    var readings: [String] = []
    /// Why the case is expected to fail, if it is.
    var known: String?
    var outcome = Outcome.pass
    var problems: [String] = []
    var seconds: Double = 0
    /// The whole entry, for checks; the report keeps its beginning.
    var fullBody = ""

    /// The transcriptions of every reading, by accent; an unlabelled one counts for both.
    var transcriptions: [String: [String]] = [:]

    private enum CodingKeys: String, CodingKey {
        case id, area, text, note, kind, sourceLanguage, targetLanguage, asksForWordings, systemHeadword, redirect, systemBody
        case headword, spokenHeadword, groups, printed, quick, aiState, aiHeadword, aiNote, message, translation, subtitle
        case suggestions, cambridge, vocabulary, autoPlay, speech, tokens, given, sounds, copied, typed, read, heard, readings
        case known, outcome, problems, seconds
    }

    mutating func settle(_ check: CheckCase) {
        known = check.known
        switch (problems.isEmpty, check.known == nil) {
        case (true, true): outcome = .pass
        case (true, false): outcome = .fixed
        case (false, true): outcome = .fail
        case (false, false): outcome = .known
        }
    }

    @MainActor
    init(check: CheckCase, model: PanelModel) {
        id = check.id
        area = check.area
        text = check.text
        note = check.note
        let context = model.context
        kind = context.map { "\($0.kind)" }
        sourceLanguage = context?.sourceLanguage
        targetLanguage = context?.targetLanguage
        asksForWordings = context?.asksForWordings
        systemHeadword = model.systemEntry?.headword
        redirect = model.systemEntryIsRedirect
        systemBody = model.systemEntry.map { String($0.body.prefix(240)) }
        fullBody = model.systemEntry?.body ?? ""
        headword = model.pinnedHeadword?.text
        spokenHeadword = model.spokenHeadword
        for variant in (model.pronunciationGroups ?? []).flatMap(\.variants) {
            for accent in variant.accent.map({ ["\($0)"] }) ?? ["british", "american"] { transcriptions[accent, default: []].append(variant.ipa) }
        }
        groups = (model.pronunciationGroups ?? []).map { group in
            group.label + ": " + group.variants.map { ($0.accent.map { "\($0) " } ?? "") + $0.ipa }.joined(separator: ", ")
        }
        if let pinned = model.pinnedHeadword {
            let header = PinnedWordCardHeadword(model: model, headword: pinned, onResultEvent: { _ in })
            let rows = header.readings?.rows.map { row in
                ([row.label] + row.items.compactMap(\.text)).filter { !$0.isEmpty }.joined(separator: " ")
            } ?? []
            printed = rows.isEmpty ? [header.printedPronunciation].filter { !$0.isEmpty } : rows
        } else {
            printed = []
        }
        quick = model.quickTranslation?.text
        aiState = "\(model.aiState)"
        aiHeadword = model.aiEntry?.headword
        aiNote = model.aiNote.isEmpty ? nil : model.aiNote
        message = model.instant.isEmpty ? nil : model.instant
        translation = model.refined.isEmpty ? nil : model.refined
        subtitle = model.subtitle
        suggestions = model.spellingSuggestions
        cambridge = model.dictionaryTerm
        vocabulary = model.vocabularyDraft?.term
        autoPlay = model.autoPlayRequest(
            enabled: true, isAid: false, readingAccent: .british, lastAutoPlayedCardID: nil
        ).map { $0.text + ($0.transcription.map { " @\($0)" } ?? "") }
    }
}

struct Report: Encodable {
    let date: String
    /// The system, whose dictionaries, voices and recogniser the results depend on.
    let system: String
    let preferredLanguages: [String]
    let trustedVoices: [String: Bool]
    let settings: [String: String]
    let results: [CaseResult]

    var markdown: String {
        func count(_ outcome: Outcome, in results: [CaseResult]) -> Int { results.filter { $0.outcome == outcome }.count }
        var lines = [
            "# Dictionary check", "",
            "\(system). \(results.count) cases: \(count(.pass, in: results)) pass, \(count(.fail, in: results)) fail, "
                + "\(count(.known, in: results)) known gaps, \(count(.fixed, in: results)) known gaps that pass now, "
                + "\(count(.notRun, in: results)) not run (they need a real AI model). Voices trusted: "
                + trustedVoices.map { "\($0.key) \($0.value)" }.sorted().joined(separator: ", "), "",
        ]
        let areas = Dictionary(grouping: results, by: \.area).sorted { $0.key < $1.key }
        lines.append("| Area | Cases | Pass | Fail | Known | Passes now | Not run |")
        lines.append("|---|---|---|---|---|---|---|")
        for (area, cases) in areas {
            let counts = [Outcome.pass, .fail, .known, .fixed, .notRun].map { "\(count($0, in: cases))" }
            lines.append("| \(area) | \(cases.count) | \(counts.joined(separator: " | ")) |")
        }
        lines.append("")
        for (outcome, title) in [(Outcome.fail, "Failures"), (.fixed, "Known gaps that pass now"), (.known, "Known gaps")] {
            let listed = results.filter { $0.outcome == outcome }
            guard !listed.isEmpty else { continue }
            lines += ["# \(title)", ""]
            for result in listed {
                lines.append("## \(result.id) — `\(result.text.prefix(120).replacingOccurrences(of: "\n", with: " "))`")
                if let known = result.known { lines.append("*\(known)*") }
                lines += result.problems.map { "- \($0)" }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Checks

enum Expectations {
    @MainActor
    static func problems(of result: CaseResult, check: CheckCase) -> [String] {
        var problems: [String] = []
        func expect(_ condition: Bool, _ problem: @autoclosure () -> String) { if !condition { problems.append(problem()) } }
        // What a model wrote: a prompt's "(in English)" must never reach the card. Dictionary text has its own
        // "(in Scotland)".
        let written = [result.message, result.translation, result.quick, result.aiHeadword, result.aiNote]
            .compactMap { $0 }.joined(separator: "\n")
        let shown = [written, result.systemBody, result.subtitle].compactMap { $0 }.joined(separator: "\n")

        // Invariants, whatever the case expects.
        expect(result.aiState != "loading", "the AI section is still loading")
        let mayEcho = check.expect?.mayEcho == true
        if let quick = result.quick, let target = result.targetLanguage, !mayEcho {
            expect(TranslationFlowPolicy.isWritten(quick, in: target), "quick translation “\(quick)” is not in \(target)")
            expect(SystemDictionary.phraseNorm(quick) != SystemDictionary.phraseNorm(result.text), "quick translation echoes the input")
        }
        if result.kind == "sentence", let translation = result.translation, let target = result.targetLanguage {
            if !mayEcho {
                expect(TranslationFlowPolicy.isWritten(translation, in: target), "translation is not in \(target)")
                expect(translation.trimmingCharacters(in: .whitespacesAndNewlines) != result.text.trimmingCharacters(in: .whitespacesAndNewlines),
                       "translation echoes the input")
            }
            // "1.5 million" may come back as "150万": a number before a scale word is rewritten, not dropped.
            let rescaled = Self.numbersBeforeScaleWords(in: result.text)
            let kept = check.expect?.mayRewriteNumbers == true ? [] : numbers(in: result.text)
            for number in kept where !numbers(in: translation).contains(number) && !rescaled.contains(number) {
                problems.append("translation drops the number \(number)")
            }
        }
        // Simplified output has no Traditional character, and English output no Chinese one (MQM: wrong language).
        for text in [result.translation, result.quick].compactMap({ $0 }) where !mayEcho {
            if result.targetLanguage == "zh-Hans" {
                let foreign = text.filter { !"著乾徵瞭夥藉於".contains($0) && String($0).applyingTransform(StringTransform("Hant-Hans"), reverse: false) != String($0) }
                expect(foreign.isEmpty, "Traditional characters in the translation: \(foreign)")
            } else if result.targetLanguage == "en" {
                expect(text.range(of: #"\p{Han}"#, options: .regularExpression) == nil, "Chinese left in the translation “\(text.prefix(80))”")
            }
        }
        expect(written.range(of: #"\(in [A-Z][A-Za-z ]+\)"#, options: .regularExpression) == nil, "a prompt placeholder is shown")
        // An invisible character is a word to nobody.
        if result.kind == "word" || result.kind == "phrase", check.text.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol || $0.isPunctuation }) {
            expect(result.systemHeadword != nil || result.quick != nil || result.aiHeadword != nil || result.message != nil
                   || result.aiNote != nil || result.subtitle.contains("failed"), "the word card is empty")
        }
        if result.systemHeadword != nil {
            let body = result.fullBody
            // Each part of speech has its own paragraph.
            let glued = #"[^\s(\[A-Z.][B-H]\.\s(?:(?:transitive|intransitive|plural|or)\s)*(?:noun|verb|adjective|adverb|preposition|pronoun|conjunction)\b"#
            if let found = body.range(of: glued, options: .regularExpression) { problems.append("a section runs into the text before it: “\(body[found])”") }
            // "US = colour" is no meaning when "colour" has an entry; "= shall not" is all there is to say.
            if !body.contains("→ "), SystemDictionary.equivalents(in: body).contains(where: { SystemDictionary.lookup($0.headword) != nil }) {
                problems.append("the entry only names another word: “\(body.prefix(80))”")
            }
            expect(body.range(of: #"(?m)^\s*[,;.)\]›»，。；）]"#, options: .regularExpression) == nil, "a line of the entry begins with punctuation")
        }
        if let headword = result.systemHeadword {
            expect(headword.range(of: #"\s(?:British|US|informal|formal|literary|technical|[A-H]\.)(?:,|\s|$)"#, options: .regularExpression) == nil
                   || headword.contains(", "), "the headword has a label: “\(headword)”")
        }
        for reading in result.speech where reading.transcription != nil && reading.applied == nil {
            problems.append("the \(reading.accent ?? "plain") button's transcription /\(reading.transcription ?? "")/ never reaches the voice")
        }
        for token in result.tokens where token.transcription != nil && token.applied == nil {
            problems.append("“\(token.word)”: transcription /\(token.transcription ?? "")/ never reaches the voice")
        }

        guard let want = check.expect else { return problems }
        if let kind = want.kind { expect(result.kind == kind, "kind \(result.kind ?? "none"), expected \(kind)") }
        if let kinds = want.kindIn { expect(kinds.contains(result.kind ?? ""), "kind \(result.kind ?? "none"), expected \(kinds.joined(separator: " or "))") }
        if want.notLookedUp == true { expect(result.kind == nil, "white space is looked up as a \(result.kind ?? "")") }
        if let language = want.sourceLanguage {
            expect(result.sourceLanguage == language, "source language \(result.sourceLanguage ?? "none"), expected \(language)")
        }
        if let language = want.targetLanguage {
            expect(result.targetLanguage == language, "target language \(result.targetLanguage ?? "none"), expected \(language)")
        }
        if let wordings = want.asksForWordings {
            expect(result.asksForWordings == wordings, "asks for wordings: \(result.asksForWordings.map(String.init) ?? "none")")
        }
        if let system = want.system {
            expect((result.systemHeadword != nil) == system, system ? "no system entry" : "unexpected system entry “\(result.systemHeadword ?? "")”")
        }
        if let lemma = want.lemma {
            // "axe, US ax" is headed by either spelling; a card of a form names its word in the entry ("→ go").
            let heads = (result.systemHeadword ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            expect(lemma.contains { word in heads.contains(word.lowercased()) || result.fullBody.range(of: "→ \(word)(?![\\p{L}])", options: [.regularExpression, .caseInsensitive]) != nil },
                   "leads to “\(result.systemHeadword ?? "no entry")”, expected \(lemma.joined(separator: " or "))")
        }
        let entry = result.systemHeadword.map { $0.replacingOccurrences(of: #"\s*[0-9]+$"#, with: "", options: .regularExpression) }
        if let exact = want.exactLemma { expect(entry == exact, "leads to “\(entry ?? "no entry")”, expected “\(exact)”") }
        for word in want.lemmaNot ?? [] { expect(entry != word, "leads to “\(word)”") }
        if want.hasMeaning == true, result.systemHeadword != nil {
            let own = result.fullBody.split(separator: "\n").filter { $0.range(of: #"^[^→]{0,80}→ ?[\p{L}'’ -]+[0-9]?( [A-H](, [A-H])*)?$"#, options: .regularExpression) == nil }.joined()
            expect(own.contains(where: \.isLetter), "the card only refers to another entry: “\(result.fullBody.prefix(60))”")
        }
        for word in want.mentions ?? [] {
            expect(result.systemHeadword?.lowercased() == word.lowercased() || result.fullBody.lowercased().contains(word.lowercased()),
                   "the entry does not mention “\(word)”")
        }
        if let headword = want.headword {
            expect(result.headword?.lowercased() == headword.lowercased(), "headword “\(result.headword ?? "none")”, expected “\(headword)”")
        }
        if let exact = want.exactHeadword { expect(result.headword?.replacingOccurrences(of: "’", with: "'") == exact.replacingOccurrences(of: "’", with: "'"), "headword “\(result.headword ?? "none")”, expected “\(exact)”") }
        for word in want.headwordNot ?? [] { expect(result.headword != word, "headword “\(word)”") }
        if let words = want.suggestsOrEntry {
            expect(result.systemHeadword != nil || words.contains(where: result.suggestions.contains), "neither an entry nor \(words.joined(separator: ", "))")
        }
        for word in want.suggests ?? [] where !result.suggestions.contains(where: { $0.lowercased() == word.lowercased() }) {
            problems.append("“\(word)” is not suggested (\(result.suggestions.joined(separator: ", ")))")
        }
        if want.noSuggestions == true { expect(result.suggestions.isEmpty, "unexpected suggestions: \(result.suggestions.joined(separator: ", "))") }
        for text in want.printed ?? [] where !result.printed.contains(where: { $0.contains(text) }) {
            problems.append("pronunciation does not show “\(text)” (\(result.printed.joined(separator: " | ")))")
        }
        if let speaks = want.speaks {
            let first = result.speech.first { $0.accent == "british" }?.transcription ?? ""
            expect(first == speaks, "British button gives /\(first)/, expected /\(speaks)/")
        }
        for (word, transcription) in want.tokens ?? [:] {
            guard let token = result.tokens.first(where: { $0.word == word }) else {
                problems.append("no word “\(word)” among the tokens"); continue
            }
            expect(token.transcription == transcription,
                   "“\(word)” is read /\(token.transcription ?? "as spelt")/, expected /\(transcription ?? "as spelt")/")
        }
        for (accent, wanted) in [("british", want.ipa), ("american", want.ipaUS)] {
            guard let wanted else { continue }
            let readings = result.transcriptions[accent] ?? []
            expect(readings.contains { IPACloseness.isSame($0, wanted) },
                   "\(accent) transcription is \(readings.isEmpty ? "missing" : "/" + readings.joined(separator: "/, /") + "/"), expected /\(wanted)/")
        }
        if let wrong = want.ipaNot {
            expect(!(result.transcriptions["british"] ?? []).contains { IPACloseness.isSame($0, wrong) }, "transcribed as /\(wrong)/")
        }
        if let readings = want.readings {
            let printed = result.printed.joined(separator: " / ").replacingOccurrences(of: "ɡ", with: "g").components(separatedBy: " / ")
            expect(Set(readings).isSubset(of: printed), "the readings are \(printed.joined(separator: ", ")), expected \(readings.joined(separator: ", "))")
        }
        if let pinyin = want.pinyin {
            let fold = { (text: String) in text.lowercased().replacingOccurrences(of: "ɡ", with: "g").filter { $0.isLetter } }
            expect(result.printed.contains { fold($0).contains(fold(pinyin)) }, "pinyin “\(result.printed.joined(separator: " | "))”, expected “\(pinyin)”")
        }
        let translated = [result.translation, result.quick].compactMap { $0 }.joined(separator: "\n")
        let meaning = [result.fullBody, translated].joined(separator: "\n")
        func found(_ patterns: [String], in text: String) -> [String] { patterns.filter { text.range(of: $0, options: .regularExpression) != nil } }
        if let patterns = want.meaningMatches {
            expect(!found(patterns, in: meaning).isEmpty, "“\(meaning.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90))” matches none of: \(patterns.joined(separator: ", "))")
        }
        for pattern in found(want.meaningLacks ?? [], in: meaning) { problems.append("the card contains \(pattern)") }
        if let patterns = want.cardMatches { expect(!found(patterns, in: written).isEmpty, "the AI wrote none of: \(patterns.joined(separator: ", "))") }
        if want.translates == true { expect(!meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "no entry and no translation") }
        if let count = want.paragraphs {
            let kept = translated.components(separatedBy: "\n\n").filter { !$0.isEmpty }.count
            expect(kept == count, "\(kept) paragraphs in the translation, expected \(count)")
        }
        if let count = want.lines {
            let kept = translated.split(separator: "\n").count
            expect(kept == count, "\(kept) lines in the translation, expected \(count)")
        }
        if let count = want.sentences {
            let kept = translated.filter { "。！？.!?".contains($0) }.count
            expect(kept == count, "\(kept) sentences in the translation, expected \(count): “\(translated)”")
        }
        if want.completeOrNoted == true {
            expect(translated.count * 5 > result.text.count || shown.contains("first") || shown.contains("limit"),
                   "\(translated.count) characters for \(result.text.count), and no notice")
        }
        for text in want.translationHas ?? [] { expect(translated.contains(text), "translation “\(translated)” lacks “\(text)”") }
        if let patterns = want.translationMatches {
            expect(patterns.contains { translated.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil },
                   "translation “\(translated)” matches none of: \(patterns.joined(separator: ", "))")
        }
        for pattern in want.translationLacks ?? [] {
            expect(translated.range(of: pattern, options: [.regularExpression, .caseInsensitive]) == nil,
                   "translation “\(translated)” contains \(pattern)")
        }
        if want.noQuick == true { expect(result.quick == nil, "an unexpected quick translation “\(result.quick ?? "")”") }
        if let cambridge = want.cambridge {
            expect((result.cambridge ?? "") == cambridge, "Cambridge link “\(result.cambridge ?? "")”, expected “\(cambridge)”")
        }
        if want.hasCambridge == true { expect(result.cambridge?.isEmpty == false, "no Cambridge link") }
        if let term = want.vocabulary { expect(result.vocabulary == term, "the bookmark saves “\(result.vocabulary ?? "nothing")”, expected “\(term)”") }
        if want.failureShown == true {
            expect(shown.range(of: #"(?i)could|couldn|can.t|fail|refus|reject|invalid|unavailable|missing|unreadable|not |no |error|check"#, options: .regularExpression) != nil,
                   "no message about the failure: “\(shown.prefix(120))”")
        }
        for text in want.shows ?? [] { expect(shown.contains(text), "the card does not show “\(text)”") }
        if let lookedUp = want.lookedUp {
            expect((result.copied?.isEmpty == false) == lookedUp, lookedUp ? "copied text is not looked up" : "copied text is looked up")
        }
        if let reads = want.reads {
            let collapse = { (text: String) in text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            expect(collapse(result.read ?? "") == collapse(reads), "OCR read “\(result.read ?? "")”")
        }
        for word in want.offers ?? [] where !(result.typed ?? []).contains(word) {
            problems.append("typing does not offer “\(word)” (\((result.typed ?? []).joined(separator: ", ")))")
        }
        for text in want.given ?? [] {
            expect(result.given.contains { $0.contains(text) }, "the voice is given “\(result.given.joined(separator: " / "))”, not “\(text)”")
        }
        if want.soundsLike != nil { expect(result.sounds?.hasPrefix("matches") == true, "sounds: \(result.sounds ?? "not rendered")") }
        return problems
    }

    /// What two look-ups that should be the same show differently.
    static func differences(_ a: CaseResult, _ b: CaseResult, entryOnly: Bool) -> [String] {
        [("entry", a.systemHeadword, b.systemHeadword), ("definition", a.fullBody, b.fullBody), ("kind", a.kind, b.kind),
         ("readings", a.groups.joined(separator: "; "), b.groups.joined(separator: "; ")),
         ("suggestions", a.suggestions.joined(separator: ", "), b.suggestions.joined(separator: ", "))]
            .prefix(entryOnly ? 2 : 5).filter { $0.1 != $0.2 }
            .map { "\($0.0) “\(($0.1 ?? "none").prefix(60))” differs from “\(($0.2 ?? "none").prefix(60))” for “\(b.text)”" }
    }

    /// The numbers in `text`, digits only, without leading zeros ("03" is "3", as a date may print it).
    static func numbers(in text: String) -> Set<String> {
        var found: Set<String> = []
        var current = ""
        func flush() {
            let trimmed = current.drop { $0 == "0" }
            if !current.isEmpty { found.insert(trimmed.isEmpty ? "0" : String(trimmed)) }
            current = ""
        }
        for character in text {
            if character.isASCII, character.isNumber { current.append(character) }
            else if [",", ".", "\u{2009}", "\u{202F}"].contains(character), !current.isEmpty { continue }
            else { flush() }
        }
        flush()
        return found
    }

    /// The numbers directly before "thousand", "million", "billion" or "trillion".
    static func numbersBeforeScaleWords(in text: String) -> Set<String> {
        guard let pattern = try? NSRegularExpression(
            pattern: "([0-9][0-9.,]*)\\s+(thousand|million|billion|trillion)\\b", options: [.caseInsensitive]
        ) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return pattern.matches(in: text, range: range).reduce(into: Set<String>()) { found, match in
            if let number = Range(match.range(at: 1), in: text) { found.formUnion(numbers(in: String(text[number]))) }
        }
    }
}

// MARK: - Audio

/// Renders a reading and candidate texts with the same system voice and compares the samples.
@MainActor
struct AudioCheck {
    let voices: [SpeechVoice]

    func verdict(of result: CaseResult, check: CheckCase, candidates: [String]) async -> String {
        let wanted = check.expect?.soundsOf
        let reading = result.tokens.first { token in wanted.map { token.word == $0 } ?? (token.transcription != nil) }
            .map { ($0.word, $0.applied) }
            ?? result.tokens.first.map { ($0.word, $0.applied) }
            ?? result.speech.first { $0.accent == "british" }.map { ($0.text, $0.applied) }
        guard let (text, ipa) = reading,
              let voice = SpeechVoicePolicy.voice(forContent: "en", accent: .british, in: voices) else { return "nothing to render" }
        let renderer = SystemSpeechSampleRenderer(timeout: 8, ledger: AbandonmentLedger())
        guard let spoken = await renderer.samples(text: text, ipa: ipa, voiceIdentifier: voice.identifier) else {
            return "the reading did not render"
        }
        for candidate in candidates {
            let sample = await renderer.samples(text: candidate, ipa: nil, voiceIdentifier: voice.identifier)
            if IPACalibration.samplesMatch(spoken, sample) { return "matches “\(candidate)”" }
        }
        return "“\(text)”\(ipa.map { " @\($0)" } ?? "") matches none of: \(candidates.joined(separator: ", "))"
    }
}

// MARK: - Speech

/// Reads passages as the speaker button does and judges what is heard.
@MainActor
struct SpeechCheck {
    let speech: SpeechController<CardSpeechID>
    let recorder: FakeSpeechSynthesiser
    let listener: Listener

    /// The utterance the voice would be handed for `text`, with the readings the sentence settles.
    private func passage(_ text: String, language: String) async -> (text: NSAttributedString, voice: String)? {
        var spans: [SpeechTranscriptionSpan] = []
        if let runs = SentenceTokens.runs(of: text, language: language) {
            let side = TokenisedSide(side: .source, language: language, text: text, runs: runs)
            spans = await PassageSpans.spans(for: side, accent: .british)
        }
        return handed(CardSpeechRequest(
            id: .passage(card: UUID(), side: .source), text: text, language: language, accent: .british, spans: spans
        ))
    }

    private func handed(_ request: CardSpeechRequest) -> (text: NSAttributedString, voice: String)? {
        let before = recorder.spoken.count
        guard speech.speak(request), recorder.spoken.count > before, let last = recorder.last else { return nil }
        recorder.send(.finished(last.token))
        // Plain utterances have no attributed text, whatever the header says.
        let attributed = last.utterance.value(forKey: "attributedSpeechString") as? NSAttributedString
        return (attributed ?? NSAttributedString(string: last.utterance.speechString), last.voice.identifier)
    }

    func problems(of check: CheckCase, language: String, result: inout CaseResult) async -> [String] {
        guard let passage = await passage(check.text, language: language) else { return ["nothing is read aloud (\(language))"] }
        guard let sound = await listener.sound(of: passage.text, voice: passage.voice, language: language) else { return ["the passage did not render"] }
        result.kind = "speech"
        result.sourceLanguage = language
        result.given = [passage.text.string]
        result.heard = sound.heard
        if let wanted = check.expect?.voice, AVSpeechSynthesisVoice(identifier: passage.voice)?.language.hasPrefix(wanted) != true {
            return ["read by \(passage.voice), not a \(wanted) voice"]
        }
        var problems: [String] = []
        func other(_ wording: String) async -> Listener.Sound? { await listener.sound(of: wording, voice: passage.voice, language: language) }

        // Heard letter for letter as written, where nothing in the text could be dropped or misnamed unnoticed.
        let isPlain = check.text.range(of: #"^[A-Za-z0-9 .,'’“”?!:;£$€%&\p{script=Han}，。？！]+$"#, options: .regularExpression) != nil
        let isHeardAsWritten = isPlain && sound.heard.map { Listener.plain($0) == Listener.plain(check.text) } == true
        var saysRight = check.expect?.says == nil && check.expect?.saysExactly == nil && check.expect?.hears == nil
        for (wordings, isExact) in [(check.expect?.says, false), (check.expect?.saysExactly, true)] {
            guard let wordings else { continue }
            var matched = !isExact && isHeardAsWritten
            if !isExact, let patterns = check.expect?.hears, let heard = sound.heard {
                matched = matched || patterns.contains { heard.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
            }
            var transcripts: [String] = []
            for wording in wordings where !matched {
                guard let wanted = await other(wording) else { continue }
                matched = isExact ? Listener.isIdentical(sound, wanted) : Listener.matches(sound, wanted)
                transcripts.append(wanted.heard ?? "?")
            }
            saysRight = saysRight || matched
            if !matched {
                problems.append("heard “\(sound.heard ?? "?")”, not “\(wordings.joined(separator: "” or “"))” (heard as “\(transcripts.joined(separator: "”, “"))”)")
            }
        }
        // The transcription writes some wrong and right readings alike ("NASA"): then only the samples tell.
        for wording in check.expect?.saysNot ?? [] {
            guard let wrong = await other(wording) else { continue }
            if Listener.isIdentical(sound, wrong) || (!saysRight && Listener.matches(sound, wrong)) { problems.append("read as “\(wording)”") }
        }
        if let right = check.expect?.closerTo, let near = await other(right) {
            let distance = Listener.distance(sound.samples, near.samples)
            for wording in check.expect?.thanTo ?? [] {
                guard let far = await other(wording) else { continue }
                let away = Listener.distance(sound.samples, far.samples)
                if away <= distance { problems.append("sounds like “\(wording)” (\(away)), not “\(right)” (\(distance))") }
            }
        }
        for text in check.expect?.given ?? [] where !passage.text.string.contains(text) {
            problems.append("the voice is given “\(passage.text.string)”, not “\(text)”")
        }
        if let sounds = check.expect?.sounds, let runs = SentenceTokens.runs(of: check.text, language: language) {
            problems += await readingProblems(
                sounds, in: TokenisedSide(side: .source, language: language, text: check.text, runs: runs), notes: &result.readings
            )
        }
        return problems
    }

    /// How each word sounds when it is tapped and inside the passage. "read#2" is the second "read".
    func readingProblems(_ sounds: [String: [String]], in side: TokenisedSide, notes: inout [String]) async -> [String] {
        var problems: [String] = []
        for (key, readings) in sounds.sorted(by: { $0.key < $1.key }) {
            let parts = key.split(separator: "#")
            let word = String(parts[0]), nth = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
            let places = side.runs.indices.filter { side.runs[$0].kind == .word && side.runs[$0].text == word }
            guard places.indices.contains(nth - 1), let wanted = readings.first else { problems.append("no word “\(key)”"); continue }
            let index = places[nth - 1]
            let run = side.runs[index]
            let context = TokenContext.lookUp(run: run, in: side.text, language: side.language)
            let reading = SentenceSpeech.reading(word: run.text, context: context, accent: .british)
            // "dʌz|dəz": either is right.
            let right = wanted.components(separatedBy: "|"), readings = right + readings.dropFirst().flatMap { $0.components(separatedBy: "|") }
            guard let request = SentenceSpeech.tokenRequest(
                cardID: UUID(), side: side, run: index, accent: .british, reading: reading
            ), let tap = handed(request) else { problems.append("“\(key)” is not read when tapped"); continue }
            if let given = request.transcription {
                notes.append("\(key): /\(given)/")
                // As close to the right reading as to any wrong one: "wuːnd" and "waʊnd" are nearly the same.
                let isNearest = right.map { IPACloseness.distance(given, $0) }.min() ?? 0
                    <= readings.dropFirst(right.count).map { IPACloseness.distance(given, $0) }.min() ?? .max
                if !isNearest || !right.contains(where: { IPACloseness.isSame(given, $0) }) { problems.append("“\(key)” is read /\(given)/, expected /\(wanted)/") }
                continue
            }
            // Left to the voice: compared by ear, tapped and inside the passage.
            let tapped = await nearest(readings, to: tap.text, range: NSRange(location: 0, length: tap.text.length), voice: tap.voice, language: side.language)
            var inside: Int?
            if let passage = await passage(side.text, language: side.language) {
                let range = NSRange(run.range, in: side.text)
                if NSMaxRange(range) <= passage.text.length, (passage.text.string as NSString).substring(with: range) == word {
                    inside = await nearest(readings, to: passage.text, range: range, voice: passage.voice, language: side.language)
                }
            }
            notes.append("\(key): as spelt, tapped \(tapped.map { readings[$0] } ?? "?"), read aloud \(inside.map { readings[$0] } ?? "?")")
            if let tapped, tapped >= right.count { problems.append("“\(key)” tapped sounds like /\(readings[tapped])/, expected /\(wanted)/") }
            if let inside, inside >= right.count { problems.append("“\(key)” in the sentence sounds like /\(readings[inside])/, expected /\(wanted)/") }
        }
        return problems
    }

    /// Which of `readings` the part of `text` at `range` sounds most like; nil when none can be rendered.
    private func nearest(_ readings: [String], to text: NSAttributedString, range: NSRange, voice: String, language: String) async -> Int? {
        guard let actual = await listener.sound(of: text, voice: voice, language: language) else { return nil }
        var best: (index: Int, distance: Float)?
        for (index, reading) in readings.enumerated() {
            guard let ipa = IPANormaliser.normalise(reading, for: .british) else { continue }
            // Inside a sentence the voice may say it without the stress ("She does it well").
            for notation in Set([ipa, reading, ipa.replacingOccurrences(of: "ˈ", with: "")]) where best?.distance != 0 {
                let marked = NSMutableAttributedString(attributedString: text)
                marked.addAttribute(NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute), value: notation, range: range)
                guard let candidate = await listener.sound(of: marked, voice: voice, language: language) else { continue }
                let distance = Listener.isIdentical(actual, candidate) ? 0 : Listener.distance(actual.samples, candidate.samples)
                if best.map({ distance < $0.distance }) ?? true { best = (index, distance) }
            }
        }
        return best?.index
    }
}
