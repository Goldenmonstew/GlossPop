import Foundation
import NaturalLanguage
import Translation

struct SystemSentenceTranslationRequest: Sendable {
    let text: String
    let sourceLanguage: Locale.Language?
    let firstLanguage: String
    let secondLanguage: String
    let targetOverride: Locale.Language?

    init(
        text: String, sourceLanguage: Locale.Language?, firstLanguage: String, secondLanguage: String,
        targetOverride: Locale.Language? = nil
    ) {
        self.text = String(text.prefix(RefinePrompt.maxSourceChars))
        self.sourceLanguage = sourceLanguage
        self.firstLanguage = firstLanguage
        self.secondLanguage = secondLanguage
        self.targetOverride = targetOverride
    }
}

struct InstantSentenceTranslation: Equatable, Sendable {
    let text: String
    let sourceCode: String
    let targetCode: String
    var wasCutShort = false
}

enum InstantSentenceTranslationUnavailable: String, CaseIterable, Error, Sendable {
    case languageNotDownloaded
    case unsupportedPair
    case sourceLanguageUndetected
    case systemUnavailable
    case translationFailed
    case localModelNotChosen
    case localModelMissing
    case localServerNotFound
    case localServerInvalid
    case localServerStartFailed
    case localServerNotReady
    case localRequestFailed
}

enum InstantSentenceTranslationResult: Equatable, Sendable {
    case translated(InstantSentenceTranslation)
    case unavailable(InstantSentenceTranslationUnavailable, sourceCode: String?, targetCode: String)

    var sourceCode: String? {
        switch self {
        case .translated(let translation): return translation.sourceCode
        case .unavailable(_, let sourceCode, _): return sourceCode
        }
    }

    var targetCode: String {
        switch self {
        case .translated(let translation): return translation.targetCode
        case .unavailable(_, _, let targetCode): return targetCode
        }
    }
}

protocol SystemSentenceTranslating: Sendable {
    func translate(_ request: SystemSentenceTranslationRequest) async -> InstantSentenceTranslationResult
}

struct InstantSentenceRequest: Sendable {
    let text: String
    let sourceLanguage: Locale.Language?
    let targetCode: String
}

enum InstantSentenceEvent: Sendable {
    case serverReady
    case snapshot(InstantSentenceTranslation)
}

protocol InstantSentenceTranslating: Sendable {
    func translate(
        _ request: InstantSentenceRequest, deadline: ContinuousClock.Instant,
        onEvent: @escaping @Sendable (InstantSentenceEvent) async -> Void
    ) async -> InstantSentenceTranslationResult
}

struct SystemInstantSentenceEngine: InstantSentenceTranslating {
    let translator: any SystemSentenceTranslating
    let firstLanguage: String
    let secondLanguage: String
    var targetOverride: String? = nil

    func translate(
        _ request: InstantSentenceRequest, deadline: ContinuousClock.Instant,
        onEvent: @escaping @Sendable (InstantSentenceEvent) async -> Void
    ) async -> InstantSentenceTranslationResult {
        await translator.translate(SystemSentenceTranslationRequest(
            text: request.text, sourceLanguage: request.sourceLanguage,
            firstLanguage: firstLanguage, secondLanguage: secondLanguage,
            targetOverride: targetOverride.map { Locale.Language(identifier: $0) }
        ))
    }
}

struct AppleSentenceTranslator: SystemSentenceTranslating {
    static var isSupported: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    func translate(_ request: SystemSentenceTranslationRequest) async -> InstantSentenceTranslationResult {
        let source = request.sourceLanguage ?? Self.detectLanguage(in: request)
        let target = request.targetOverride ?? source.map {
            TargetLanguage.resolve(source: $0, first: request.firstLanguage, second: request.secondLanguage)
        } ?? Locale.Language(identifier: request.firstLanguage)
        let sourceCode = source.map(TargetLanguage.displayCode)
        let targetCode = TargetLanguage.displayCode(target)

        guard #available(macOS 26.0, *) else {
            return .unavailable(.systemUnavailable, sourceCode: sourceCode, targetCode: targetCode)
        }
        guard let source, let sourceCode else {
            return .unavailable(.sourceLanguageUndetected, sourceCode: nil, targetCode: targetCode)
        }

        do {
            let status = try await LanguageAvailabilityCheck.settle(
                query: { await Self.queryAvailability(from: source, to: target) },
                sleep: { try await Task.sleep(for: $0) }
            )
            if let reason = status.unavailabilityReason {
                return .unavailable(reason, sourceCode: sourceCode, targetCode: targetCode)
            }

            return try await Self.translateOnce(
                request.text, from: source, to: target, sourceCode: sourceCode, targetCode: targetCode
            )
        } catch {
            // A pack can briefly appear missing after preflight fails. Retry only if it reappears.
            return await LanguageAvailabilityCheck.recoverTranslationFailure(
                sourceCode: sourceCode, targetCode: targetCode,
                query: { await Self.queryAvailability(from: source, to: target) },
                sleep: { try await Task.sleep(for: $0) },
                retry: {
                    try await Self.translateOnce(
                        request.text, from: source, to: target, sourceCode: sourceCode, targetCode: targetCode
                    )
                }
            )
        }
    }

    @available(macOS 26.0, *)
    private static func translateOnce(
        _ sourceText: String, from source: Locale.Language, to target: Locale.Language,
        sourceCode: String, targetCode: String
    ) async throws -> InstantSentenceTranslationResult {
        try Task.checkCancellation()
        // An installed-source session cannot prompt for a download.
        let session: TranslationSession
        if #available(macOS 26.4, *) {
            session = TranslationSession(installedSource: source, target: target, preferredStrategy: .lowLatency)
        } else {
            session = TranslationSession(installedSource: source, target: target)
        }
        // The session supports cancellation while a translation is suspended.
        nonisolated(unsafe) let cancellableSession = session
        let response = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await session.translate(sourceText)
        } onCancel: {
            Task.detached { cancellableSession.cancel() }
        }
        let text = response.targetText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .unavailable(.translationFailed, sourceCode: sourceCode, targetCode: targetCode)
        }
        return .translated(InstantSentenceTranslation(text: text, sourceCode: sourceCode, targetCode: targetCode))
    }

    private static func detectLanguage(in request: SystemSentenceTranslationRequest) -> Locale.Language? {
        let detection = InputClassifier.detectLanguage(
            request.text, first: request.firstLanguage, second: request.secondLanguage
        )
        guard let language = detection.language, language != .undetermined else { return nil }
        let detected = Locale.Language(identifier: language.rawValue)
        return TargetLanguage.normalisedSource(
            detected: detected,
            evidence: TargetLanguage.isChinese(detected) ? ChineseScriptEvidence.classify(request.text) : .neutral,
            first: request.firstLanguage,
            second: request.secondLanguage
        )
    }

    @available(macOS 26.0, *)
    private static func queryAvailability(
        from source: Locale.Language, to target: Locale.Language
    ) async -> LanguageAvailabilityCheck.Status {
        let availability: LanguageAvailability
        if #available(macOS 26.4, *) {
            availability = LanguageAvailability(preferredStrategy: .lowLatency)
        } else {
            availability = LanguageAvailability()
        }
        switch await availability.status(from: source, to: target) {
        case .installed: return .installed
        case .supported: return .notInstalled
        case .unsupported: return .unsupported
        @unknown default: return .unknown
        }
    }
}
