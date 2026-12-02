import XCTest
@testable import GlossPop

private func v(_ accent: EnglishAccent?, _ ipa: String) -> PronunciationVariant {
    PronunciationVariant(accent: accent, ipa: ipa)
}

/// Group shapes as the system dictionary returns them (layout and transcriptions only).
private let recordGroups = [
    PronunciationGroup(label: "noun", variants: [v(.british, "ˈrɛkɔːd"), v(.american, "ˈrɛkərd")]),
    PronunciationGroup(label: "verb", variants: [v(.british, "rɪˈkɔːd"), v(.american, "rəˈkɔrd")]),
]

/// Counts lookups and the most that ran at once.
private final class LookUpLog: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private(set) var count = 0
    private(set) var peak = 0

    func enter() {
        lock.lock(); defer { lock.unlock() }
        count += 1
        running += 1
        peak = max(peak, running)
    }

    func leave() {
        lock.lock(); defer { lock.unlock() }
        running -= 1
    }

    var snapshot: (count: Int, peak: Int) {
        lock.lock(); defer { lock.unlock() }
        return (count, peak)
    }
}

@MainActor
private final class CurrentFlag {
    var value = true
}

/// Holds every computation until opened.
private actor ComputeGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func pass() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting.removeAll()
    }
}

@MainActor
private final class PassageTestClock {
    var now = ContinuousClock().now
    var onSleep: (@MainActor (ContinuousClock.Instant) async -> Void)?
}

final class PassageSpansTests: XCTestCase {
    private let card = UUID()

    private func side(_ text: String, _ language: String = "en", _ side: PassageSide = .source) throws -> TokenisedSide {
        let runs = try XCTUnwrap(SentenceTokens.runs(of: text, language: language))
        return TokenisedSide(side: side, language: language, text: text, runs: runs)
    }

    /// "record" before `verbBefore` in the text is tagged a verb, after it a noun; every other word
    /// has no entry.
    private func recordLookUp(verbBefore: Int = .max, log: LookUpLog? = nil) -> PassageSpans.LookUp {
        { run, text, _ in
            log?.enter()
            defer { log?.leave() }
            guard run.text.lowercased() == "record" else { return .empty }
            let offset = text.distance(from: text.startIndex, to: run.range.lowerBound)
            return TokenContext(partOfSpeech: offset < verbBefore ? "verb" : "noun", headword: "record",
                                groups: recordGroups)
        }
    }

    private func expected(_ group: Int, _ accent: EnglishAccent) throws -> String {
        try XCTUnwrap(HeadwordReadings.transcription(groups: recordGroups, group: group, accent: accent))
    }

    // MARK: Spans

    func testExpectedBehaviourRecordAsVerbAndAsNounGetsItsOwnReading() async throws {
        let text = "They record every call. The record was broken."
        let passage = try side(text)
        let split = text.distance(from: text.startIndex, to: try XCTUnwrap(text.range(of: "The record")).lowerBound)
        for accent in EnglishAccent.allCases {
            let spans = await PassageSpans.spans(for: passage, accent: accent, lookUp: recordLookUp(verbBefore: split))
            XCTAssertEqual(spans.count, 2)
            XCTAssertEqual(spans.map { String(text[$0.range]) }, ["record", "record"])
            XCTAssertEqual(spans.first?.range, text.range(of: "record"))
            XCTAssertEqual(spans.first?.transcription, try expected(1, accent), "the verb reading")
            XCTAssertEqual(spans.last?.transcription, try expected(0, accent), "the noun reading")
        }
    }

    func testEdgeCaseAWordTheDecisionAbstainsOnGetsNoSpan() async throws {
        let passage = try side("They record every call.")
        let untagged: PassageSpans.LookUp = { run, _, _ in
            run.text == "record" ? TokenContext(partOfSpeech: nil, headword: "record", groups: recordGroups) : .empty
        }
        let noEntry: PassageSpans.LookUp = { _, _, _ in TokenContext(partOfSpeech: "verb", headword: nil, groups: []) }
        let spansUntagged = await PassageSpans.spans(for: passage, accent: .british, lookUp: untagged)
        let spansNoEntry = await PassageSpans.spans(for: passage, accent: .british, lookUp: noEntry)
        XCTAssertEqual(spansUntagged, [])
        XCTAssertEqual(spansNoEntry, [])
    }

    func testEdgeCaseOtherLanguagesAndUntokenisedTextsGetNone() async throws {
        let log = LookUpLog()
        let french = try side("Ils record chaque appel.", "fr")
        let spans = await PassageSpans.spans(for: french, accent: .british, lookUp: recordLookUp(log: log))
        XCTAssertEqual(spans, [])
        XCTAssertEqual(log.snapshot.count, 0, "nothing is looked up for a language other than English")
        XCTAssertNil(PassageSpans.key(side: french, accent: .british))
        XCTAssertNil(PassageSpans.key(side: nil, accent: .british), "no tokenised side")
        XCTAssertNotNil(PassageSpans.key(side: try side("They record it.", "en-GB"), accent: .british))

        let long = Array(repeating: "record", count: SentenceTokens.maxWords + 1).joined(separator: " ")
        XCTAssertNil(SentenceTokens.runs(of: long, language: "en"), "over the word bound is not tokenised")
    }

    func testExpectedBehaviourLookupsRunConcurrentlyButBounded() async throws {
        let log = LookUpLog()
        let passage = try side("one two three four five six seven eight nine ten eleven twelve")
        let slow: PassageSpans.LookUp = { _, _, _ in
            log.enter()
            defer { log.leave() }
            Thread.sleep(forTimeInterval: 0.01)
            return .empty
        }
        _ = await PassageSpans.spans(for: passage, accent: .british, maxConcurrent: 3, lookUp: slow)
        XCTAssertEqual(log.snapshot.count, 12, "every word is looked up once")
        XCTAssertLessThanOrEqual(log.snapshot.peak, 3)
    }

    func testExpectedBehaviourACancelledWordJobSkipsItsLookup() async throws {
        let passage = try side("record")
        let word = try XCTUnwrap(passage.runs.first)
        let log = LookUpLog()
        let lookUp = recordLookUp(log: log)
        XCTAssertNotNil(PassageSpans.span(for: word, accent: .british) { lookUp(word, passage.text, passage.language) })
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return PassageSpans.span(for: word, accent: .british) { lookUp(word, passage.text, passage.language) }
        }
        let span = await cancelled.value
        XCTAssertNil(span)
        XCTAssertEqual(log.snapshot.count, 1)
    }

    // MARK: Key

    func testEdgeCaseKeyDistinguishesRepresentationsAndAccents() {
        let composed = "Café records."
        let decomposed = "Cafe\u{301} records."
        XCTAssertEqual(composed, decomposed, "canonically equal")
        XCTAssertNotEqual(PassageSpansKey(text: composed, accent: .british),
                          PassageSpansKey(text: decomposed, accent: .british))
        XCTAssertNotEqual(PassageSpansKey(text: composed, accent: .british),
                          PassageSpansKey(text: composed, accent: .american))
        XCTAssertEqual(PassageSpansKey(text: composed, accent: .american),
                       PassageSpansKey(text: String(decoding: Array(composed.utf8), as: UTF8.self), accent: .american))
    }

    // MARK: Request

    func testExpectedBehaviourPassageRequestCarriesTheSpansAndTheSameText() async throws {
        let text = "They record every call."
        let passage = try side(text)
        let spans = await PassageSpans.spans(for: passage, accent: .american, lookUp: recordLookUp())
        let key = PassageSpans.key(side: passage, accent: .american)
        let base = CardSpeechRequest(id: .passage(card: card, side: .source), text: text, language: "en")

        let request = PassageSpans.request(base, side: passage, key: key, spans: spans)
        XCTAssertEqual(request.id, base.id)
        XCTAssertTrue(SentenceSpeech.sameRepresentation(request.text, passage.text))
        XCTAssertEqual(request.spans, spans)
        XCTAssertEqual(request.spans.count, 1)
        XCTAssertEqual(request.accent, .american, "the accent the transcriptions are written in")
        XCTAssertNil(request.transcription)

        XCTAssertEqual(PassageSpans.request(base, side: passage, key: key, spans: nil), base, "not ready")
        XCTAssertEqual(PassageSpans.request(base, side: passage, key: nil, spans: spans), base)
        XCTAssertEqual(PassageSpans.request(base, side: nil, key: key, spans: spans), base, "untokenised")
        let other = TokenisedSide(side: .translation, language: "en", text: text, runs: passage.runs)
        XCTAssertEqual(PassageSpans.request(base, side: other, key: key, spans: spans), base, "another side")
        let token = CardSpeechRequest(id: .token(card: card, word: 2), text: "record", language: "en")
        XCTAssertEqual(PassageSpans.request(token, side: passage, key: key, spans: spans), token)
    }

    func testEdgeCaseSpansForAnotherRepresentationAreNotAttached() async throws {
        let composed = "The café record."
        let decomposed = "The cafe\u{301} record."
        let shown = try side(decomposed)
        let spans = await PassageSpans.spans(for: try side(composed), accent: .british, lookUp: recordLookUp())
        XCTAssertFalse(spans.isEmpty)
        let base = CardSpeechRequest(id: .passage(card: card, side: .source), text: decomposed, language: "en")
        let staleKey = PassageSpansKey(text: composed, accent: .british)
        XCTAssertEqual(PassageSpans.request(base, side: shown, key: staleKey, spans: spans), base)
    }

    func testExpectedBehaviourAutomaticReadingWaitsLongerForSpansThanAPress() {
        XCTAssertEqual(PassageSpans.waitDuration(automatic: false), .milliseconds(150))
        XCTAssertEqual(PassageSpans.waitDuration(automatic: true), .milliseconds(500))
    }

    func testEdgeCaseAWaitDropsAReplacedPassageText() {
        let id = CardSpeechID.passage(card: card, side: .translation)
        let pressed = CardSpeechRequest(id: id, text: "They record it at the café.", language: "en")
        let key = PassageSpansKey(text: pressed.text, accent: .british)

        for text in ["The record stands.", "They record it at the cafe\u{301}."] {
            let current = CardSpeechRequest(id: id, text: text, language: "en")
            XCTAssertNil(PassageSpans.requestAfterWait(
                pressed, current: current, side: nil, accent: .british, key: key, spans: nil
            ))
        }
    }

    func testEdgeCaseAWaitDropsAChangedPassageIdentityOrLanguage() {
        let pressed = CardSpeechRequest(id: .passage(card: card, side: .translation), text: "They record it.", language: "en")
        let key = PassageSpansKey(text: pressed.text, accent: .british)
        let otherCard = CardSpeechRequest(id: .passage(card: UUID(), side: .translation), text: pressed.text, language: "en")
        let otherSide = CardSpeechRequest(id: .passage(card: card, side: .source), text: pressed.text, language: "en")
        let otherLanguage = CardSpeechRequest(id: pressed.id, text: pressed.text, language: "en-GB")
        let changed: [CardSpeechRequest?] = [otherCard, otherSide, otherLanguage, nil]

        for current in changed {
            XCTAssertNil(PassageSpans.requestAfterWait(
                pressed, current: current, side: nil, accent: .british, key: key, spans: nil
            ))
        }
    }

    func testExpectedBehaviourAWaitAttachesSpansOnlyForTheCurrentAccent() throws {
        let text = "They record it."
        let range = try XCTUnwrap(text.range(of: "record"))
        let word = SentenceRun(kind: .word, text: "record", range: range)
        let side = TokenisedSide(side: .translation, language: "en", text: text, runs: [word])
        let pressed = CardSpeechRequest(id: .passage(card: card, side: .translation), text: text, language: "en")
        let key = PassageSpansKey(text: text, accent: .british)
        let spans = [SpeechTranscriptionSpan(range: range, transcription: "rɪˈkɔːd")]
        var withSpans = pressed
        withSpans.accent = .british
        withSpans.spans = spans

        XCTAssertEqual(PassageSpans.requestAfterWait(
            pressed, current: pressed, side: side, accent: .british, key: key, spans: spans
        ), withSpans)
        XCTAssertEqual(PassageSpans.requestAfterWait(
            pressed, current: pressed, side: side, accent: .american, key: key, spans: spans
        ), pressed)
        XCTAssertEqual(PassageSpans.requestAfterWait(
            pressed, current: pressed, side: side, accent: .british, key: key, spans: nil
        ), pressed)
    }

    func testExpectedBehaviourPassageSettingsDetectAccentAndFirstLanguageChanges() {
        let previous = PassageSpans.Settings(accent: .british, firstLanguage: "zh-Hans")
        XCTAssertEqual(PassageSpans.Settings(accent: .british, firstLanguage: "zh-Hans"), previous)
        XCTAssertNotEqual(PassageSpans.Settings(accent: .american, firstLanguage: "zh-Hans"), previous)
        XCTAssertNotEqual(PassageSpans.Settings(accent: .british, firstLanguage: "en"), previous)
    }

    // MARK: Store

    @MainActor
    func testExpectedBehaviourStoreKeepsTheResultForItsCardTextAndAccent() async throws {
        let passage = try side("They record every call.")
        let store = PassageSpansStore(compute: { side, accent in
            await PassageSpans.spans(for: side, accent: accent, lookUp: { run, _, _ in
                run.text == "record" ? TokenContext(partOfSpeech: "verb", headword: "record", groups: recordGroups) : .empty
            })
        })
        store.prepare(cardID: card, side: passage, accent: .british)
        let first = try XCTUnwrap(store.latestTask)
        store.prepare(cardID: card, side: passage, accent: .british)
        XCTAssertTrue(store.latestTask == first, "an unchanged text and accent start nothing")
        await first.value

        let key = try XCTUnwrap(PassageSpans.key(side: passage, accent: .british))
        XCTAssertEqual(store.spans(cardID: card, key: key)?.count, 1)
        XCTAssertFalse(store.isComputing(cardID: card, key: key))
        XCTAssertNil(store.spans(cardID: UUID(), key: key), "another card")
        XCTAssertNil(store.spans(cardID: card, key: PassageSpansKey(text: passage.text, accent: .american)))

        store.prepare(cardID: card, side: passage, accent: .american)
        XCTAssertNil(store.spans(cardID: card, key: key), "a new accent replaces the kept spans")
        await store.latestTask?.value
        XCTAssertNotNil(store.spans(cardID: card, key: PassageSpansKey(text: passage.text, accent: .american)))

        store.clear()
        XCTAssertNil(store.spans(cardID: card, key: PassageSpansKey(text: passage.text, accent: .american)))
        let french = try side("Il enregistre.", "fr")
        store.prepare(cardID: card, side: french, accent: .british)
        XCTAssertFalse(store.isComputing(cardID: card, key: PassageSpansKey(text: french.text, accent: .british)))
    }

    @MainActor
    func testEdgeCaseAResultForAStaleTextOrCardIsDropped() async throws {
        let passage = try side("They record every call.")
        let key = try XCTUnwrap(PassageSpans.key(side: passage, accent: .british))
        let gate = ComputeGate()
        let span = SpeechTranscriptionSpan(range: passage.runs[2].range, transcription: "rɪˈkɔːd")
        let store = PassageSpansStore(compute: { _, _ in
            await gate.pass()
            return [span]
        })

        // The card no longer shows this text when the result arrives.
        let current = CurrentFlag()
        store.isCurrent = { _, _ in current.value }
        store.prepare(cardID: card, side: passage, accent: .british)
        let stale = try XCTUnwrap(store.latestTask)
        current.value = false
        await gate.open()
        await stale.value
        XCTAssertNil(store.spans(cardID: card, key: key))
        XCTAssertFalse(store.isComputing(cardID: card, key: key))

        // A new card begins while the old one computes.
        let gate2 = ComputeGate()
        let store2 = PassageSpansStore(compute: { _, _ in
            await gate2.pass()
            return [span]
        })
        store2.prepare(cardID: card, side: passage, accent: .british)
        let old = try XCTUnwrap(store2.latestTask)
        store2.clear()
        let other = UUID()
        await gate2.open()
        await old.value
        XCTAssertNil(store2.spans(cardID: card, key: key))
        XCTAssertNil(store2.spans(cardID: other, key: key))
    }

    @MainActor
    func testExpectedBehaviourReplacingACardStopsTheOldBatchAndPublishesOnlyTheNewSpans() async throws {
        let first = try side("record every call")
        let second = try side("record")
        let firstKey = try XCTUnwrap(PassageSpans.key(side: first, accent: .british))
        let secondKey = try XCTUnwrap(PassageSpans.key(side: second, accent: .british))
        let started = XCTestExpectation(description: "First lookup started")
        let resume = DispatchSemaphore(value: 0)
        let log = LookUpLog()
        let lookUp = recordLookUp()
        let store = PassageSpansStore(compute: { side, accent in
            await PassageSpans.spans(for: side, accent: accent, maxConcurrent: 1) { run, text, language in
                if text == first.text {
                    log.enter()
                    defer { log.leave() }
                    if run.range.lowerBound == text.startIndex {
                        started.fulfill()
                        XCTAssertEqual(resume.wait(timeout: .now() + 2), .success)
                    }
                }
                return lookUp(run, text, language)
            }
        })
        store.prepare(cardID: card, side: first, accent: .british)
        let old = try XCTUnwrap(store.latestTask)
        let began = await XCTWaiter.fulfillment(of: [started], timeout: 1)
        XCTAssertEqual(began, .completed)
        XCTAssertEqual(log.snapshot.count, 1)

        let newCard = UUID()
        store.prepare(cardID: newCard, side: second, accent: .british)
        resume.signal()
        XCTAssertTrue(old.isCancelled)
        await old.value
        await store.latestTask?.value

        XCTAssertEqual(log.snapshot.count, 1)
        XCTAssertNil(store.spans(cardID: card, key: firstKey))
        XCTAssertEqual(store.spans(cardID: newCard, key: secondKey)?.count, 1)
    }

    @MainActor
    func testEdgeCaseAnExpiredPressDoesNotStartWaitingForSpans() async throws {
        let passage = try side("They record every call.")
        let key = try XCTUnwrap(PassageSpans.key(side: passage, accent: .british))
        let gate = ComputeGate()
        let deadline = ContinuousClock().now

        let store = PassageSpansStore(compute: { _, _ in
            await gate.pass()
            return []
        }, now: { deadline.advanced(by: .milliseconds(1)) }, sleepUntil: { _ in
            XCTFail("The deadline has already passed")
        })
        store.prepare(cardID: card, side: passage, accent: .british)
        XCTAssertTrue(store.isComputing(cardID: card, key: key))
        let expired = await store.spans(cardID: card, key: key, waitingUntil: deadline)
        XCTAssertNil(expired)

        await gate.open()
        await store.latestTask?.value
        XCTAssertEqual(store.spans(cardID: card, key: key), [])
        let readyAfterDeadline = await store.spans(cardID: card, key: key, waitingUntil: deadline)
        XCTAssertNil(readyAfterDeadline)
    }

    @MainActor
    func testExpectedBehaviourAPendingWaitSleepsUntilThePressDeadline() async throws {
        let passage = try side("They record every call.")
        let key = try XCTUnwrap(PassageSpans.key(side: passage, accent: .british))
        let gate = ComputeGate()
        let clock = PassageTestClock()
        let deadline = clock.now.advanced(by: PassageSpans.pressWait)
        let store = PassageSpansStore(compute: { _, _ in
            await gate.pass()
            return []
        }, now: { clock.now }, sleepUntil: { until in
            XCTAssertEqual(until, deadline)
            clock.now = until
        })

        let missing = await store.spans(cardID: card, key: key, waitingUntil: deadline)
        XCTAssertNil(missing)
        XCTAssertLessThan(clock.now, deadline)

        store.prepare(cardID: card, side: passage, accent: .british)
        clock.now = clock.now.advanced(by: .milliseconds(10))
        let timedOut = await store.spans(cardID: card, key: key, waitingUntil: deadline)
        XCTAssertNil(timedOut)
        XCTAssertEqual(clock.now, deadline)
        XCTAssertTrue(store.isComputing(cardID: card, key: key))
        await gate.open()
        await store.latestTask?.value
    }

    @MainActor
    func testExpectedBehaviourAResultBeforeTheDeadlineResumesTheWaitWithSpans() async throws {
        try await checkResultArrivingAtDeadlineOffset(.milliseconds(-1), shouldBeUsed: true)
    }

    @MainActor
    func testEdgeCaseAResultAfterTheDeadlineIsOnlyCachedForLaterPresses() async throws {
        try await checkResultArrivingAtDeadlineOffset(.milliseconds(1), shouldBeUsed: false)
    }

    @MainActor
    private func checkResultArrivingAtDeadlineOffset(_ offset: Duration, shouldBeUsed: Bool) async throws {
        let passage = try side("They record every call.")
        let key = try XCTUnwrap(PassageSpans.key(side: passage, accent: .british))
        let span = SpeechTranscriptionSpan(range: try XCTUnwrap(passage.text.range(of: "record")), transcription: "rɪˈkɔːd")
        let gate = ComputeGate()
        let clock = PassageTestClock()
        let deadline = clock.now.advanced(by: PassageSpans.pressWait)
        let store = PassageSpansStore(compute: { _, _ in
            await gate.pass()
            return [span]
        }, now: { clock.now }, sleepUntil: { until in
            await clock.onSleep?(until)
        })
        store.prepare(cardID: card, side: passage, accent: .british)
        let computation = try XCTUnwrap(store.latestTask)
        clock.onSleep = { [weak clock] until in
            XCTAssertEqual(until, deadline)
            clock?.now = deadline.advanced(by: offset)
            // Publish the result before the timeout can resume the waiter.
            await gate.open()
            await computation.value
        }

        let result = await store.spans(cardID: card, key: key, waitingUntil: deadline)
        XCTAssertEqual(result, shouldBeUsed ? [span] : nil)
        let ready = await store.spans(cardID: card, key: key, waitingUntil: clock.now.advanced(by: PassageSpans.pressWait))
        XCTAssertEqual(ready, [span])
    }

    // MARK: Card

    @MainActor
    func testExpectedBehaviourACardPreparesSpansForItsEnglishSideAndDropsThemOnANewCard() async throws {
        let speech = CardSpeechTestSupport.controller()
        await speech.loadVoices().value
        let store = PassageSpansStore(compute: { side, accent in
            await PassageSpans.spans(for: side, accent: accent, lookUp: { run, _, _ in
                run.text == "record" ? TokenContext(partOfSpeech: "verb", headword: "record", groups: recordGroups) : .empty
            })
        })
        let model = PanelModel(compact: false, firstLanguage: { "zh-Hans" }, passageSpans: store)
        model.speech = speech
        let cardID = UUID()
        let source = String(repeating: "word ", count: SentenceTokens.maxWords - 1) + "record."
        model.beginCard(context: PanelRequestContext(cardID: cardID, source: source, kind: .sentence,
                                                     sourceLanguage: "en", targetLanguage: "zh-Hans"))
        model.finishedTranslation = "他们记录每一通电话。"
        let side = try XCTUnwrap(model.tokenisedSide)
        XCTAssertEqual(side.runs.filter { $0.kind == .word }.count, SentenceTokens.maxWords)
        model.preparePassageSpans(accent: .british)
        await store.latestTask?.value
        let key = try XCTUnwrap(PassageSpans.key(side: side, accent: .british))
        let spans = try XCTUnwrap(store.spans(cardID: cardID, key: key))
        XCTAssertEqual(spans.count, 1)
        let span = try XCTUnwrap(spans.first)
        XCTAssertEqual(span.range, source.range(of: "record"))

        let base = try XCTUnwrap(model.passageRequest)
        let request = PassageSpans.request(base, side: side, key: key, spans: spans)
        XCTAssertTrue(SentenceSpeech.sameRepresentation(request.text, source))
        XCTAssertEqual(request.id, .passage(card: cardID, side: .source))
        XCTAssertEqual(request.spans, spans)

        model.beginCard(context: PanelRequestContext(cardID: UUID(), source: source, kind: .sentence,
                                                     sourceLanguage: "en", targetLanguage: "zh-Hans"))
        XCTAssertNil(store.spans(cardID: cardID, key: key), "a new card drops the spans")

        // A passage over the word bound is not tokenised and gets no spans.
        let long = source + " record."
        let longCard = UUID()
        model.beginCard(context: PanelRequestContext(cardID: longCard, source: long, kind: .sentence,
                                                     sourceLanguage: "en", targetLanguage: "zh-Hans"))
        model.finishedTranslation = "记录"
        XCTAssertNil(model.tokenisedSide)
        model.preparePassageSpans(accent: .british)
        XCTAssertFalse(store.isComputing(cardID: longCard, key: PassageSpansKey(text: long, accent: .british)))
        XCTAssertNil(store.spans(cardID: longCard, key: PassageSpansKey(text: long, accent: .british)))
    }
}
