enum LanguageAvailabilityCheck {
    enum Status: Equatable, Sendable {
        case installed
        case notInstalled
        case unsupported
        case unknown
    }

    static func settle(
        query: @Sendable () async -> Status,
        sleep: @Sendable (Duration) async throws -> Void
    ) async throws -> Status {
        // The service can report an installed pack as missing while its asset cache warms up.
        var status = await query()
        for _ in 0..<3 {
            guard status == .notInstalled else { return status }
            try await sleep(.milliseconds(200))
            try Task.checkCancellation()
            status = await query()
        }
        return status
    }
}
