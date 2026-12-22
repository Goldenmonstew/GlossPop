import XCTest
@testable import GlossPop

final class TranslationFlowPolicyTests: XCTestCase {
    func testExpectedBehaviourHotKeyIgnoresPressesDuringCaptureAndKeepsTheDebounce() {
        let shouldCapture = TranslationFlowPolicy.shouldCapture
        XCTAssertFalse(shouldCapture(false, 0.25))
        XCTAssertTrue(shouldCapture(false, 0.3))
        XCTAssertFalse(shouldCapture(true, 0.3))
        XCTAssertFalse(shouldCapture(true, 1))
    }

    func testExpectedBehaviourSupersededCaptureCannotProceed() {
        XCTAssertTrue(TranslationFlowPolicy.acceptsCapture(requestID: 1, currentRequestID: 1))
        XCTAssertFalse(TranslationFlowPolicy.acceptsCapture(requestID: 1, currentRequestID: 2))
    }

    // MARK: - Retry

    func testExpectedBehaviourClientErrorsAreNotRetried() {
        for status in [400, 401, 403, 404, 422] {
            XCTAssertFalse(
                TranslationFlowPolicy.shouldRetry(after: RefineError.http(statusCode: status, host: "api.example.com")),
                "HTTP \(status)")
        }
    }

    func testExpectedBehaviourRequestTimeout408IsRetriedAsTransient() {
        XCTAssertTrue(TranslationFlowPolicy.shouldRetry(after: RefineError.http(statusCode: 408, host: "api.example.com")))
    }

    func testExpectedBehaviourRateLimit429IsNotRetriedBecauseAnImmediateRetryHitsTheSameLimit() {
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: RefineError.http(statusCode: 429, host: "api.example.com")))
    }

    func testExpectedBehaviourServerErrorsAreRetried() {
        for status in [500, 502, 503, 504] {
            XCTAssertTrue(
                TranslationFlowPolicy.shouldRetry(after: RefineError.http(statusCode: status, host: "api.example.com")),
                "HTTP \(status)")
        }
    }

    func testExpectedBehaviourInvalidEndpointIsNotRetried() {
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: RefineError.invalidEndpoint("Invalid endpoint URL")))
    }

    func testExpectedBehaviourEmptyResponseIsRetried() {
        XCTAssertTrue(TranslationFlowPolicy.shouldRetry(after: RefineError.message("Empty model response")))
    }

    func testExpectedBehaviourTransportErrorsAreRetried() {
        for code in [URLError.Code.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost] {
            XCTAssertTrue(TranslationFlowPolicy.shouldRetry(after: URLError(code)), "\(code)")
        }
        let bridged = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertTrue(TranslationFlowPolicy.shouldRetry(after: bridged))
    }

    func testExpectedBehaviourDeterministicURLErrorsAreNotRetried() {
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: URLError(.badURL)))
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: URLError(.unsupportedURL)))
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: URLError(.appTransportSecurityRequiresSecureConnection)))
        XCTAssertFalse(TranslationFlowPolicy.shouldRetry(after: NSError(
            domain: NSURLErrorDomain, code: NSURLErrorAppTransportSecurityRequiresSecureConnection)))
    }

    func testExpectedBehaviourUnknownErrorsAreRetriedOnce() {
        struct Unknown: Error {}
        XCTAssertTrue(TranslationFlowPolicy.shouldRetry(after: Unknown()))
    }

    // MARK: - Source length limit

    func testExpectedBehaviourSelectionAtTheLimitIsNotReportedAsTruncated() {
        let source = String(repeating: "a", count: RefinePrompt.maxSourceChars)

        XCTAssertEqual(RefinePrompt.maxSourceChars, 4000)
        XCTAssertFalse(RefinePrompt.exceedsSourceLimit(source))
        XCTAssertNil(TranslationFlowPolicy.truncationNote(for: source))
    }

    func testExpectedBehaviourSelectionOneCharacterOverTheLimitReportsTheInputLimit() {
        let source = String(repeating: "a", count: RefinePrompt.maxSourceChars + 1)

        XCTAssertTrue(RefinePrompt.exceedsSourceLimit(source))
        let note = TranslationFlowPolicy.truncationNote(for: source, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(note, String(localized: "Input was limited to the first \("4,000") characters of the selection"))
        XCTAssertTrue(note?.contains("4,000") == true)
    }

    func testExpectedBehaviourTruncationNoteFormatsTheLimitForTheLocale() {
        let source = String(repeating: "a", count: RefinePrompt.maxSourceChars + 1)

        let note = TranslationFlowPolicy.truncationNote(for: source, locale: Locale(identifier: "de_DE"))

        XCTAssertTrue(note?.contains("4.000") == true)
    }

    func testExpectedBehaviourSourceLimitCountsCharactersLikeThePromptPrefix() {
        // Each family emoji is one Character but several scalars; the prompts cut with `prefix`, which
        // counts Characters, so the check must too.
        let family = "👨‍👩‍👧"
        let atLimit = String(repeating: family, count: RefinePrompt.maxSourceChars)

        XCTAssertFalse(RefinePrompt.exceedsSourceLimit(atLimit))
        XCTAssertTrue(RefinePrompt.exceedsSourceLimit(atLimit + family))
    }

    // MARK: - Missing model guidance

    func testExpectedBehaviourUnconfirmedModelNamesTheHostAndTheCompatibilityCheck() {
        let card = TranslationFlowPolicy.missingModelCard(
            for: .awaitingConfirmation(host: "api.example.com"))

        XCTAssertEqual(card.title, String(localized: "The model for \("api.example.com") isn't confirmed yet."))
        XCTAssertEqual(card.detail, String(localized: "Open Settings and run “Check compatibility” once"))
        XCTAssertTrue(card.title.contains("api.example.com"))
        XCTAssertNotEqual(card, TranslationFlowPolicy.missingModelCard(for: .notConfigured))
    }

    func testExpectedBehaviourUnconfiguredModelKeepsTheProviderGuidance() {
        let card = TranslationFlowPolicy.missingModelCard(for: .notConfigured)

        XCTAssertEqual(card.title, String(localized: "No translation model configured."))
        XCTAssertEqual(
            card.detail,
            String(localized: "Pick a provider and model in Settings (cloud / relay / local Ollama)"))
    }

    func testExpectedBehaviourReadyConfigurationFallsBackToTheProviderGuidance() {
        XCTAssertEqual(
            TranslationFlowPolicy.missingModelCard(for: .ready),
            TranslationFlowPolicy.missingModelCard(for: .notConfigured))
        XCTAssertEqual(
            TranslationFlowPolicy.missingModelWordNote(for: .ready, prefix: "System"),
            TranslationFlowPolicy.missingModelWordNote(for: .notConfigured, prefix: "System"))
    }

    func testExpectedBehaviourWordCardNamesTheUnconfirmedHostInNoteAndFooter() {
        let missing = TranslationFlowPolicy.missingModelWordNote(
            for: .awaitingConfirmation(host: "relay.example.net"), prefix: "System")

        XCTAssertEqual(
            missing.note,
            String(localized: "AI model for \("relay.example.net") not confirmed — run “Check compatibility” in Settings"))
        XCTAssertEqual(
            missing.subtitle,
            String(localized: "\("System") · AI model for \("relay.example.net") not confirmed (run “Check compatibility” in Settings)"))
        XCTAssertTrue(missing.note.contains("relay.example.net"))
        XCTAssertTrue(missing.subtitle.hasPrefix("System"))
        XCTAssertTrue(missing.subtitle.contains("relay.example.net"))
    }

    func testExpectedBehaviourWordCardKeepsTheNotConfiguredNote() {
        let missing = TranslationFlowPolicy.missingModelWordNote(for: .notConfigured, prefix: "System")

        XCTAssertEqual(missing.note, String(localized: "AI not configured — pick a model in Settings"))
        XCTAssertEqual(
            missing.subtitle,
            String(localized: "\("System") · AI not configured (pick a model in Settings)"))
    }

    // MARK: - Quick word/phrase translation

    func testExpectedBehaviourQuickTranslationTruthTable() {
        let cases: [(DictionaryMode, SentenceTranslationMode, Bool, Bool)] = [
            (.offline, .instantFirst, true, false),
            (.offline, .offlineOnly, true, false),
            (.offline, .modelOnly, true, false),
            (.offline, .instantFirst, false, false),
            (.offline, .offlineOnly, false, false),
            (.offline, .modelOnly, false, false),

            (.offlineThenAI, .instantFirst, true, true),
            (.offlineThenAI, .offlineOnly, true, true),
            (.offlineThenAI, .modelOnly, true, false),
            (.offlineThenAI, .instantFirst, false, false),
            (.offlineThenAI, .offlineOnly, false, false),
            (.offlineThenAI, .modelOnly, false, false),

            (.offlinePlusAI, .instantFirst, true, true),
            (.offlinePlusAI, .offlineOnly, true, true),
            (.offlinePlusAI, .modelOnly, true, false),
            (.offlinePlusAI, .instantFirst, false, false),
            (.offlinePlusAI, .offlineOnly, false, false),
            (.offlinePlusAI, .modelOnly, false, false),

            (.aiOnly, .instantFirst, true, true),
            (.aiOnly, .offlineOnly, true, true),
            (.aiOnly, .modelOnly, true, false),
            (.aiOnly, .instantFirst, false, false),
            (.aiOnly, .offlineOnly, false, false),
            (.aiOnly, .modelOnly, false, false),
        ]
        XCTAssertEqual(cases.count, DictionaryMode.allCases.count * SentenceTranslationMode.allCases.count * 2)
        for (dictionaryMode, sentenceMode, hasAIDictionaryEngine, expected) in cases {
            XCTAssertEqual(
                TranslationFlowPolicy.offersQuickTranslation(
                    dictionaryMode: dictionaryMode,
                    sentenceMode: sentenceMode,
                    hasAIDictionaryEngine: hasAIDictionaryEngine
                ),
                expected,
                "\(dictionaryMode) / \(sentenceMode) / hasEngine=\(hasAIDictionaryEngine)"
            )
            XCTAssertFalse(
                TranslationFlowPolicy.offersQuickTranslation(
                    dictionaryMode: dictionaryMode, sentenceMode: sentenceMode,
                    hasAIDictionaryEngine: hasAIDictionaryEngine, isLikelyMisspelling: true
                ),
                "a likely misspelling is never translated: \(dictionaryMode) / \(sentenceMode)"
            )
        }
    }

    // MARK: - Structured dictionary fallback

    func testExpectedBehaviourStructuredFallbackCoversContentFailuresAndRequestShapeHTTPStatuses() {
        let fallbackErrors: [any Error] = [
            RefineError.malformedStructuredResponse,
            RefineError.emptyStructuredResult,
            RefineError.http(statusCode: 400, host: "api.example.com"),
            RefineError.http(statusCode: 408, host: "api.example.com"),
        ]
        for error in fallbackErrors {
            XCTAssertTrue(
                TranslationFlowPolicy.shouldFallBackToPlainTranslation(after: error),
                "\(error)"
            )
        }

        struct Unknown: Error {}
        var failFastErrors: [any Error] = [401, 403, 404, 422, 429, 500, 502, 503, 504].map {
            RefineError.http(statusCode: $0, host: "api.example.com")
        }
        failFastErrors += [
            RefineError.invalidEndpoint("Invalid endpoint URL"),
            RefineError.redirectRefused(target: "https://other.example.com"),
            RefineError.message("upstream error"),
            URLError(.timedOut),
            URLError(.notConnectedToInternet),
            URLError(.networkConnectionLost),
            URLError(.cannotConnectToHost),
            URLError(.appTransportSecurityRequiresSecureConnection),
            TranslationFlowPolicy.AIDictionaryTimeoutError(seconds: 90),
            Unknown(),
        ]
        for error in failFastErrors {
            XCTAssertFalse(
                TranslationFlowPolicy.shouldFallBackToPlainTranslation(after: error),
                "\(error)"
            )
        }
    }

    // MARK: - AI dictionary time limit

    func testExpectedBehaviourAIDictionaryTimeoutErrorFormatsTheElapsedLimit() {
        let error = TranslationFlowPolicy.AIDictionaryTimeoutError(seconds: 90)
        let expected = String(localized: "No answer within \(90) seconds")
        XCTAssertEqual(error.errorDescription, expected)
        XCTAssertEqual(error.localizedDescription, expected)
    }

    func testExpectedBehaviourTimeLimitReturnsFastResultAndPropagatesFastError() async throws {
        let timeout = TranslationFlowPolicy.AIDictionaryTimeoutError(seconds: 90)
        let clock = ContinuousClock()

        let valueStart = clock.now
        let value = try await TranslationFlowPolicy.withTimeLimit(.seconds(60), timeoutError: timeout) {
            "fast"
        }
        XCTAssertEqual(value, "fast")
        XCTAssertLessThan(valueStart.duration(to: clock.now), .seconds(2))

        struct FastFailure: Error, Equatable, Sendable {}
        let errorStart = clock.now
        do {
            let _: String = try await TranslationFlowPolicy.withTimeLimit(.seconds(60), timeoutError: timeout) {
                throw FastFailure()
            }
            XCTFail("Expected FastFailure")
        } catch let error as FastFailure {
            XCTAssertEqual(error, FastFailure())
        } catch {
            XCTFail("Expected FastFailure, got \(error)")
        }
        XCTAssertLessThan(errorStart.duration(to: clock.now), .seconds(2))
    }

    func testExpectedBehaviourTimeLimitThrowsQuicklyAndCancelsSlowOperation() async {
        let timeout = TranslationFlowPolicy.AIDictionaryTimeoutError(seconds: 90)
        let cancelled = XCTestExpectation(description: "Slow operation cancelled")
        let (pending, release) = AsyncStream.makeStream(of: Void.self)
        defer { release.finish() }

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let _: String = try await TranslationFlowPolicy.withTimeLimit(.milliseconds(50), timeoutError: timeout) {
                try await withTaskCancellationHandler {
                    for await _ in pending {}
                    try Task.checkCancellation()
                    return "late"
                } onCancel: {
                    cancelled.fulfill()
                    release.finish()
                }
            }
            XCTFail("Expected timeout error")
        } catch let error as TranslationFlowPolicy.AIDictionaryTimeoutError {
            XCTAssertEqual(error, timeout)
        } catch {
            XCTFail("Expected AIDictionaryTimeoutError, got \(error)")
        }

        XCTAssertLessThan(start.duration(to: clock.now), .seconds(2))
        let didCancel = await XCTWaiter.fulfillment(of: [cancelled], timeout: 1)
        XCTAssertEqual(didCancel, .completed)
    }

    func testExpectedBehaviourCancellingTimeLimitCallerCancelsTheOperation() async {
        let timeout = TranslationFlowPolicy.AIDictionaryTimeoutError(seconds: 90)
        let started = XCTestExpectation(description: "Operation started")
        let cancelled = XCTestExpectation(description: "Operation cancelled")
        let (pending, release) = AsyncStream.makeStream(of: Void.self)
        defer { release.finish() }

        let task = Task {
            try await TranslationFlowPolicy.withTimeLimit(.seconds(60), timeoutError: timeout) {
                try await withTaskCancellationHandler {
                    started.fulfill()
                    for await _ in pending {}
                    try Task.checkCancellation()
                    return "never"
                } onCancel: {
                    cancelled.fulfill()
                    release.finish()
                }
            }
        }

        let didStart = await XCTWaiter.fulfillment(of: [started], timeout: 1)
        XCTAssertEqual(didStart, .completed)
        task.cancel()
        let didCancel = await XCTWaiter.fulfillment(of: [cancelled], timeout: 1)
        XCTAssertEqual(didCancel, .completed)

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected.
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }
}

final class SentenceTranslationPolicyTests: XCTestCase {
    private let translation = InstantSentenceTranslation(text: "Le train arrive bientôt.", sourceCode: "en", targetCode: "fr")
    private let failure = "Translation failed (Example) · request timed out"

    private struct FakeSystemSentenceTranslator: SystemSentenceTranslating {
        let result: InstantSentenceTranslationResult

        func translate(_ request: SystemSentenceTranslationRequest) async -> InstantSentenceTranslationResult {
            result
        }
    }

    private static func systemResult(
        _ result: InstantSentenceTranslationResult
    ) async -> InstantSentenceTranslationResult {
        let translator: any SystemSentenceTranslating = FakeSystemSentenceTranslator(result: result)
        return await translator.translate(SystemSentenceTranslationRequest(
            text: "The train will arrive soon.",
            sourceLanguage: Locale.Language(identifier: "en"),
            firstLanguage: "fr",
            secondLanguage: "en"
        ))
    }

    func testExpectedBehaviourSentenceTranslationDefaultsToInstantFirst() throws {
        let suite = "SentenceTranslationPolicyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(defaults.string(forKey: SentenceTranslationConfig.modeKey))
        XCTAssertEqual(SentenceTranslationConfig.mode(defaults: defaults), .instantFirst)
        defaults.set("unknown", forKey: SentenceTranslationConfig.modeKey)
        XCTAssertEqual(SentenceTranslationConfig.mode(defaults: defaults), .instantFirst)
    }

    func testExpectedBehaviourSentenceTranslationSavesEveryModeUnderOneKey() throws {
        let suite = "SentenceTranslationPolicyTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        for mode in SentenceTranslationMode.allCases {
            SentenceTranslationConfig.setMode(mode, defaults: defaults)
            let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
            XCTAssertEqual(SentenceTranslationConfig.mode(defaults: reopened), mode)
            XCTAssertEqual(reopened.persistentDomain(forName: suite) as? [String: String], [
                "translation.sentenceMode": mode.rawValue,
            ])
        }
    }

    func testExpectedBehaviourSentencePlanUsesTheInstantEngineOnEverySupportedSystem() {
        XCTAssertEqual(SentenceTranslationPolicy.plan(mode: .instantFirst), .concurrent)
        XCTAssertEqual(SentenceTranslationPolicy.plan(mode: .modelOnly), .modelOnly)
        XCTAssertEqual(SentenceTranslationPolicy.plan(mode: .offlineOnly), .instantOnly)
    }

    func testExpectedBehaviourOfflineOnlyDisablesSentenceAnalysis() {
        XCTAssertTrue(SentenceTranslationMode.instantFirst.allowsSentenceAnalysis)
        XCTAssertTrue(SentenceTranslationMode.modelOnly.allowsSentenceAnalysis)
        XCTAssertFalse(SentenceTranslationMode.offlineOnly.allowsSentenceAnalysis)
    }

    func testExpectedBehaviourOnlyModesUsingTheInstantEngineShowItsSettings() {
        XCTAssertTrue(SentenceTranslationMode.instantFirst.showsInstantEngineSettings)
        XCTAssertTrue(SentenceTranslationMode.offlineOnly.showsInstantEngineSettings)
        XCTAssertFalse(SentenceTranslationMode.modelOnly.showsInstantEngineSettings)
    }

    func testExpectedBehaviourOnlyModesUsingModelTranslationReportIt() {
        XCTAssertTrue(SentenceTranslationMode.instantFirst.usesModelTranslation)
        XCTAssertTrue(SentenceTranslationMode.modelOnly.usesModelTranslation)
        XCTAssertFalse(SentenceTranslationMode.offlineOnly.usesModelTranslation)
    }

    func testExpectedBehaviourTranslationModelUsageTruthTable() {
        let cases: [(SentenceTranslationMode, DictionaryMode, TranslationModelUsage)] = [
            (.instantFirst, .offline, .sentencesAndExplainButton),
            (.instantFirst, .offlineThenAI, .sentencesAndDictionary),
            (.instantFirst, .offlinePlusAI, .sentencesAndDictionary),
            (.instantFirst, .aiOnly, .sentencesAndDictionary),

            (.modelOnly, .offline, .sentencesAndExplainButton),
            (.modelOnly, .offlineThenAI, .sentencesAndDictionary),
            (.modelOnly, .offlinePlusAI, .sentencesAndDictionary),
            (.modelOnly, .aiOnly, .sentencesAndDictionary),

            (.offlineOnly, .offline, .explainButtonOnly),
            (.offlineOnly, .offlineThenAI, .dictionaryOnly),
            (.offlineOnly, .offlinePlusAI, .dictionaryOnly),
            (.offlineOnly, .aiOnly, .dictionaryOnly),
        ]
        XCTAssertEqual(cases.count, SentenceTranslationMode.allCases.count * DictionaryMode.allCases.count)
        for (sentenceMode, dictionaryMode, expected) in cases {
            XCTAssertEqual(
                TranslationModelUsage.of(sentenceMode: sentenceMode, dictionaryMode: dictionaryMode),
                expected,
                "\(sentenceMode) / \(dictionaryMode)"
            )
        }
    }

    func testExpectedBehaviourTranslationModelUsageCaptionsDescribeEachCombination() {
        XCTAssertEqual(
            TranslationModelUsage.sentencesAndDictionary.caption,
            String(localized: "Used to translate sentences and for the AI dictionary.")
        )
        XCTAssertEqual(
            TranslationModelUsage.sentencesAndExplainButton.caption,
            String(localized: "Used to translate sentences, and for words when you click “Explain with AI”.")
        )
        XCTAssertEqual(
            TranslationModelUsage.dictionaryOnly.caption,
            String(localized: "Sentences are translated offline. This model is used for the AI dictionary.")
        )
        XCTAssertEqual(
            TranslationModelUsage.explainButtonOnly.caption,
            String(localized: "Only used when you click “Explain with AI” on a word the system dictionary doesn't have.")
        )
    }

    func testExpectedBehaviourOfflineDictionaryCaptionFollowsSentenceTranslationMode() {
        let shortCaption = String(localized: "macOS system dictionary only (offline, instant). A miss shows an “Explain with AI” button — nothing is ever sent automatically.")
        let longCaption = String(localized: "macOS system dictionary only (offline, instant). A miss shows an “Explain with AI” button — nothing is ever sent automatically. Sentences still use your translation model.")

        XCTAssertEqual(SentenceTranslationPolicy.offlineDictionaryCaption(for: .offlineOnly), shortCaption)
        XCTAssertEqual(SentenceTranslationPolicy.offlineDictionaryCaption(for: .instantFirst), longCaption)
        XCTAssertEqual(SentenceTranslationPolicy.offlineDictionaryCaption(for: .modelOnly), longCaption)
    }

    func testExpectedBehaviourMatchingSystemTargetCanPreviewAndFinish() {
        let result = SentenceTranslationPolicy.matchingResult(.translated(translation), matchingModelTarget: "fr")
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .preview(translation))
        XCTAssertTrue(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .finished(translation, modelFailure: failure))
    }

    func testExpectedBehaviourDifferentSystemTargetCannotPreviewOrFinish() {
        let system = InstantSentenceTranslationResult.translated(translation)
        let result = SentenceTranslationPolicy.matchingResult(system, matchingModelTarget: "de")
        XCTAssertEqual(result, .unavailable(.translationFailed, sourceCode: "en", targetCode: "de"))
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .unchanged)
        XCTAssertTrue(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .modelFailure(failure))
        XCTAssertEqual(SentenceTranslationPolicy.matchingResult(system, matchingModelTarget: nil), system)
    }

    func testExpectedBehaviourChineseScriptsAreDifferentSystemTargets() {
        let simplified = InstantSentenceTranslation(text: "列车即将到站。", sourceCode: "en", targetCode: "zh-Hans")
        let system = InstantSentenceTranslationResult.translated(simplified)
        XCTAssertEqual(SentenceTranslationPolicy.matchingResult(system, matchingModelTarget: "zh-Hans"), system)
        XCTAssertEqual(
            SentenceTranslationPolicy.matchingResult(system, matchingModelTarget: "zh-Hant"),
            .unavailable(.translationFailed, sourceCode: "en", targetCode: "zh-Hant")
        )
    }

    func testExpectedBehaviourConfidentSourceRoutesBothStagesToTheSameTarget() throws {
        let classified = ClassifiedInput(
            kind: .sentence, source: Locale.Language(identifier: "fr"), sourceCode: "fr", confident: true
        )
        let request = SystemSentenceTranslationRequest(
            text: "Le train arrive bientôt.", sourceLanguage: classified.confident ? classified.source : nil,
            firstLanguage: "fr", secondLanguage: "en"
        )
        let systemSource = try XCTUnwrap(request.sourceLanguage)
        let target = TargetLanguage.displayCode(TargetLanguage.resolve(
            source: systemSource, first: request.firstLanguage, second: request.secondLanguage
        ))
        let modelTarget = TargetLanguage.displayCode(TargetLanguage.resolve(source: classified.source, first: "fr", second: "en"))
        XCTAssertEqual(modelTarget, "en")
        let result = InstantSentenceTranslationResult.translated(InstantSentenceTranslation(
            text: "The train will arrive soon.", sourceCode: "fr", targetCode: target
        ))
        XCTAssertEqual(SentenceTranslationPolicy.matchingResult(result, matchingModelTarget: modelTarget), result)
    }

    func testExpectedBehaviourSystemTextStaysUntilTheStreamedTextIsAsLong() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        let result = await Self.systemResult(.translated(translation))
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .preview(translation))
        XCTAssertEqual(state.receiveModelSnapshot(" \n"), .ignore)
        XCTAssertEqual(state.presentation, .preview(translation))
        // "Le train arrive bientôt." is on the card: shorter model text must not replace it.
        XCTAssertEqual(state.receiveModelSnapshot("Le train"), .hold)
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive bientôt "), .hold)
        XCTAssertFalse(state.hasModelText)
        XCTAssertEqual(state.presentation, .preview(translation))
        XCTAssertEqual(state.receiveModelSnapshot("Le train va bientôt arriver"), .firstText)
        XCTAssertEqual(state.presentation, .unchanged)
        XCTAssertEqual(state.receiveModelSnapshot("Le"), .subsequentText)
        XCTAssertFalse(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .unchanged)
    }

    func testExpectedBehaviourFinalStreamedTextReplacesALongerSystemText() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        state.receiveInstantResult(await Self.systemResult(.translated(translation)))
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive."), .hold)
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive.", isFinal: true), .firstText)
        XCTAssertTrue(state.hasModelText)
        XCTAssertEqual(state.presentation, .unchanged)
    }

    func testExpectedBehaviourHeldStreamedTextFailingKeepsTheSystemText() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        state.receiveInstantResult(await Self.systemResult(.translated(translation)))
        XCTAssertEqual(state.receiveModelSnapshot("Le train"), .hold)
        XCTAssertTrue(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .finished(translation, modelFailure: failure))
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive bientôt, enfin.", isFinal: true), .ignore)
    }

    func testExpectedBehaviourStreamedTextShowsAtOnceWhenTheInstantTextWasCleared() {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        let partial = InstantSentenceTranslation(text: "Le train arrive", sourceCode: "auto", targetCode: "fr")
        XCTAssertTrue(state.receiveInstantSnapshot(partial))
        state.receiveInstantResult(.unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr"))
        XCTAssertEqual(state.presentation, .waitingForModel)
        XCTAssertEqual(state.receiveModelSnapshot("Le"), .firstText)
    }

    func testExpectedBehaviourLateSystemTextLeavesStreamedTextInPlace() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        XCTAssertEqual(state.receiveModelSnapshot("Le"), .firstText)
        let result = await Self.systemResult(.translated(translation))
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .unchanged)
        XCTAssertFalse(state.modelFailed(failure))
        XCTAssertTrue(state.hasModelText)
        XCTAssertEqual(state.presentation, .unchanged)
    }

    func testExpectedBehaviourLocalSnapshotsGrowUntilTheCloudTextIsAsLong() {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        let first = InstantSentenceTranslation(text: "Le train", sourceCode: "auto", targetCode: "fr")
        let next = InstantSentenceTranslation(text: "Le train arrive", sourceCode: "auto", targetCode: "fr")
        XCTAssertTrue(state.receiveInstantSnapshot(first))
        XCTAssertEqual(state.presentation, .streaming(first, modelPending: true))
        XCTAssertFalse(state.receiveInstantSnapshot(first))
        XCTAssertTrue(state.receiveInstantSnapshot(next))
        XCTAssertEqual(state.presentation, .streaming(next, modelPending: true))
        XCTAssertEqual(state.receiveModelSnapshot(" \n"), .ignore)
        XCTAssertEqual(state.presentation, .streaming(next, modelPending: true))
        // Held behind the longer local text, which keeps streaming.
        XCTAssertEqual(state.receiveModelSnapshot("Le"), .hold)
        XCTAssertEqual(state.presentation, .streaming(next, modelPending: true))
        let longer = InstantSentenceTranslation(text: "Le train arrive bien", sourceCode: "auto", targetCode: "fr")
        XCTAssertTrue(state.receiveInstantSnapshot(longer))
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive"), .hold)
        XCTAssertEqual(state.receiveModelSnapshot("Le train arrive tôt."), .firstText)
        XCTAssertFalse(state.receiveInstantSnapshot(translation))
        state.receiveInstantResult(.translated(translation))
        XCTAssertEqual(state.presentation, .unchanged)
    }

    func testExpectedBehaviourOfflineInterruptionKeepsThePartialLocalText() {
        var state = SentenceTranslationPolicy.State(expectsModel: false)
        let partial = InstantSentenceTranslation(text: " \nLe train ", sourceCode: "auto", targetCode: "fr")
        XCTAssertTrue(state.receiveInstantSnapshot(partial))
        XCTAssertEqual(state.presentation, .streaming(partial, modelPending: false))
        state.receiveInstantResult(.unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr"))
        let expected = InstantSentenceTranslation(text: "Le train", sourceCode: "auto", targetCode: "fr")
        XCTAssertEqual(state.presentation, .interrupted(expected))
        let subtitle = SentenceTranslationPolicy.instantSubtitle(for: expected, status: .interrupted, engine: .localModel)
        XCTAssertTrue(subtitle.isEssential)
        XCTAssertTrue(subtitle.text.contains(String(localized: "Translation interrupted")))
        let finished = SentenceTranslationPolicy.instantSubtitle(for: expected, engine: .localModel)
        XCTAssertEqual(finished.text, "auto → fr · " + String(localized: "Local model") + String(localized: " · on-device"))
    }

    func testExpectedBehaviourCutLocalTextKeepsItsLengthLimitNoteInThePreviewAndFinalResult() {
        let partial = InstantSentenceTranslation(text: "Le train", sourceCode: "auto", targetCode: "fr", wasCutShort: true)
        let note = String(localized: "Translation cut short at the length limit")

        var offline = SentenceTranslationPolicy.State(expectsModel: false)
        XCTAssertEqual(offline.presentation, .waitingForInstant)
        offline.receiveInstantResult(.translated(partial))
        XCTAssertEqual(offline.presentation, .finished(partial, modelFailure: nil))
        let finished = SentenceTranslationPolicy.instantSubtitle(for: partial, engine: .localModel)
        XCTAssertTrue(finished.isEssential)
        XCTAssertTrue(finished.text.hasSuffix(" · " + note))

        var concurrent = SentenceTranslationPolicy.State(expectsModel: true)
        concurrent.receiveInstantResult(.translated(partial))
        XCTAssertEqual(concurrent.presentation, .preview(partial))
        let preview = SentenceTranslationPolicy.instantSubtitle(for: partial, status: .modelPending, engine: .localModel)
        XCTAssertTrue(preview.isEssential)
        XCTAssertTrue(preview.text.contains(note))
        XCTAssertEqual(concurrent.receiveModelSnapshot("Le train va bientôt arriver."), .firstText)
        XCTAssertEqual(concurrent.presentation, .unchanged)
    }

    func testExpectedBehaviourMissingRefinerKeepsInterruptedLocalTextInEitherOrder() {
        let outcome = InstantSentenceTranslationResult.unavailable(.localRequestFailed, sourceCode: "en", targetCode: "fr")
        for modelUnavailableFirst in [false, true] {
            var state = SentenceTranslationPolicy.State(expectsModel: true)
            if modelUnavailableFirst { state.modelUnavailable() }
            XCTAssertTrue(state.receiveInstantSnapshot(translation))
            XCTAssertEqual(state.presentation, .streaming(translation, modelPending: !modelUnavailableFirst))
            state.receiveInstantResult(outcome)
            if !modelUnavailableFirst {
                XCTAssertEqual(state.presentation, .waitingForModel)
                state.modelUnavailable()
            }
            XCTAssertEqual(state.presentation, .interrupted(translation))
        }
    }

    func testExpectedBehaviourMissingRefinerKeepsCutShortLocalTextInEitherOrder() {
        var partial = translation
        partial.wasCutShort = true
        for modelUnavailableFirst in [false, true] {
            var state = SentenceTranslationPolicy.State(expectsModel: true)
            if modelUnavailableFirst { state.modelUnavailable() }
            state.receiveInstantResult(.translated(partial))
            if !modelUnavailableFirst {
                XCTAssertEqual(state.presentation, .preview(partial))
                state.modelUnavailable()
            }
            XCTAssertEqual(state.presentation, .finished(partial, modelFailure: nil))
        }
    }

    func testExpectedBehaviourTheFirstAndLaterTextResetTheIdleDeadline() {
        let start = ContinuousClock().now
        let firstDeadline = start.advanced(by: .seconds(10))
        var progress = InstantSentenceProgress(engine: .localModel, deadline: firstDeadline)
        XCTAssertEqual(progress.timeoutReason, .localServerNotReady)
        let ready = start.advanced(by: .seconds(5))
        progress.serverReady(at: ready)
        XCTAssertEqual(progress.serverReadyAt, ready)
        XCTAssertEqual(progress.deadline, ready.advanced(by: .seconds(10)))
        XCTAssertEqual(progress.timeoutReason, .localRequestFailed)
        let first = ready.advanced(by: .seconds(9))
        progress.receivedText(at: first)
        XCTAssertEqual(progress.firstTextAt, first)
        XCTAssertEqual(progress.deadline, first.advanced(by: .seconds(10)))
        let later = first.advanced(by: .seconds(8))
        progress.receivedText(at: later)
        XCTAssertEqual(progress.firstTextAt, first)
        XCTAssertEqual(progress.deadline, later.advanced(by: .seconds(10)))
        XCTAssertNil(progress.finalTextAt)
        progress.finishedText(at: later)
        XCTAssertEqual(progress.finalTextAt, later)
    }

    func testExpectedBehaviourPreviouslyShownSystemTextBecomesFinalAfterStreamFailure() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        let result = await Self.systemResult(.translated(translation))
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .preview(translation))
        XCTAssertTrue(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .finished(translation, modelFailure: failure))
    }

    func testExpectedBehaviourStreamFailureWaitsForTheSystemResult() async {
        var state = SentenceTranslationPolicy.State(expectsModel: true)
        XCTAssertEqual(state.receiveModelSnapshot(" "), .ignore)
        XCTAssertTrue(state.modelFailed(failure))
        XCTAssertEqual(state.presentation, .waitingForInstant)
        let result = await Self.systemResult(.translated(translation))
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .finished(translation, modelFailure: failure))
    }

    func testExpectedBehaviourStreamFailureUsesExistingFailureWhenSystemIsUnavailable() async {
        for reason in InstantSentenceTranslationUnavailable.allCases {
            let result = await Self.systemResult(.unavailable(reason, sourceCode: "en", targetCode: "fr"))
            var systemFirst = SentenceTranslationPolicy.State(expectsModel: true)
            systemFirst.receiveInstantResult(result)
            XCTAssertEqual(systemFirst.presentation, .unchanged)
            XCTAssertTrue(systemFirst.modelFailed(failure))
            XCTAssertEqual(systemFirst.presentation, .modelFailure(failure))

            var streamFirst = SentenceTranslationPolicy.State(expectsModel: true)
            XCTAssertTrue(streamFirst.modelFailed(failure))
            XCTAssertEqual(streamFirst.presentation, .waitingForInstant)
            streamFirst.receiveInstantResult(result)
            XCTAssertEqual(streamFirst.presentation, .modelFailure(failure))
        }
    }

    func testExpectedBehaviourMissingRefinerUsesTheSystemResultInEitherOrder() async {
        for reason in [nil] + InstantSentenceTranslationUnavailable.allCases.map(Optional.some) {
            let outcome = reason.map {
                InstantSentenceTranslationResult.unavailable($0, sourceCode: "en", targetCode: "fr")
            } ?? .translated(translation)
            let result = await Self.systemResult(outcome)
            let expected: SentenceTranslationPolicy.Presentation
            switch reason {
            case nil:
                expected = .finished(translation, modelFailure: nil)
            case .systemUnavailable?:
                expected = .missingModel
            case let reason?:
                expected = .instantUnavailable(reason)
            }

            var systemFirst = SentenceTranslationPolicy.State(expectsModel: true)
            systemFirst.receiveInstantResult(result)
            XCTAssertEqual(systemFirst.presentation, reason == nil ? .preview(translation) : .unchanged)
            systemFirst.modelUnavailable()
            XCTAssertEqual(systemFirst.presentation, expected)

            var readinessFirst = SentenceTranslationPolicy.State(expectsModel: true)
            readinessFirst.modelUnavailable()
            XCTAssertEqual(readinessFirst.presentation, .waitingForInstant)
            readinessFirst.receiveInstantResult(result)
            XCTAssertEqual(readinessFirst.presentation, expected)
        }
    }

    func testExpectedBehaviourOfflineSentenceFinalisesTheSystemResultOrNamesTheReason() async {
        var state = SentenceTranslationPolicy.State(expectsModel: false)
        XCTAssertEqual(state.presentation, .waitingForInstant)
        XCTAssertEqual(state.receiveModelSnapshot("Unexpected text"), .ignore)
        let result = await Self.systemResult(.translated(translation))
        state.receiveInstantResult(result)
        XCTAssertEqual(state.presentation, .finished(translation, modelFailure: nil))

        for reason in InstantSentenceTranslationUnavailable.allCases {
            var unavailable = SentenceTranslationPolicy.State(expectsModel: false)
            let result = await Self.systemResult(.unavailable(reason, sourceCode: nil, targetCode: "fr"))
            unavailable.receiveInstantResult(result)
            XCTAssertEqual(unavailable.presentation, .instantUnavailable(reason))
        }
    }

    func testExpectedBehaviourOfflineUnavailableCardsNameTheReasonAndDownloadLocation() {
        let card = SentenceTranslationPolicy.unavailableCard
        XCTAssertEqual(
            card(.languageNotDownloaded),
            TranslationFlowPolicy.MessageCard(
                title: String(localized: "A translation language isn't downloaded."),
                detail: String(localized: "Download languages in System Settings › General › Language & Region › Translation Languages.")
            )
        )
        XCTAssertEqual(card(.unsupportedPair).title, String(localized: "This language pair isn't supported."))
        XCTAssertEqual(card(.sourceLanguageUndetected).title, String(localized: "Couldn't detect the source language."))
        XCTAssertEqual(card(.systemUnavailable).title, String(localized: "System translation requires macOS 26 or later."))
        XCTAssertEqual(card(.translationFailed).title, String(localized: "System translation failed."))
    }

    func testExpectedBehaviourMissingLanguageDownloadOpensLanguageAndRegion() {
        XCTAssertEqual(SentenceTranslationPolicy.settingsDestination(for: .languageNotDownloaded), .languageAndRegion)
    }

    func testExpectedBehaviourOtherUnavailableReasonsOpenGlossPopSettings() {
        for reason in InstantSentenceTranslationUnavailable.allCases where reason != .languageNotDownloaded {
            XCTAssertEqual(SentenceTranslationPolicy.settingsDestination(for: reason), .glossPop)
        }
    }

    func testExpectedBehaviourDemoOnlyOffersSystemSettingsForLanguageDownloads() {
        for reason in InstantSentenceTranslationUnavailable.allCases {
            XCTAssertEqual(SentenceTranslationPolicy.settingsDestination(for: reason, isDemo: true),
                           reason == .languageNotDownloaded ? .languageAndRegion : nil)
        }
    }

    func testExpectedBehaviourDownloadNoteFollowsTheExistingSubtitleAndStaysVisibleInCompactMode() throws {
        let subtitle = "en → fr · provenance · analysis failed · input limited"
        let notice = try XCTUnwrap(SentenceTranslationPolicy.downloadNote(
            plan: .concurrent, systemResult: .unavailable(.languageNotDownloaded, sourceCode: "en", targetCode: "fr"),
            notifiedPairs: [], isDemo: false, appendingTo: subtitle
        ))
        let note = String(localized: "Download languages in System Settings for instant translation.")
        XCTAssertEqual(notice.subtitle.text, subtitle + " · " + note)
        XCTAssertTrue(notice.subtitle.isEssential)
    }

    func testExpectedBehaviourDownloadNoteAppearsOnceForEachDirectionAndLanguagePair() throws {
        let result = InstantSentenceTranslationResult.unavailable(.languageNotDownloaded, sourceCode: "en", targetCode: "fr")
        let first = try XCTUnwrap(SentenceTranslationPolicy.downloadNote(
            plan: .concurrent, systemResult: result, notifiedPairs: [], isDemo: false, appendingTo: "en → fr"
        ))
        XCTAssertEqual(first.pair, SentenceTranslationPolicy.LanguagePair(sourceCode: "en", targetCode: "fr"))
        let notifiedPairs: Set<SentenceTranslationPolicy.LanguagePair> = [first.pair]

        XCTAssertNil(SentenceTranslationPolicy.downloadNote(
            plan: .concurrent, systemResult: result, notifiedPairs: notifiedPairs, isDemo: false, appendingTo: "en → fr"
        ))
        for (sourceCode, targetCode) in [("fr", "en"), ("en", "de")] {
            XCTAssertNotNil(SentenceTranslationPolicy.downloadNote(
                plan: .concurrent, systemResult: .unavailable(.languageNotDownloaded, sourceCode: sourceCode, targetCode: targetCode),
                notifiedPairs: notifiedPairs, isDemo: false, appendingTo: "\(sourceCode) → \(targetCode)"
            ))
        }
    }

    func testExpectedBehaviourDownloadNoteRequiresInstantFirstAndARegularLaunch() {
        let result = InstantSentenceTranslationResult.unavailable(.languageNotDownloaded, sourceCode: "en", targetCode: "fr")
        for mode in SentenceTranslationMode.allCases {
            let plan = SentenceTranslationPolicy.plan(mode: mode)
            for isDemo in [false, true] {
                let notice = SentenceTranslationPolicy.downloadNote(
                    plan: plan, systemResult: result, notifiedPairs: [], isDemo: isDemo, appendingTo: "en → fr"
                )
                XCTAssertEqual(notice != nil, mode == .instantFirst && !isDemo)
            }
        }
    }

    func testExpectedBehaviourDownloadNoteRequiresAMissingDownloadForAKnownPair() {
        let otherReasons = InstantSentenceTranslationUnavailable.allCases.filter { $0 != .languageNotDownloaded }
        let results: [InstantSentenceTranslationResult?] = [
            nil, .translated(translation), .unavailable(.languageNotDownloaded, sourceCode: nil, targetCode: "fr"),
        ] + otherReasons.map { .unavailable($0, sourceCode: "en", targetCode: "fr") }
        for result in results {
            XCTAssertNil(SentenceTranslationPolicy.downloadNote(
                plan: .concurrent, systemResult: result, notifiedPairs: [], isDemo: false, appendingTo: "en → fr"
            ))
        }
    }

    func testExpectedBehaviourInstantEngineLabelMatchesSystemAndLocalWording() {
        let provenance = String(localized: " · on-device")
        XCTAssertEqual(
            SentenceTranslationPolicy.instantEngineLabel(for: .macOS),
            String(localized: "System translation") + provenance
        )
        XCTAssertEqual(
            SentenceTranslationPolicy.instantEngineLabel(for: .localModel),
            String(localized: "Local model") + provenance
        )
    }

    func testExpectedBehaviourSystemSubtitlesShowProvenanceAndOnlyTheCurrentStatus() {
        let label = String(localized: "System translation")
        let provenance = String(localized: " · on-device")
        let finalSubtitle = "en → fr · \(label)\(provenance)"
        XCTAssertEqual(SentenceTranslationPolicy.waitingSubtitle, String(localized: "Translating…"))
        let finished = SentenceTranslationPolicy.instantSubtitle(for: translation)
        XCTAssertEqual(finished.text, finalSubtitle)
        XCTAssertFalse(finished.isEssential)

        let preview = SentenceTranslationPolicy.instantSubtitle(for: translation, status: .modelPending)
        XCTAssertEqual(preview.text, finalSubtitle + " · " + String(localized: "Model still translating…"))
        XCTAssertTrue(preview.isEssential)

        let fallback = SentenceTranslationPolicy.instantSubtitle(for: translation, status: .modelFailed(failure))
        XCTAssertEqual(fallback.text, finalSubtitle + " · " + failure)
        XCTAssertTrue(fallback.isEssential)
    }

    func testExpectedBehaviourSystemInputUsesTheSameCharacterLimitAsTheStreamedPath() {
        let character = "e\u{301}"
        let prefix = String(repeating: character, count: RefinePrompt.maxSourceChars)
        let source = prefix + "."
        let request = SystemSentenceTranslationRequest(
            text: source, sourceLanguage: nil, firstLanguage: "fr", secondLanguage: "en"
        )
        XCTAssertEqual(request.text, prefix)
        XCTAssertNotNil(TranslationFlowPolicy.truncationNote(for: source))
        XCTAssertNil(TranslationFlowPolicy.truncationNote(for: request.text))
    }

    func testExpectedBehaviourOnlyTheCurrentUncancelledRequestAndCardCanPublishSystemText() {
        let accepts = SentenceTranslationPolicy.acceptsInstantUpdate
        let card = UUID()
        XCTAssertTrue(accepts(2, 2, card, card, false))
        XCTAssertFalse(accepts(1, 2, card, card, false))
        XCTAssertFalse(accepts(2, 2, card, card, true))
        XCTAssertFalse(accepts(2, 2, card, UUID(), false))
        XCTAssertFalse(accepts(2, 2, card, nil, false))
    }
}

private actor ParkedSystemSentenceTranslator: SystemSentenceTranslating {
    static let result = InstantSentenceTranslationResult.translated(InstantSentenceTranslation(
        text: "Le train arrive bientôt.", sourceCode: "en", targetCode: "fr"
    ))

    nonisolated let started = XCTestExpectation(description: "System translation started")
    nonisolated let cancelled = XCTestExpectation(description: "System translation cancellation")
    private let reply: InstantSentenceTranslationResult
    private var pending: CheckedContinuation<InstantSentenceTranslationResult, Never>?
    private var released = false

    init(result: InstantSentenceTranslationResult = ParkedSystemSentenceTranslator.result) {
        reply = result
    }

    func translate(_ request: SystemSentenceTranslationRequest) async -> InstantSentenceTranslationResult {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if released {
                    continuation.resume(returning: reply)
                } else {
                    pending = continuation
                }
                started.fulfill()
            }
        } onCancel: {
            self.cancelled.fulfill()
        }
    }

    func release() {
        released = true
        pending?.resume(returning: reply)
        pending = nil
    }
}

final class SentenceInstantStageTests: XCTestCase {
    @MainActor
    func testExpectedBehaviourLocalFinalArrivesWithoutAnySnapshot() async {
        await assertShortLocalTranslation(snapshot: nil, beforeWaiting: false)
    }

    @MainActor
    func testExpectedBehaviourLocalFinalArrivesImmediatelyAfterOneSnapshot() async {
        await assertShortLocalTranslation(snapshot: Self.partial, beforeWaiting: false)
    }

    @MainActor
    func testExpectedBehaviourLocalFinalIsAvailableBeforeTheConsumerStartsWaiting() async {
        await assertShortLocalTranslation(snapshot: Self.partial, beforeWaiting: true)
    }

    @MainActor
    func testExpectedBehaviourSnapshotBurstDeliversFirstAndLatestWhileProgressTracksEverySnapshot() async {
        let clock = ManualInstantClock()
        let initialDeadline = clock.now.advanced(by: .seconds(10))
        let firstSnapshotAt = clock.now.advanced(by: .milliseconds(1))
        let deliveryAt = firstSnapshotAt.advanced(by: .milliseconds(80))
        let scheduled = XCTestExpectation(description: "Deferred snapshot scheduled")
        scheduled.assertForOverFulfill = true
        let delivered = XCTestExpectation(description: "Deferred snapshot delivered")
        var presentations: [SentenceTranslationPolicy.Presentation] = []
        let (stage, events) = makeStreamingStage(clock: clock, sleepUntil: { deadline in
            if deadline < initialDeadline {
                XCTAssertEqual(deadline, deliveryAt)
                scheduled.fulfill()
            }
            try await clock.sleep(until: deadline)
        }) { stage in
            presentations.append(stage.state.presentation)
            if presentations.count == 1 {
                clock.advance(by: .milliseconds(30))
            } else if presentations.count == 2 {
                XCTAssertEqual(clock.now, deliveryAt)
                delivered.fulfill()
            }
        }
        defer {
            stage.stop()
            events.finish()
        }

        let firstPresentation = SentenceTranslationPolicy.Presentation.streaming(Self.partial, modelPending: false)
        XCTAssertEqual(stage.progress.deadline, initialDeadline)
        clock.advance(by: clock.now.duration(to: firstSnapshotAt))
        await send(.snapshot(Self.partial), to: events)
        XCTAssertEqual(presentations, [firstPresentation])
        XCTAssertEqual(stage.progress.firstTextAt, firstSnapshotAt)
        XCTAssertEqual(stage.progress.deadline, firstSnapshotAt.advanced(by: .seconds(10)))

        for translation in [
            InstantSentenceTranslation(text: "Le train arrive", sourceCode: "auto", targetCode: "fr"),
            Self.complete
        ] {
            clock.advance(by: .milliseconds(10))
            await send(.snapshot(translation), to: events)
            XCTAssertEqual(presentations, [firstPresentation])
            XCTAssertEqual(stage.state.presentation, .streaming(translation, modelPending: false))
            XCTAssertEqual(stage.progress.firstTextAt, firstSnapshotAt)
            XCTAssertEqual(stage.progress.deadline, clock.now.advanced(by: .seconds(10)))
        }

        let pacingStarted = await XCTWaiter.fulfillment(of: [scheduled], timeout: 1)
        XCTAssertEqual(pacingStarted, .completed)
        clock.advance(by: clock.now.duration(to: deliveryAt))
        let pacingEnded = await XCTWaiter.fulfillment(of: [delivered], timeout: 1)
        XCTAssertEqual(pacingEnded, .completed)
        XCTAssertEqual(presentations, [firstPresentation, .streaming(Self.complete, modelPending: false)])
    }

    @MainActor
    func testExpectedBehaviourSnapshotAfterTheGapIsDeliveredImmediately() async {
        let clock = ManualInstantClock()
        var presentations: [SentenceTranslationPolicy.Presentation] = []
        let (stage, events) = makeStreamingStage(clock: clock) { stage in
            presentations.append(stage.state.presentation)
        }
        defer {
            stage.stop()
            events.finish()
        }

        await send(.snapshot(Self.partial), to: events)
        XCTAssertEqual(presentations, [.streaming(Self.partial, modelPending: false)])
        clock.advance(by: .milliseconds(51))
        await send(.snapshot(Self.complete), to: events)
        XCTAssertEqual(presentations, [
            .streaming(Self.partial, modelPending: false),
            .streaming(Self.complete, modelPending: false)
        ])
    }

    @MainActor
    func testExpectedBehaviourFinalResultCancelsDeferredSnapshot() async {
        await assertDeferredSnapshotCancellation(when: .finalResult)
    }

    @MainActor
    func testExpectedBehaviourStoppingTheStageCancelsDeferredSnapshot() async {
        await assertDeferredSnapshotCancellation(when: .stop)
    }

    @MainActor
    func testExpectedBehaviourTimeoutCancelsDeferredSnapshot() async {
        await assertDeferredSnapshotCancellation(when: .timeout)
    }

    private enum StageEnding {
        case finalResult, stop, timeout
    }

    @MainActor
    private func assertDeferredSnapshotCancellation(when ending: StageEnding) async {
        let clock = ManualInstantClock()
        let deliveryAt = clock.now.advanced(by: .milliseconds(50))
        let scheduled = XCTestExpectation(description: "Deferred snapshot scheduled")
        let cancelled = XCTestExpectation(description: "Deferred snapshot cancelled")
        var presentations: [SentenceTranslationPolicy.Presentation] = []
        let (stage, events) = makeStreamingStage(clock: clock, sleepUntil: { deadline in
            guard deadline == deliveryAt else {
                try await clock.sleep(until: deadline)
                return
            }
            scheduled.fulfill()
            // Hold the delivery asleep while the stage's idle deadline expires.
            do {
                try await clock.sleep(until: deadline.advanced(by: .seconds(60)))
            } catch {
                cancelled.fulfill()
            }
        }) { stage in
            presentations.append(stage.state.presentation)
        }
        defer {
            stage.stop()
            events.finish()
        }

        await send(.serverReady, to: events)
        await send(.snapshot(Self.partial), to: events)
        clock.advance(by: .milliseconds(10))
        await send(.snapshot(Self.complete), to: events)
        let pacingStarted = await XCTWaiter.fulfillment(of: [scheduled], timeout: 1)
        XCTAssertEqual(pacingStarted, .completed)
        XCTAssertEqual(presentations, [.streaming(Self.partial, modelPending: false)])

        let expected: InstantSentenceTranslationResult?
        switch ending {
        case .finalResult:
            expected = .translated(Self.complete)
            events.finish()
        case .stop:
            expected = nil
            stage.stop()
        case .timeout:
            expected = .unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr")
            clock.advance(by: clock.now.duration(to: stage.progress.deadline))
        }

        let finished = XCTestExpectation(description: "Sentence stage finished")
        let request = Task {
            let result = await stage.result()
            XCTAssertEqual(result, expected)
            finished.fulfill()
        }
        defer { request.cancel() }
        let terminated = await XCTWaiter.fulfillment(of: [finished, cancelled], timeout: 1)
        XCTAssertEqual(terminated, .completed)
        XCTAssertEqual(stage.completedResult, expected)
        XCTAssertEqual(presentations, [.streaming(Self.partial, modelPending: false)])
    }

    @MainActor
    private func assertShortLocalTranslation(snapshot: InstantSentenceTranslation?, beforeWaiting: Bool) async {
        let translation = InstantSentenceTranslation(text: "Le train arrive bientôt.", sourceCode: "auto", targetCode: "fr")
        let expected = InstantSentenceTranslationResult.translated(translation)
        let finished = XCTestExpectation(description: "Short translations finished")
        let run = Task {
            defer { finished.fulfill() }
            for mode in [SentenceTranslationMode.offlineOnly, .instantFirst] {
                for _ in 0..<300 {
                    guard !Task.isCancelled else { return }
                    let clock = ManualInstantClock()
                    let (starts, start) = AsyncStream.makeStream(of: Void.self)
                    let translator = StubInstantTranslator { onEvent in
                        for await _ in starts { }
                        await onEvent(.serverReady)
                        if let snapshot { await onEvent(.snapshot(snapshot)) }
                        return expected
                    }
                    let stage = makeLocalStage(
                        mode: mode, translator: translator, clock: clock, startedAt: clock.now
                    )
                    defer { stage.stop() }
                    if beforeWaiting {
                        start.finish()
                        while stage.completedResult == nil && !Task.isCancelled { await Task.yield() }
                        XCTAssertEqual(stage.completedResult, expected)
                    } else {
                        Task { start.finish() }
                    }
                    let result = await stage.result()
                    XCTAssertEqual(result, expected)
                    XCTAssertEqual(stage.completedResult, expected)
                    let retainedResult = await stage.result()
                    XCTAssertEqual(retainedResult, expected)
                    XCTAssertNotNil(stage.progress.serverReadyAt)
                    XCTAssertNotNil(stage.progress.finalTextAt)
                    if let snapshot {
                        XCTAssertEqual(stage.state.presentation, .streaming(snapshot, modelPending: mode == .instantFirst))
                    }
                    if let result { stage.state.receiveInstantResult(result) }
                    let presentation: SentenceTranslationPolicy.Presentation = mode == .offlineOnly
                        ? .finished(translation, modelFailure: nil) : .preview(translation)
                    XCTAssertEqual(stage.state.presentation, presentation)
                }
            }
        }
        defer { run.cancel() }
        let completed = await XCTWaiter.fulfillment(of: [finished], timeout: 10)
        XCTAssertEqual(completed, .completed)
    }

    @MainActor
    func testExpectedBehaviourLocalFirstTextDeadlineFailsAfterReadinessWithoutText() async {
        await assertLocalDeadline(snapshot: nil)
    }

    @MainActor
    func testExpectedBehaviourLocalIdleDeadlineFailsAfterPublishingPartialText() async {
        await assertLocalDeadline(snapshot: Self.partial)
    }

    @MainActor
    func testExpectedBehaviourCancellingTheLocalStageKeepsOfflineTextAsInterrupted() async {
        let clock = ManualInstantClock()
        let partial = Self.partial
        let started = XCTestExpectation(description: "Local translation published text")
        let cancelled = XCTestExpectation(description: "Local translation stopped")
        let (pending, release) = AsyncStream.makeStream(of: Void.self)
        let translator = StubInstantTranslator { onEvent in
            await onEvent(.snapshot(partial))
            started.fulfill()
            for await _ in pending { }
            if Task.isCancelled { cancelled.fulfill() }
            return .translated(partial)
        }
        let stage = makeLocalStage(mode: .offlineOnly, translator: translator, clock: clock, startedAt: clock.now)
        defer {
            stage.stop()
            release.finish()
        }
        let published = await XCTWaiter.fulfillment(of: [started], timeout: 1)
        XCTAssertEqual(published, .completed)
        XCTAssertEqual(stage.state.presentation, .streaming(partial, modelPending: false))

        stage.cancelLocalTranslation()

        let finished = XCTestExpectation(description: "Interrupted translation returned its result")
        let request = Task {
            let result = await stage.result()
            XCTAssertEqual(result, .unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr"))
            if let result { stage.state.receiveInstantResult(result) }
            XCTAssertEqual(stage.state.presentation, .interrupted(partial))
            XCTAssertEqual(stage.completedResult, result)
            finished.fulfill()
        }
        defer { request.cancel() }
        let stopped = await XCTWaiter.fulfillment(of: [finished, cancelled], timeout: 1)
        XCTAssertEqual(stopped, .completed)
    }

    @MainActor
    private func assertLocalDeadline(snapshot: InstantSentenceTranslation?) async {
        for mode in [SentenceTranslationMode.offlineOnly, .instantFirst] {
            let clock = ManualInstantClock()
            let startedAt = clock.now
            clock.advance(by: .seconds(2))
            let ready = XCTestExpectation(description: "Local translation ready")
            let published = XCTestExpectation(description: "Partial translation published")
            let (snapshots, sendSnapshot) = AsyncStream.makeStream(of: Void.self)
            let (silence, stopSilence) = AsyncStream.makeStream(of: Void.self)
            let translator = StubInstantTranslator { onEvent in
                await onEvent(.serverReady)
                ready.fulfill()
                if let snapshot {
                    for await _ in snapshots { }
                    await onEvent(.snapshot(snapshot))
                    published.fulfill()
                }
                await Task.detached {
                    for await _ in silence { }
                }.value
                return ParkedSystemSentenceTranslator.result
            }
            let stage = makeLocalStage(mode: mode, translator: translator, clock: clock, startedAt: startedAt)
            defer {
                stage.stop()
                sendSnapshot.finish()
                stopSilence.finish()
            }
            if mode == .instantFirst { stage.state.modelUnavailable() }
            let finished = XCTestExpectation(description: "Local translation expired")
            let request = Task {
                let result = await stage.result()
                XCTAssertEqual(result, .unavailable(.localRequestFailed, sourceCode: nil, targetCode: "fr"))
                if let result { stage.state.receiveInstantResult(result) }
                let expected: SentenceTranslationPolicy.Presentation
                if let snapshot {
                    expected = .interrupted(snapshot)
                } else {
                    expected = .instantUnavailable(.localRequestFailed)
                }
                XCTAssertEqual(stage.state.presentation, expected)
                finished.fulfill()
            }
            defer { request.cancel() }

            let becameReady = await XCTWaiter.fulfillment(of: [ready], timeout: 1)
            XCTAssertEqual(becameReady, .completed)
            XCTAssertEqual(stage.progress.serverReadyAt, clock.now)
            XCTAssertEqual(stage.progress.deadline, clock.now.advanced(by: .seconds(10)))
            if snapshot != nil {
                clock.advance(by: .seconds(3))
                sendSnapshot.finish()
                let received = await XCTWaiter.fulfillment(of: [published], timeout: 1)
                XCTAssertEqual(received, .completed)
                XCTAssertEqual(stage.progress.firstTextAt, clock.now)
                XCTAssertEqual(stage.progress.deadline, clock.now.advanced(by: .seconds(10)))
            }
            XCTAssertNil(stage.completedResult)
            clock.advance(by: .seconds(10))
            let expired = await XCTWaiter.fulfillment(of: [finished], timeout: 1)
            XCTAssertEqual(expired, .completed)
            XCTAssertNil(stage.progress.finalTextAt)
        }
    }

    private static let partial = InstantSentenceTranslation(text: "Le train", sourceCode: "auto", targetCode: "fr")
    private static let complete = InstantSentenceTranslation(
        text: "Le train arrive bientôt.", sourceCode: "auto", targetCode: "fr"
    )
    private typealias StageEvents = AsyncStream<(InstantSentenceEvent, XCTestExpectation)>

    @MainActor
    private func makeStreamingStage(
        clock: ManualInstantClock,
        sleepUntil: (@Sendable (ContinuousClock.Instant) async throws -> Void)? = nil,
        onSnapshot: @escaping @MainActor (SentenceInstantStage) -> Void
    ) -> (SentenceInstantStage, StageEvents.Continuation) {
        let (events, send) = StageEvents.makeStream()
        let complete = Self.complete
        let translator = StubInstantTranslator { onEvent in
            for await (event, received) in events {
                await onEvent(event)
                received.fulfill()
            }
            return .translated(complete)
        }
        let stage = makeLocalStage(
            mode: .offlineOnly, translator: translator, clock: clock, startedAt: clock.now,
            sleepUntil: sleepUntil, onSnapshot: onSnapshot
        )
        return (stage, send)
    }

    @MainActor
    private func send(_ event: InstantSentenceEvent, to events: StageEvents.Continuation) async {
        let received = XCTestExpectation(description: "Stage event processed")
        events.yield((event, received))
        let processed = await XCTWaiter.fulfillment(of: [received], timeout: 1)
        XCTAssertEqual(processed, .completed)
    }

    @MainActor
    private func makeLocalStage(
        mode: SentenceTranslationMode, translator: any InstantSentenceTranslating,
        clock: ManualInstantClock, startedAt: ContinuousClock.Instant,
        sleepUntil: (@Sendable (ContinuousClock.Instant) async throws -> Void)? = nil,
        onSnapshot: @escaping @MainActor (SentenceInstantStage) -> Void = { _ in }
    ) -> SentenceInstantStage {
        let context = PanelRequestContext(
            cardID: UUID(), source: "The train will arrive soon.", kind: .sentence,
            sourceLanguage: "auto", targetLanguage: "fr"
        )
        return SentenceInstantStage(
            id: 1, context: context, plan: SentenceTranslationPolicy.plan(mode: mode),
            request: .init(text: context.source, sourceLanguage: nil, targetCode: context.targetLanguage),
            engine: .localModel, translator: translator, deadline: startedAt.advanced(by: .seconds(10)),
            now: { clock.now }, sleepUntil: { deadline in
                if let sleepUntil {
                    try await sleepUntil(deadline)
                } else {
                    try await clock.sleep(until: deadline)
                }
            }, onSnapshot: onSnapshot
        )
    }

    @MainActor
    private func makeStage(
        expectsModel: Bool, translator: any SystemSentenceTranslating,
        deadline: ContinuousClock.Instant,
        sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void
    ) -> SentenceInstantStage {
        let context = PanelRequestContext(
            cardID: UUID(), source: "The train will arrive soon.", kind: .sentence,
            sourceLanguage: "en", targetLanguage: "fr"
        )
        let request = InstantSentenceRequest(
            text: context.source, sourceLanguage: Locale.Language(identifier: "en"), targetCode: "fr"
        )
        return SentenceInstantStage(
            id: 1, context: context, plan: expectsModel ? .concurrent : .instantOnly,
            request: request, engine: .macOS,
            translator: SystemInstantSentenceEngine(translator: translator, firstLanguage: "fr", secondLanguage: "en"),
            deadline: deadline, sleepUntil: sleepUntil
        )
    }

    @MainActor
    func testExpectedBehaviourSystemResultFinishesBeforeTheDeadline() async {
        let translator = ParkedSystemSentenceTranslator()
        let stage = makeStage(
            expectsModel: true, translator: translator,
            deadline: ContinuousClock().now.advanced(by: .seconds(60))
        ) { try await ContinuousClock().sleep(until: $0) }
        defer { stage.stop() }
        let finished = XCTestExpectation(description: "Sentence stage finished")
        let request = Task {
            let result = await stage.result()
            XCTAssertEqual(result, ParkedSystemSentenceTranslator.result)
            finished.fulfill()
        }
        defer { request.cancel() }

        let started = await XCTWaiter.fulfillment(of: [translator.started], timeout: 1)
        XCTAssertEqual(started, .completed)
        await translator.release()
        let completed = await XCTWaiter.fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(completed, .completed)
    }

    @MainActor
    func testExpectedBehaviourOfflineOnlyFailsAtTheDeadlineWithAStalledTranslator() async {
        await assertDeadlinePresentation(expectsModel: false, expected: .instantUnavailable(.translationFailed))
    }

    @MainActor
    func testExpectedBehaviourFailedStreamFinishesAtTheDeadlineWithAStalledTranslator() async {
        await assertDeadlinePresentation(expectsModel: true, expected: .modelFailure("Translation failed"))
    }

    @MainActor
    private func assertDeadlinePresentation(expectsModel: Bool, expected: SentenceTranslationPolicy.Presentation) async {
        let translator = ParkedSystemSentenceTranslator()
        let (ticks, tick) = AsyncStream.makeStream(of: Void.self)
        let deadline = ContinuousClock().now.advanced(by: .milliseconds(10))
        let stage = makeStage(expectsModel: expectsModel, translator: translator, deadline: deadline) { instant in
            XCTAssertEqual(instant, deadline)
            for await _ in ticks { break }
            try await ContinuousClock().sleep(until: instant)
        }
        defer { stage.stop() }
        if expectsModel { XCTAssertTrue(stage.state.modelFailed("Translation failed")) }
        XCTAssertEqual(stage.state.presentation, .waitingForInstant)
        let finished = XCTestExpectation(description: "Sentence stage finished")
        let request = Task {
            if let result = await stage.result() {
                stage.state.receiveInstantResult(result)
            }
            XCTAssertEqual(stage.state.presentation, expected)
            finished.fulfill()
        }
        defer { request.cancel() }

        let started = await XCTWaiter.fulfillment(of: [translator.started], timeout: 1)
        XCTAssertEqual(started, .completed)
        tick.yield(())
        tick.finish()
        let stopped = await XCTWaiter.fulfillment(of: [finished, translator.cancelled], timeout: 1)
        XCTAssertEqual(stopped, .completed)
        await translator.release()
    }

    @MainActor
    func testExpectedBehaviourDownloadReasonCanArriveWhileTextIsStreaming() async {
        let unavailable = InstantSentenceTranslationResult.unavailable(
            .languageNotDownloaded, sourceCode: "en", targetCode: "fr"
        )
        let translator = ParkedSystemSentenceTranslator(result: unavailable)
        let stage = makeStage(
            expectsModel: true, translator: translator,
            deadline: ContinuousClock().now.advanced(by: .seconds(60))
        ) { try await ContinuousClock().sleep(until: $0) }
        defer { stage.stop() }
        let finished = XCTestExpectation(description: "Sentence stage finished")
        let request = Task {
            let result = await stage.result()
            XCTAssertEqual(result, unavailable)
            XCTAssertEqual(stage.completedResult, unavailable)
            XCTAssertEqual(stage.state.presentation, .unchanged)
            finished.fulfill()
        }
        defer { request.cancel() }

        let started = await XCTWaiter.fulfillment(of: [translator.started], timeout: 1)
        XCTAssertEqual(started, .completed)
        XCTAssertNil(stage.completedResult)
        XCTAssertEqual(stage.state.receiveModelSnapshot("Le train"), .firstText)
        await translator.release()
        let completed = await XCTWaiter.fulfillment(of: [finished], timeout: 1)
        XCTAssertEqual(completed, .completed)
    }

    @MainActor
    func testExpectedBehaviourInstantFirstFinishesACompletedStreamWithAStalledTranslator() async {
        await assertStoppedStage(modelTakesOver: true)
    }

    @MainActor
    func testExpectedBehaviourCancelledSentenceFinishesWithAStalledTranslator() async {
        await assertStoppedStage(modelTakesOver: false)
    }

    @MainActor
    private func assertStoppedStage(modelTakesOver: Bool) async {
        let translator = ParkedSystemSentenceTranslator()
        let stage = makeStage(
            expectsModel: modelTakesOver, translator: translator,
            deadline: ContinuousClock().now.advanced(by: .seconds(60))
        ) { try await ContinuousClock().sleep(until: $0) }
        defer { stage.stop() }
        let waiting = XCTestExpectation(description: "Sentence stage waiting")
        let finished = XCTestExpectation(description: "Sentence stage finished")
        let request = Task {
            async let outcome = stage.result()
            waiting.fulfill()
            let result = await outcome
            XCTAssertNil(result)
            finished.fulfill()
        }
        defer { request.cancel() }

        let started = await XCTWaiter.fulfillment(of: [waiting, translator.started], timeout: 1)
        XCTAssertEqual(started, .completed)
        if modelTakesOver {
            XCTAssertEqual(stage.state.receiveModelSnapshot(" \n"), .ignore)
            XCTAssertEqual(stage.state.receiveModelSnapshot("Le train arrive bientôt."), .firstText)
            XCTAssertEqual(stage.state.presentation, .unchanged)
            stage.stop()
        } else {
            request.cancel()
        }
        let stopped = await XCTWaiter.fulfillment(of: [finished, translator.cancelled], timeout: 1)
        XCTAssertEqual(stopped, .completed)
        await translator.release()
    }
}

private struct StubInstantTranslator: InstantSentenceTranslating {
    let run: @Sendable (@Sendable (InstantSentenceEvent) async -> Void) async -> InstantSentenceTranslationResult

    func translate(
        _ request: InstantSentenceRequest, deadline: ContinuousClock.Instant,
        onEvent: @escaping @Sendable (InstantSentenceEvent) async -> Void
    ) async -> InstantSentenceTranslationResult {
        await run(onEvent)
    }
}

@MainActor
private final class ManualInstantClock {
    private(set) var now = ContinuousClock().now
    private var sleepers: [UUID: (deadline: ContinuousClock.Instant, wake: AsyncStream<Void>.Continuation)] = [:]

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try Task.checkCancellation()
        guard now < deadline else { return }
        let id = UUID()
        let (ticks, wake) = AsyncStream.makeStream(of: Void.self)
        sleepers[id] = (deadline, wake)
        defer { sleepers[id] = nil }
        for await _ in ticks { }
        try Task.checkCancellation()
    }

    func advance(by duration: Duration) {
        now = now.advanced(by: duration)
        for sleeper in sleepers.values where now >= sleeper.deadline { sleeper.wake.finish() }
    }

    func testExpectedBehaviourATranslationIsWrittenInItsLanguagesScript() {
        XCTAssertTrue(TranslationFlowPolicy.isWritten("帮助", in: "zh-Hans"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("幫助", in: "zh-Hant"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("help（帮助）", in: "zh-Hans"))
        XCTAssertFalse(TranslationFlowPolicy.isWritten("help", in: "zh-Hans"), "an English word is no Chinese translation")
        XCTAssertFalse(TranslationFlowPolicy.isWritten("", in: "zh-Hans"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("bank", in: "en"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("café", in: "en"))
        XCTAssertFalse(TranslationFlowPolicy.isWritten("银行", in: "en"))
        XCTAssertFalse(TranslationFlowPolicy.isWritten("2024", in: "en"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("ありがとう", in: "ja"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("감사", in: "ko"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("спасибо", in: "ru"))
        XCTAssertFalse(TranslationFlowPolicy.isWritten("thanks", in: "ru"))
        XCTAssertTrue(TranslationFlowPolicy.isWritten("anything", in: "tlh"), "a language of unknown script passes")
    }

}
