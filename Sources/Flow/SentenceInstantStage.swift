import Foundation

/// One on-device translation of a sentence, with its streamed snapshots, deadline and cancellation.
@MainActor
final class SentenceInstantStage {
    let id: Int
    let context: PanelRequestContext
    let plan: SentenceTranslationPolicy.Plan
    let localConfiguration: LocalTranslationSettings.Configuration?
    var state: SentenceTranslationPolicy.State
    private(set) var completedResult: InstantSentenceTranslationResult?
    private(set) var progress: InstantSentenceProgress
    private let sourceCode: String?
    private let modelTarget: String?
    private let now: @MainActor () -> ContinuousClock.Instant
    private let sleepUntil: @Sendable (ContinuousClock.Instant) async throws -> Void
    private let onSnapshot: @MainActor (SentenceInstantStage) -> Void
    private var finished = false
    private var waiters: [CheckedContinuation<InstantSentenceTranslationResult?, Never>] = []
    private var translationTask: Task<Void, Never>?
    private var deadlineTask: Task<Void, Never>?
    private var snapshotPacer = StreamingRefreshPacer()
    private var snapshotDeliveryTask: Task<Void, Never>?
    private var lastSnapshotDeliveryFinishedAt: ContinuousClock.Instant?

    init(
        id: Int, context: PanelRequestContext, plan: SentenceTranslationPolicy.Plan,
        request: InstantSentenceRequest, engine: InstantSentenceEngine, translator: any InstantSentenceTranslating,
        deadline: ContinuousClock.Instant,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock().now },
        sleepUntil: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await ContinuousClock().sleep(until: $0)
        },
        onSnapshot: @escaping @MainActor (SentenceInstantStage) -> Void = { _ in }
    ) {
        self.id = id
        self.context = context
        self.plan = plan
        localConfiguration = (translator as? LocalSentenceTranslator).flatMap { try? $0.configuration.get() }
        self.now = now
        self.sleepUntil = sleepUntil
        self.onSnapshot = onSnapshot
        let expectsModel = plan == .concurrent
        state = SentenceTranslationPolicy.State(expectsModel: expectsModel)
        modelTarget = expectsModel ? context.targetLanguage : nil
        sourceCode = request.sourceLanguage.map(TargetLanguage.displayCode)
        progress = InstantSentenceProgress(engine: engine, deadline: deadline)
        armDeadline()

        // A translator can stay suspended after cancellation. It must own no card or delegate.
        translationTask = Task.detached { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await translator.translate(request, deadline: deadline) { [weak self] event in
                await self?.receive(event)
            }
            await self?.receiveFinal(result)
        }
    }

    func result() async -> InstantSentenceTranslationResult? {
        let result: InstantSentenceTranslationResult? = await withTaskCancellationHandler {
            guard !Task.isCancelled else { stop(); return nil }
            if finished { return completedResult }
            return await withCheckedContinuation { waiters.append($0) }
        } onCancel: { [weak self] in
            Task { @MainActor [weak self] in self?.stop() }
        }
        return Task.isCancelled ? nil : result
    }

    func stop() {
        finish(nil, cancellingTranslation: true)
    }

    func cancelLocalTranslation() {
        finish(.unavailable(.localRequestFailed, sourceCode: sourceCode, targetCode: context.targetLanguage),
               cancellingTranslation: true)
    }

    private func receive(_ event: InstantSentenceEvent) {
        guard !finished else { return }
        let receivedAt = now()
        guard receivedAt < progress.deadline else { timeOut(); return }
        switch event {
        case .serverReady:
            guard progress.serverReadyAt == nil else { return }
            progress.serverReady(at: receivedAt)
            armDeadline()
        case .snapshot(let translation):
            guard translation.targetCode == context.targetLanguage,
                  state.receiveInstantSnapshot(translation) else { return }
            progress.receivedText(at: receivedAt)
            armDeadline()
            paceSnapshotDelivery()
        }
    }

    private func paceSnapshotDelivery() {
        switch snapshotPacer.requestUpdate(now: now(), lastUpdateFinishedAt: lastSnapshotDeliveryFinishedAt) {
        case .updateNow:
            cancelSnapshotDelivery()
            deliverSnapshot()
        case .scheduleUpdate(let deadline):
            let sleep = sleepUntil
            snapshotDeliveryTask = Task { [weak self] in
                guard !Task.isCancelled else { return }
                do { try await sleep(deadline) } catch { return }
                guard !Task.isCancelled, let self, !self.finished,
                      self.snapshotPacer.consumeScheduledUpdate(at: deadline) else { return }
                self.snapshotDeliveryTask = nil
                self.deliverSnapshot()
            }
        case .keepScheduledUpdate:
            break
        }
    }

    private func deliverSnapshot() {
        onSnapshot(self)
        lastSnapshotDeliveryFinishedAt = now()
    }

    private func cancelSnapshotDelivery() {
        snapshotDeliveryTask?.cancel()
        snapshotDeliveryTask = nil
        snapshotPacer.cancelScheduledUpdate()
    }

    private func receiveFinal(_ result: InstantSentenceTranslationResult) {
        guard !finished else { return }
        let receivedAt = now()
        guard receivedAt < progress.deadline else { timeOut(); return }
        let matched = SentenceTranslationPolicy.matchingResult(result, matchingModelTarget: modelTarget)
        if case .translated = matched { progress.finishedText(at: receivedAt) }
        finish(matched, cancellingTranslation: false)
    }

    private func armDeadline() {
        let previous = deadlineTask
        let deadline = progress.deadline
        let sleep = sleepUntil
        deadlineTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do { try await sleep(deadline) } catch { return }
            guard !Task.isCancelled, let self, self.progress.deadline == deadline else { return }
            self.timeOut()
        }
        previous?.cancel()
    }

    private func timeOut() {
        finish(.unavailable(progress.timeoutReason, sourceCode: sourceCode, targetCode: context.targetLanguage),
               cancellingTranslation: true)
    }

    private func finish(_ result: InstantSentenceTranslationResult?, cancellingTranslation: Bool) {
        guard !finished else { return }
        finished = true
        completedResult = result
        cancelSnapshotDelivery()
        deadlineTask?.cancel()
        if cancellingTranslation { translationTask?.cancel() }
        deadlineTask = nil
        translationTask = nil
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume(returning: result) }
    }
}
