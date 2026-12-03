enum LanguageAvailabilityCheck {
    enum Status: Equatable, Sendable {
        case installed
        case notInstalled
        case unsupported
        case unknown

        var unavailabilityReason: InstantSentenceTranslationUnavailable? {
            switch self {
            case .installed: return nil
            case .notInstalled: return .languageNotDownloaded
            case .unsupported: return .unsupportedPair
            case .unknown: return .translationFailed
            }
        }
    }

    static func settle(
        query: @Sendable () async -> Status,
        sleep: @Sendable (Duration) async throws -> Void
    ) async throws -> Status {
        try Task.checkCancellation()
        let status = await query()
        try Task.checkCancellation()
        return try await settle(startingAt: status, query: query, sleep: sleep)
    }

    static func recoverTranslationFailure(
        sourceCode: String, targetCode: String,
        query: @Sendable () async -> Status,
        sleep: @Sendable (Duration) async throws -> Void,
        retry: @Sendable () async throws -> InstantSentenceTranslationResult
    ) async -> InstantSentenceTranslationResult {
        do {
            try Task.checkCancellation()
            let initialStatus = await query()
            try Task.checkCancellation()
            guard initialStatus == .notInstalled else {
                return .unavailable(initialStatus.unavailabilityReason ?? .translationFailed,
                                    sourceCode: sourceCode, targetCode: targetCode)
            }

            let status = try await settle(startingAt: initialStatus, query: query, sleep: sleep)
            try Task.checkCancellation()
            if let reason = status.unavailabilityReason {
                return .unavailable(reason, sourceCode: sourceCode, targetCode: targetCode)
            }

            let result = try await retry()
            try Task.checkCancellation()
            return result
        } catch {
            return .unavailable(.translationFailed, sourceCode: sourceCode, targetCode: targetCode)
        }
    }

    private static func settle(
        startingAt initialStatus: Status,
        query: @Sendable () async -> Status,
        sleep: @Sendable (Duration) async throws -> Void
    ) async throws -> Status {
        // The service can report an installed pack as missing while its asset cache warms up.
        var status = initialStatus
        for _ in 0..<3 {
            guard status == .notInstalled else { return status }
            try await sleep(.milliseconds(200))
            try Task.checkCancellation()
            status = await query()
            try Task.checkCancellation()
        }
        return status
    }
}
