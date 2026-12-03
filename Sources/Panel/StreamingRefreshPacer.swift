struct StreamingRefreshPacer {
    enum Decision: Equatable {
        case updateNow
        case scheduleUpdate(at: ContinuousClock.Instant)
        case keepScheduledUpdate
    }

    private var scheduledUpdateAt: ContinuousClock.Instant?

    mutating func requestUpdate(
        now: ContinuousClock.Instant, lastUpdateFinishedAt: ContinuousClock.Instant?
    ) -> Decision {
        if let lastUpdateFinishedAt {
            let deadline = lastUpdateFinishedAt.advanced(by: .milliseconds(50))
            if now < deadline {
                guard scheduledUpdateAt == nil else { return .keepScheduledUpdate }
                scheduledUpdateAt = deadline
                return .scheduleUpdate(at: deadline)
            }
        }
        scheduledUpdateAt = nil
        return .updateNow
    }

    mutating func consumeScheduledUpdate(at deadline: ContinuousClock.Instant) -> Bool {
        guard scheduledUpdateAt == deadline else { return false }
        scheduledUpdateAt = nil
        return true
    }

    mutating func cancelScheduledUpdate() {
        scheduledUpdateAt = nil
    }
}
