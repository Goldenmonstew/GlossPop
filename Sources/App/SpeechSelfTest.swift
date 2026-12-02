import AppKit
import AVFAudio
import Darwin
import os
import SwiftUI

enum SpeechSelfTestFrameKey: Hashable, Encodable, Sendable {
    case passage
    case token(side: PassageSide, run: Int)
    case reading(group: Int, accent: EnglishAccent?)
    case caption
    case sourceLine

    var name: String {
        switch self {
        case .passage: "passage"
        case let .token(side, run): "token.\(side == .source ? "source" : "translation").\(run)"
        case let .reading(group, accent): "reading.\(group).\(accent?.rawValue ?? "unlabelled")"
        case .caption: "caption"
        case .sourceLine: "sourceLine"
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

struct SpeechSelfTestLayout {
    struct LocatedFrame: Encodable, Sendable {
        let frameInSwiftUI: CGRect
        let pointInWindow: CGPoint
        let centreInsideWindow: Bool
    }

    let frames: [SpeechSelfTestFrameKey: CGRect]
    let referenceInSwiftUI: CGRect
    let referenceInWindow: CGRect
    let contentInWindow: CGRect

    func frame(for key: SpeechSelfTestFrameKey) -> LocatedFrame? {
        guard let frame = frames[key], !frame.isEmpty, !frame.isInfinite,
              !referenceInSwiftUI.isEmpty, !referenceInWindow.isEmpty else { return nil }
        let x = (frame.midX - referenceInSwiftUI.minX) / referenceInSwiftUI.width
        let y = (frame.midY - referenceInSwiftUI.minY) / referenceInSwiftUI.height
        let point = CGPoint(
            x: referenceInWindow.minX + x * referenceInWindow.width,
            y: referenceInWindow.maxY - y * referenceInWindow.height
        )
        guard point.x.isFinite, point.y.isFinite else { return nil }
        return LocatedFrame(
            frameInSwiftUI: frame, pointInWindow: point,
            centreInsideWindow: referenceInWindow.contains(point) && contentInWindow.contains(point)
        )
    }

    var readyForSentence: Bool {
        frame(for: .passage)?.centreInsideWindow == true && frames.keys.contains { key in
            if case .token = key { return frame(for: key)?.centreInsideWindow == true }
            return false
        }
    }

    var controlFrames: [String: LocatedFrame] {
        Dictionary(uniqueKeysWithValues: frames.keys.compactMap { key in frame(for: key).map { (key.name, $0) } })
    }
}

@MainActor
final class SpeechSelfTestFrameRecorder {
    private var cardID: UUID?
    private var frames: [SpeechSelfTestFrameKey: CGRect] = [:]
    private var referenceInSwiftUI = CGRect.zero
    private weak var referenceView: NSView?

    fileprivate func record(
        _ frames: [SpeechSelfTestFrameKey: CGRect], for cardID: UUID?,
        referenceInSwiftUI: CGRect, referenceView: NSView
    ) {
        self.cardID = cardID
        self.frames = frames
        self.referenceInSwiftUI = referenceInSwiftUI
        self.referenceView = referenceView
    }

    func layout(for cardID: UUID?, in window: NSWindow) -> SpeechSelfTestLayout? {
        guard let cardID, cardID == self.cardID, let referenceView, referenceView.window === window,
              let content = window.contentView else { return nil }
        return SpeechSelfTestLayout(
            frames: frames, referenceInSwiftUI: referenceInSwiftUI,
            referenceInWindow: referenceView.convert(referenceView.bounds, to: nil),
            contentInWindow: content.convert(content.bounds, to: nil)
        )
    }
}

private struct SpeechSelfTestFrameRecorderKey: EnvironmentKey {
    static let defaultValue: SpeechSelfTestFrameRecorder? = nil
}

private extension EnvironmentValues {
    var speechSelfTestFrameRecorder: SpeechSelfTestFrameRecorder? {
        get { self[SpeechSelfTestFrameRecorderKey.self] }
        set { self[SpeechSelfTestFrameRecorderKey.self] = newValue }
    }
}

private struct SpeechSelfTestFrameAnchors: PreferenceKey {
    typealias Value = [SpeechSelfTestFrameKey: Anchor<CGRect>]

    static var defaultValue: Value { [:] }

    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue()) { current, _ in current }
    }
}

private struct SpeechSelfTestFrameModifier: ViewModifier {
    @Environment(\.speechSelfTestFrameRecorder) private var recorder
    let key: SpeechSelfTestFrameKey?

    func body(content: Content) -> some View {
        if recorder != nil, let key {
            content.transformAnchorPreference(key: SpeechSelfTestFrameAnchors.self, value: .bounds) { frames, anchor in
                frames[key] = anchor
            }
        } else {
            content
        }
    }
}

private struct SpeechSelfTestFrameReference: NSViewRepresentable {
    final class ReferenceView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    let recorder: SpeechSelfTestFrameRecorder
    let cardID: UUID?
    let frames: [SpeechSelfTestFrameKey: CGRect]
    let frameInSwiftUI: CGRect

    func makeNSView(context: Context) -> ReferenceView { ReferenceView(frame: .zero) }

    func updateNSView(_ view: ReferenceView, context: Context) {
        recorder.record(frames, for: cardID, referenceInSwiftUI: frameInSwiftUI, referenceView: view)
    }
}

extension View {
    @MainActor
    func recordSpeechSelfTestFrame(_ key: SpeechSelfTestFrameKey?) -> some View {
        modifier(SpeechSelfTestFrameModifier(key: key))
    }

    @MainActor
    func recordSpeechSelfTestFrames(in recorder: SpeechSelfTestFrameRecorder, cardID: UUID?) -> some View {
        overlayPreferenceValue(SpeechSelfTestFrameAnchors.self) { anchors in
            GeometryReader { proxy in
                let global = proxy.frame(in: .global)
                let frames = anchors.mapValues { proxy[$0].offsetBy(dx: global.minX, dy: global.minY) }
                // The two reference frames describe the same area, including any hosting inset.
                SpeechSelfTestFrameReference(recorder: recorder, cardID: cardID, frames: frames, frameInSwiftUI: global)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .environment(\.speechSelfTestFrameRecorder, recorder)
    }
}

enum SpeechSelfTestPolicy {
    static let stepCount = 10
    static let sentenceLayoutLimit = 3.0
    static let calibrationLimit = 25.0
    static let startLimit = 1.0
    static let tokenRangeLimit = 0.5
    static let replacementRangeLimit = 0.6
    static let stopLimit = 0.5
    static let quietTime = 1.0
    static let passageTime = 2.5
    static let interruptionDelay = 0.1
    static let readingToggleDelay = 0.15

    enum Check: String, Encodable, Sendable {
        case sentence, passage, stop, token, replaceToken, interruptPassage, dismiss
        case record, reading, toggleReading, autoRead

        var expectation: String {
            switch self {
            case .sentence: "The idle card shows the source line and its footer speaker."
            case .passage: "The passage starts within 1 s. Over 2.5 s its highlight changes at least three times in text order, with two speaking snapshots."
            case .stop: "The speaking passage becomes idle within 0.5 s and stays idle for 1 s."
            case .token: "The second word starts within 1 s, reports a range within 0.5 s of the click and finishes."
            case .replaceToken: "Two clicks in one run-loop turn submit only the second word, which reports a range within 0.6 s of its click and finishes."
            case .interruptPassage: "The word click 100 ms after the footer click replaces the speaking passage with the word."
            case .dismiss: "Dismissing the card hides it and stops the speaking passage immediately."
            case .record:
                "The idle word card shows distinct noun and verb reading rows. "
                    + "The utterances carry different IPA values for the two readings in each accent."
            case .reading: "The selected reading starts within 1 s and finishes. Record whether it requested a transcription and whether IPA reached the utterance."
            case .toggleReading: "The first British click starts the reading. The second click, 150 ms later, stops it within 0.5 s."
            case .autoRead: "The passage starts within 1 s of showing the card, highlights words in order and finishes, with one muted utterance and no clicks."
            }
        }

        var snapshotNames: [String] {
            switch self {
            case .sentence, .stop, .record, .toggleReading: ["idle"]
            case .passage: ["speaking-1", "speaking-2"]
            case .autoRead: ["speaking-1", "speaking-2", "idle"]
            case .token, .replaceToken, .interruptPassage, .dismiss, .reading: ["speaking"]
            }
        }
    }

    enum Subject: Equatable, Encodable, Sendable {
        case passage(card: UUID, side: String)
        case token(card: UUID, run: Int)
        case reading(card: UUID, group: Int, accent: String?)

        init(_ id: CardSpeechID) {
            switch id {
            case let .passage(card, side):
                self = .passage(card: card, side: side == .source ? "source" : "translation")
            case let .token(card, word):
                self = .token(card: card, run: word)
            case let .reading(card, group, accent):
                self = .reading(card: card, group: group, accent: accent?.rawValue)
            }
        }
    }

    struct State: Equatable, Encodable, Sendable {
        var speaking: Subject?
        var range: NSRange?
        var spokenText: String?
        var highlightedRun: Int?
        var highlightedWord: String?
        var caption: String?
    }

    struct Sample: Encodable, Sendable {
        let at: TimeInterval
        let state: State
    }

    struct Click: Encodable, Sendable {
        let label: String
        let key: SpeechSelfTestFrameKey?
        let at: TimeInterval
        let speakingBefore: Subject?
        var frameInSwiftUI: CGRect?
        var pointInWindow: CGPoint?
        var mouseDownReturned = false
        var mouseUpReturned = false
        var failure: String?

        var deliveredPoint: CGPoint? { mouseUpReturned ? pointInWindow : nil }

        mutating func locate(in layout: SpeechSelfTestLayout?) -> CGPoint? {
            guard let key, let frame = layout?.frame(for: key) else {
                failure = "Could not locate button \(label) (\(key?.name ?? "no key"))."
                return nil
            }
            frameInSwiftUI = frame.frameInSwiftUI
            pointInWindow = frame.pointInWindow
            guard frame.centreInsideWindow else {
                failure = "Button \(label) (\(key.name)) is outside the card."
                return nil
            }
            return frame.pointInWindow
        }
    }

    struct Utterance: Encodable, Sendable {
        struct IPAAttribute: Encodable, Sendable {
            let value: String
            let location: Int
            let length: Int
        }

        let at: TimeInterval
        let subject: Subject
        let text: String
        let voiceIdentifier: String
        let volume: Float
        let requestedTranscription: Bool
        let trustsTranscriptions: Bool
        let carriesIPA: Bool
        let ipaAttributes: [IPAAttribute]

        static func recording(
            at: TimeInterval, subject: Subject, input: SpeechUtteranceInput, utterance: AVSpeechUtterance
        ) -> Self {
            let attributed = utterance.attributedSpeechString
            let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
            var attributes: [IPAAttribute] = []
            attributed.enumerateAttribute(key, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
                guard let value = value as? String else { return }
                attributes.append(IPAAttribute(value: value, location: range.location, length: range.length))
            }
            return Self(
                at: at, subject: subject, text: utterance.speechString, voiceIdentifier: input.voice.identifier,
                volume: utterance.volume,
                requestedTranscription: input.transcription != nil, trustsTranscriptions: input.trustsTranscriptions,
                carriesIPA: !attributes.isEmpty, ipaAttributes: attributes
            )
        }
    }

    struct Snapshot: Encodable, Sendable {
        let at: TimeInterval
        let name: String
        let state: State
        let file: String
        let failure: String?
    }

    struct Dismissal: Encodable, Sendable {
        let at: TimeInterval
        let speakingBefore: Subject?
        let speakingAfter: Subject?
        let visibleAfter: Bool
    }

    struct Row: Encodable, Sendable {
        struct Item: Encodable, Sendable {
            let tag: String?
            let transcription: String?
            let speaker: String?
            let speakerKey: SpeechSelfTestFrameKey?
        }

        let group: Int
        let label: String
        let items: [Item]

        func hasPartOfSpeech(_ name: String) -> Bool {
            label.lowercased().split(separator: ",").contains {
                $0.split(separator: " ").last == Substring(name)
            }
        }
    }

    struct Evidence: Encodable, Sendable {
        var samples: [Sample] = []
        var clicks: [Click] = []
        var utterances: [Utterance] = []
        var snapshots: [Snapshot] = []
        var dismissal: Dismissal?
        var sourceLinePresent: Bool?
        var footerSpeakerPresent: Bool?
        var rows: [Row] = []
        var controlFrames: [String: SpeechSelfTestLayout.LocatedFrame] = [:]
        var presentedAt: TimeInterval?
        var finishedAt: TimeInterval?
    }

    static func stepVerdict(number: Int, attempts: [Bool]) -> Bool? {
        guard attempts.count == (number == 8 ? 5 : 1) else { return nil }
        return attempts.allSatisfy { $0 }
    }

    static func calibrationReady(_ verdicts: [IPACalibration.Verdict?]) -> Bool {
        verdicts.count == EnglishAccent.allCases.count && verdicts.allSatisfy { $0 != nil }
    }

    static func recordIPAFailures(rows: [Row], utterances: [Utterance]) -> [String] {
        guard let noun = rows.first(where: { $0.hasPartOfSpeech("noun") }),
              let verb = rows.first(where: { $0.hasPartOfSpeech("verb") }), noun.group != verb.group else { return [] }

        func values(for group: Int, accent: EnglishAccent) -> [String] {
            utterances.first { utterance in
                guard case let .reading(_, readingGroup, readingAccent) = utterance.subject else { return false }
                return readingGroup == group && readingAccent == accent.rawValue
            }?.ipaAttributes.map(\.value) ?? []
        }

        return HeadwordReadings.accentOrder.compactMap { accent in
            let nounIPA = values(for: noun.group, accent: accent)
            let verbIPA = values(for: verb.group, accent: accent)
            let accentName = accent.rawValue.capitalized
            if nounIPA.isEmpty || verbIPA.isEmpty {
                return "Missing IPA on the \(accentName) noun or verb utterance."
            }
            if nounIPA == verbIPA {
                return "The \(accentName) noun and verb utterances carry the same IPA values."
            }
            return nil
        }
    }

    static func failures(
        for check: Check, target: Subject?, passage: Subject? = nil, in evidence: Evidence
    ) -> [String] {
        var failures = evidence.clicks.compactMap(\.failure) + evidence.snapshots.compactMap(\.failure)
        for name in check.snapshotNames where !evidence.snapshots.contains(where: { image in
            guard image.name == name, image.failure == nil else { return false }
            let expected = name == "idle" ? nil : target
            return (name == "idle" || expected != nil) && image.state.speaking == expected
        }) {
            failures.append("Missing \(name) snapshot in the expected state.")
        }
        failures += behaviourFailures(for: check, target: target, passage: passage, in: evidence)
        return failures
    }

    private static func behaviourFailures(
        for check: Check, target: Subject?, passage: Subject?, in evidence: Evidence
    ) -> [String] {
        switch check {
        case .sentence:
            var failures: [String] = []
            if evidence.sourceLinePresent != true { failures.append("The source line was not found.") }
            if evidence.footerSpeakerPresent != true { failures.append("The footer speaker was not found.") }
            return failures
        case .record:
            let noun = evidence.rows.first { $0.hasPartOfSpeech("noun") }
            let verb = evidence.rows.first { $0.hasPartOfSpeech("verb") }
            return noun != nil && verb != nil && noun?.group != verb?.group
                ? [] : ["Distinct noun and verb reading rows were not found."]
        default:
            break
        }

        guard let target else { return ["The expected speech target was not available."] }
        if check == .autoRead { return autoReadFailures(target, in: evidence) }
        let clicks = evidence.clicks.filter(\.mouseUpReturned)
        let expectedClicks = [.replaceToken, .interruptPassage, .toggleReading].contains(check) ? 2 : 1
        guard clicks.count == expectedClicks, let first = clicks.first, let last = clicks.last else {
            return ["Expected \(expectedClicks) delivered click(s), observed \(clicks.count)."]
        }

        switch check {
        case .passage:
            guard let start = started(target, after: first, in: evidence) else {
                return ["The passage did not start within 1 s."]
            }
            return passageFailures(target, startedAt: start.at, in: evidence)
        case .stop:
            return stopFailures(target, after: first, quietFor: quietTime, in: evidence)
        case .token:
            return wordFailures(target, after: first, rangeLimit: tokenRangeLimit, in: evidence)
        case .replaceToken:
            var failures = wordFailures(target, after: last, rangeLimit: replacementRangeLimit, in: evidence)
            let submitted = evidence.utterances.filter { $0.at >= first.at }
            if submitted.map(\.subject) != [target]
                || evidence.samples.contains(where: { sample in
                    sample.at >= first.at && sample.state.speaking.map { $0 != target } == true
                }) {
                failures.append("The two clicks did not submit only the second word.")
            }
            return failures
        case .interruptPassage:
            var failures = wordFailures(target, after: last, rangeLimit: nil, in: evidence)
            if passage == nil || last.speakingBefore != passage || first.speakingBefore != nil
                || !evidence.samples.contains(where: { $0.at >= first.at && $0.at <= last.at && $0.state.speaking == passage }) {
                failures.append("The passage was not started by the first click and speaking at the word click.")
            }
            if let passage, let wordStart = started(target, after: last, in: evidence),
               evidence.samples.contains(where: { $0.at > wordStart.at && $0.state.speaking == passage }) {
                failures.append("The passage resumed after the word began.")
            }
            return failures + intervalFailures(from: first, to: last, delay: interruptionDelay)
        case .dismiss:
            guard started(target, after: first, in: evidence) != nil,
                  let dismissal = evidence.dismissal, dismissal.speakingBefore == target,
                  dismissal.speakingAfter == nil, !dismissal.visibleAfter else {
                return ["The visible card did not dismiss and stop an active passage synchronously."]
            }
            return []
        case .reading:
            var failures = wordFailures(target, after: first, rangeLimit: nil, in: evidence)
            if !evidence.utterances.contains(where: { $0.at >= first.at && $0.subject == target }) {
                failures.append("No utterance was recorded for the reading.")
            }
            return failures
        case .toggleReading:
            var failures = stopFailures(target, after: last, quietFor: 0, in: evidence)
            if first.speakingBefore != nil || (started(target, after: first, in: evidence)?.at ?? .infinity) > last.at {
                failures.append("The first click did not start the reading before the second click.")
            }
            return failures + intervalFailures(from: first, to: last, delay: readingToggleDelay)
        case .sentence, .record, .autoRead:
            return []
        }
    }

    private static func started(_ target: Subject, after click: Click, in evidence: Evidence) -> Sample? {
        guard click.speakingBefore != target else { return nil }
        return evidence.samples.first {
            $0.at >= click.at && $0.at <= click.at + startLimit && $0.state.speaking == target
        }
    }

    private static func passageFailures(_ target: Subject, startedAt: TimeInterval, in evidence: Evidence) -> [String] {
        let end = startedAt + passageTime
        var failures: [String] = []
        if (evidence.finishedAt ?? 0) < end { failures.append("The passage was sampled for less than 2.5 s.") }
        return failures + highlightFailures(target, from: startedAt, through: end, in: evidence)
    }

    private static func highlightFailures(
        _ target: Subject, from start: TimeInterval, through end: TimeInterval, in evidence: Evidence
    ) -> [String] {
        let runs = evidence.samples.compactMap { sample in
            sample.at >= start && sample.at <= end && sample.state.speaking == target
                ? sample.state.highlightedRun : nil
        }
        let changes = zip(runs, runs.dropFirst()).filter { $0.0 != $0.1 }
        var failures: [String] = []
        if changes.count < 3 { failures.append("The passage highlight changed fewer than three times.") }
        if changes.contains(where: { $0.0 > $0.1 }) { failures.append("The passage highlight moved backwards.") }
        return failures
    }

    private static func autoReadFailures(_ target: Subject, in evidence: Evidence) -> [String] {
        guard let presentedAt = evidence.presentedAt,
              let start = evidence.samples.first(where: {
                  $0.at >= presentedAt && $0.at <= presentedAt + startLimit && $0.state.speaking == target
              }) else { return ["The passage did not start within 1 s of showing the card."] }
        var failures: [String] = []
        if !evidence.clicks.isEmpty { failures.append("A click was recorded on the automatically read card.") }
        if evidence.utterances.count != 1 || evidence.utterances.first?.subject != target
            || evidence.utterances.first?.volume != 0 || (evidence.utterances.first?.at ?? 0) < presentedAt {
            failures.append("Expected exactly one zero-volume passage utterance after showing the card.")
        }
        guard let end = evidence.samples.first(where: { $0.at > start.at && $0.state.speaking != target }),
              end.state.speaking == nil else { return failures + ["The passage did not finish at idle."] }
        if (evidence.finishedAt ?? 0) < end.at + quietTime
            || evidence.samples.contains(where: { $0.at > end.at && $0.state.speaking != nil }) {
            failures.append("Speech did not remain idle after the passage finished.")
        }
        return failures + highlightFailures(target, from: start.at, through: end.at, in: evidence)
    }

    private static func stopFailures(
        _ target: Subject, after click: Click, quietFor: TimeInterval, in evidence: Evidence
    ) -> [String] {
        guard click.speakingBefore == target,
              let stop = evidence.samples.first(where: {
                  $0.at >= click.at && $0.at <= click.at + stopLimit && $0.state.speaking == nil
              }) else { return ["An active control did not reach idle within 0.5 s of the click."] }
        let end = stop.at + quietFor
        guard (evidence.finishedAt ?? 0) >= end,
              !evidence.samples.contains(where: { $0.at > stop.at && $0.state.speaking != nil }) else {
            return ["Speech did not remain idle for the observation period."]
        }
        return []
    }

    private static func wordFailures(
        _ target: Subject, after click: Click, rangeLimit: TimeInterval?, in evidence: Evidence
    ) -> [String] {
        guard let start = started(target, after: click, in: evidence) else {
            return ["The expected word or reading did not start within 1 s."]
        }
        let afterStart = evidence.samples.filter { $0.at >= start.at }
        let end = afterStart.first { $0.state.speaking != target }
        var failures: [String] = []
        if let rangeLimit, !afterStart.contains(where: {
            $0.at <= click.at + rangeLimit && $0.at < (end?.at ?? .infinity)
                && $0.state.speaking == target && $0.state.range != nil
        }) {
            failures.append("The first range did not arrive within \(rangeLimit) s of the click.")
        }
        if end == nil || end?.state.speaking != nil {
            failures.append("The expected word or reading did not finish at idle.")
        }
        return failures
    }

    private static func intervalFailures(from first: Click, to last: Click, delay: TimeInterval) -> [String] {
        let interval = last.at - first.at
        // Allow one delayed run-loop wake without accepting clicks spaced like separate actions.
        return abs(interval - delay) <= 0.05 ? [] : ["Click interval was \(interval) s, expected \(delay) s."]
    }
}

private struct SpeechSelfTestReport: Encodable, Sendable {
    struct Voice: Encodable, Sendable {
        let accent: String
        let identifier: String?
        let name: String?
        let language: String?
        let calibration: String

        var verdict: IPACalibration.Verdict? { IPACalibration.Verdict(rawValue: calibration) }
    }

    struct LayoutWait: Encodable, Sendable {
        let waited: TimeInterval
        let ready: Bool
        let keys: [String]
        let referenceInSwiftUI: CGRect?
        let referenceInWindow: CGRect?
    }

    struct CalibrationWait: Encodable, Sendable {
        let waited: TimeInterval
        let ready: Bool
        let voices: [Voice]
    }

    struct Attempt: Encodable, Sendable {
        let action: String
        let expected: String
        let target: SpeechSelfTestPolicy.Subject?
        let startedAt: TimeInterval
        let voicesAtStart: [Voice]
        var voicesAtEnd: [Voice]?
        var observed = SpeechSelfTestPolicy.Evidence()
        var passed: Bool?
        var failures: [String]?
    }

    struct Step: Encodable, Sendable {
        let number: Int
        var attempts: [Attempt] = []
        var passed: Bool?
        var failures: [String]?
    }

    struct Summary: Encodable, Sendable {
        let passed: Int
        let failed: Int
        let unfinished: Int
    }

    let macOS = ProcessInfo.processInfo.operatingSystemVersionString
    var voiceListLoadedBeforeStart: Bool?
    var voiceListLoaded = false
    var voices: [Voice] = []
    var layoutBeforeStep1: LayoutWait?
    var calibrationBeforeStep8: CalibrationWait?
    var steps: [Step] = []
    var completion = "inProgress"
    var summary = Summary(passed: 0, failed: 0, unfinished: SpeechSelfTestPolicy.stepCount)

    mutating func updateSummary() {
        let passed = steps.filter { $0.passed == true }.count
        let failed = steps.filter { $0.passed == false }.count
        summary = Summary(passed: passed, failed: failed, unfinished: SpeechSelfTestPolicy.stepCount - passed - failed)
    }

    func write(to directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: directory.appendingPathComponent("report.json"), options: .atomic)
    }
}

enum SpeechSelfTestWatchdog {
    static func arm(
        deadline: DispatchTime,
        exitGracePeriod: DispatchTimeInterval = .seconds(2),
        writeReport: @escaping @Sendable () -> Void,
        exit: @escaping @Sendable () -> Void
    ) {
        // Give the report time to reach disk before enforcing the exit independently of the write.
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: deadline + exitGracePeriod, execute: exit)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: deadline) {
            writeReport()
            exit()
        }
    }
}

@MainActor
final class SpeechSelfTest {
    private typealias Policy = SpeechSelfTestPolicy

    private struct Control {
        let label: String
        var key: SpeechSelfTestFrameKey?
        var target: Policy.Subject?
    }

    private struct Frame {
        let bitmap: NSBitmapImageRep
        let state: Policy.State
        let at: TimeInterval
        let windowBounds: CGRect
    }

    private struct Picture {
        let name: String
        let frame: Frame?
        let mark: CGPoint?
    }

    private let directory: URL
    private let panel: TranslatePanelController
    private let speech: SpeechController<CardSpeechID>
    private let frameRecorder = SpeechSelfTestFrameRecorder()
    private let showSentence: @MainActor (UUID?) -> Void
    private let showWord: @MainActor (String) -> Void
    private let beganAt = ProcessInfo.processInfo.systemUptime
    private let checkpoint = OSAllocatedUnfairLock(initialState: SpeechSelfTestReport())
    private var report = SpeechSelfTestReport() {
        didSet {
            let value = report
            checkpoint.withLock { $0 = value }
        }
    }
    private var preparedRequest: CardSpeechRequest?
    private var submittedRequest: CardSpeechRequest?
    private var pendingPictures: [Picture] = []
    private var eventNumber = 0
    private(set) var autoReadCardID: UUID?

    init(
        directory: String,
        panel: TranslatePanelController,
        speech: SpeechController<CardSpeechID>,
        showSentence: @escaping @MainActor (UUID?) -> Void,
        showWord: @escaping @MainActor (String) -> Void
    ) {
        self.directory = URL(fileURLWithPath: directory, isDirectory: true)
        self.panel = panel
        self.speech = speech
        self.showSentence = showSentence
        self.showWord = showWord
        panel.speechSelfTestFrames = frameRecorder

        // The window may block while dispatching a mouse-down or drawing. Keep the deadline off its run loop.
        let deadline = DispatchTime.now() + .seconds(150)
        SpeechSelfTestWatchdog.arm(deadline: deadline) { [checkpoint = self.checkpoint, directory = self.directory] in
            var report = checkpoint.withLock { $0 }
            report.completion = "watchdog"
            if let step = report.steps.indices.last, report.steps[step].passed == nil {
                report.steps[step].passed = false
                if let attempt = report.steps[step].attempts.indices.last,
                   report.steps[step].attempts[attempt].passed == nil {
                    report.steps[step].attempts[attempt].passed = false
                    report.steps[step].attempts[attempt].failures = ["The 150 s watchdog expired."]
                }
            }
            report.updateSummary()
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try report.write(to: directory)
            } catch {
                Self.logOutputError(error)
            }
        } exit: {
            Darwin._exit(124)
        }
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime - beganAt }

    func prepare(_ request: CardSpeechRequest) {
        preparedRequest = request
    }

    func recordUtterance(_ input: SpeechUtteranceInput, utterance: AVSpeechUtterance) {
        precondition(utterance.volume == 0)
        sample()
        guard let request = preparedRequest else { return }
        preparedRequest = nil
        submittedRequest = request
        let entry = Policy.Utterance.recording(
            at: now, subject: Policy.Subject(request.id), input: input, utterance: utterance
        )
        editEvidence { $0.utterances.append(entry) }
    }

    func run() async {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try report.write(to: directory)
        } catch {
            Self.logOutputError(error)
            NSApp.terminate(nil)
            return
        }

        let timer = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        RunLoop.main.add(timer, forMode: .common)
        await wait(until: now + 20) { speech.hasLoadedVoices }
        report.voiceListLoadedBeforeStart = speech.hasLoadedVoices
        saveReport()

        await runSentence()
        await runRecord()
        await runTomato()
        await runAutoRead()

        timer.invalidate()
        panel.dismiss()
        report.completion = "finished"
        saveReport()
        NSApp.terminate(nil)
    }

    private func runSentence() async {
        showSentence(nil)
        let layoutStartedAt = now
        await wait(until: layoutStartedAt + Policy.sentenceLayoutLimit) {
            controlLayout()?.readyForSentence == true
        }
        let layout = controlLayout()
        report.layoutBeforeStep1 = SpeechSelfTestReport.LayoutWait(
            waited: now - layoutStartedAt, ready: layout?.readyForSentence == true,
            keys: layout?.frames.keys.map(\.name).sorted() ?? [],
            referenceInSwiftUI: layout?.referenceInSwiftUI, referenceInWindow: layout?.referenceInWindow
        )

        let footer = passageControl()
        beginStep(1)
        begin(.sentence, "Inspect the sentence demo", target: footer.target)
        let words = tokenControls()
        editEvidence {
            $0.sourceLinePresent = layout?.frame(for: .sourceLine)?.centreInsideWindow == true
                && !words.isEmpty && words.allSatisfy { word in
                    word.key.flatMap { layout?.frame(for: $0) }?.centreInsideWindow == true
            }
            $0.footerSpeakerPresent = layout?.frame(for: .passage)?.centreInsideWindow == true
        }
        picture("idle")
        finish(.sentence)

        let play = passageControl()
        beginStep(2)
        begin(.passage, "Click the footer speaker", target: play.target)
        let passageClick = click(play)
        if let start = await awaitStart(play, after: passageClick) {
            await wait(until: start.at + 0.4)
            picture("speaking-1")
            await wait(until: start.at + 1.5)
            picture("speaking-2")
            await wait(until: start.at + Policy.passageTime)
        }
        finish(.passage)

        beginStep(3)
        begin(.stop, "Click the footer stop button", target: play.target)
        let stop = click(Control(label: String(localized: "Stop"), key: play.key, target: play.target))
        await wait(until: stop.at + Policy.stopLimit) { speech.state == .idle }
        await wait(until: now + Policy.quietTime)
        picture("idle")
        finish(.stop)
        await restoreSentenceIfNeeded()

        let second = token(at: 1)
        beginStep(4)
        begin(.token, "Click the second word", target: second.target)
        await speakAndWait(second)
        finish(.token)
        await restoreSentenceIfNeeded()

        let first = token(at: 0)
        let third = token(at: 2)
        beginStep(5)
        begin(.replaceToken, "Click two words in the same run-loop turn", target: third.target)
        let beforePair = captureFrame()
        click(first, precedingFrame: beforePair)
        let lastTap = click(third, pictureIndex: 2, precedingFrame: beforePair)
        await observeWord(third, after: lastTap)
        finish(.replaceToken)
        await restoreSentenceIfNeeded()

        let passage = passageControl()
        let word = token(at: 1)
        beginStep(6)
        begin(.interruptPassage, "Click the footer, then a word 100 ms later", target: word.target)
        let start = click(passage)
        await wait(until: start.at + Policy.interruptionDelay)
        let interrupt = click(word, pictureIndex: 2)
        await observeWord(word, after: interrupt)
        finish(.interruptPassage, passage: passage.target)
        await restoreSentenceIfNeeded()

        let beforeDismiss = passageControl()
        beginStep(7)
        begin(.dismiss, "Start the passage and dismiss the sentence card", target: beforeDismiss.target)
        let dismissClick = click(beforeDismiss)
        if await awaitStart(beforeDismiss, after: dismissClick) != nil {
            await wait(until: now + 0.5) { samples.last?.state.range != nil || speech.state == .idle }
            picture("speaking")
        }
        let active = speech.state.speakingID.map(Policy.Subject.init)
        let dismissedAt = now
        panel.dismiss()
        let experience = Policy.Dismissal(
            at: dismissedAt, speakingBefore: active,
            speakingAfter: speech.state.speakingID.map(Policy.Subject.init), visibleAfter: panel.isVisible
        )
        editEvidence { $0.dismissal = experience }
        finish(.dismiss)
    }

    private func runRecord() async {
        let calibrationStartedAt = now
        await wait(until: calibrationStartedAt + Policy.calibrationLimit) {
            Policy.calibrationReady(voices().map(\.verdict))
        }
        let calibratedVoices = voices()
        report.calibrationBeforeStep8 = SpeechSelfTestReport.CalibrationWait(
            waited: now - calibrationStartedAt,
            ready: Policy.calibrationReady(calibratedVoices.map(\.verdict)), voices: calibratedVoices
        )
        beginStep(8)
        begin(.record, "Open the record word demo")
        await openWord("record")
        let rows = readingRows()
        editEvidence { $0.rows = rows }
        picture("idle")
        finish(.record)

        for part in ["noun", "verb"] {
            for accent in HeadwordReadings.accentOrder {
                let control = readingControl(accent, rows: rows, partOfSpeech: part)
                begin(.reading, "Click the \(part) \(accent.rawValue) speaker", target: control.target)
                await speakAndWait(control)
                finish(.reading)
                if speech.state != .idle {
                    panel.dismiss()
                    await openWord("record")
                }
            }
        }
    }

    private func runTomato() async {
        beginStep(9)
        await openWord("tomato")
        let british = readingControl(.british, rows: readingRows())
        begin(.toggleReading, "Click the British speaker twice, 150 ms apart", target: british.target)
        let start = click(british)
        await wait(until: start.at + Policy.readingToggleDelay)
        let stop = click(Control(label: String(localized: "Stop"), key: british.key, target: british.target), pictureIndex: 2)
        await wait(until: stop.at + Policy.stopLimit) { speech.state == .idle }
        picture("idle")
        finish(.toggleReading)
    }

    private func runAutoRead() async {
        panel.dismiss()
        let cardID = UUID()
        autoReadCardID = cardID
        defer { autoReadCardID = nil }
        let target = Policy.Subject(.passage(card: cardID, side: .source))
        beginStep(Policy.stepCount)
        begin(.autoRead, "Show the sentence with automatic reading enabled", target: target)
        let presentedAt = now
        editEvidence { $0.presentedAt = presentedAt }
        showSentence(cardID)
        sample()
        let deadline = presentedAt + Policy.startLimit
        await wait(until: deadline) { samples.contains { $0.state.speaking == target } }
        if let start = samples.first(where: { $0.at <= deadline && $0.state.speaking == target }) {
            await wait(until: start.at + 0.4)
            picture("speaking-1")
            await wait(until: start.at + 1.5)
            picture("speaking-2")
            await wait(until: start.at + 15) { speech.state == .idle }
            picture("idle")
            if speech.state == .idle {
                // A new voice publication re-evaluates eligibility on the same card.
                await speech.loadVoices().value
            }
            await wait(until: now + Policy.quietTime)
        }
        finish(.autoRead)
    }

    private func restoreSentenceIfNeeded() async {
        guard speech.state != .idle else { return }
        panel.dismiss()
        showSentence(nil)
        await wait(until: now + 0.25)
    }

    private func openWord(_ word: String) async {
        showWord(word)
        await wait(until: now + 5) { panel.model.pronunciationGroups != nil }
        await wait(until: now + 0.25)
    }

    private func wait(until deadline: TimeInterval, or ready: () -> Bool = { false }) async {
        while !Task.isCancelled, !ready() {
            let remaining = deadline - now
            guard remaining > 0 else { return }
            try? await Task.sleep(for: .seconds(min(remaining, 0.02)))
        }
    }

    private func speakAndWait(_ control: Control) async {
        let press = click(control)
        await observeWord(control, after: press)
    }

    private func observeWord(_ control: Control, after click: Policy.Click) async {
        guard await awaitStart(control, after: click) != nil else { return }
        await wait(until: now + 0.1) { samples.last?.state.range != nil || speech.state == .idle }
        picture("speaking")
        await wait(until: now + 5) { speech.state == .idle }
    }

    private func awaitStart(_ control: Control, after click: Policy.Click) async -> Policy.Sample? {
        guard let target = control.target, click.mouseUpReturned else { return nil }
        let deadline = click.at + Policy.startLimit
        await wait(until: deadline) {
            samples.contains { $0.at >= click.at && $0.state.speaking == target }
        }
        return samples.first { $0.at >= click.at && $0.at <= deadline && $0.state.speaking == target }
    }

    private func voices() -> [SpeechSelfTestReport.Voice] {
        EnglishAccent.allCases.map { accent in
            let voice = speech.voice(language: "en", accent: accent)
            let verdict = voice.flatMap { IPACalibrator.shared.verdict(for: $0.identifier) }
            return SpeechSelfTestReport.Voice(
                accent: accent.rawValue, identifier: voice?.identifier, name: voice?.name, language: voice?.language,
                calibration: verdict?.rawValue ?? (voice == nil ? "noVoice" : "noVerdict")
            )
        }
    }

    private func beginStep(_ number: Int) {
        report.steps.append(SpeechSelfTestReport.Step(number: number))
    }

    private func begin(_ check: Policy.Check, _ action: String, target: Policy.Subject? = nil) {
        report.steps[report.steps.count - 1].attempts.append(SpeechSelfTestReport.Attempt(
            action: action, expected: check.expectation, target: target, startedAt: now, voicesAtStart: voices()
        ))
        sample()
    }

    private func finish(_ check: Policy.Check, passage: Policy.Subject? = nil) {
        sample()
        writePictures()
        let endedAt = now
        editEvidence { $0.finishedAt = endedAt }
        let stepIndex = report.steps.count - 1
        var step = report.steps[stepIndex]
        let attemptIndex = step.attempts.count - 1
        var attempt = step.attempts[attemptIndex]
        let failures = Policy.failures(for: check, target: attempt.target, passage: passage, in: attempt.observed)
        attempt.voicesAtEnd = voices()
        attempt.failures = failures
        attempt.passed = failures.isEmpty
        step.attempts[attemptIndex] = attempt
        step.passed = Policy.stepVerdict(number: step.number, attempts: step.attempts.compactMap(\.passed))
        if step.number == 8, let passed = step.passed {
            let failures = Policy.recordIPAFailures(
                rows: step.attempts[0].observed.rows,
                utterances: step.attempts.dropFirst().flatMap { $0.observed.utterances }
            )
            step.failures = failures
            step.passed = passed && failures.isEmpty
        }
        report.steps[stepIndex] = step
        saveReport()
    }

    private func saveReport() {
        report.voices = voices()
        report.voiceListLoaded = speech.hasLoadedVoices
        report.updateSummary()
        do { try report.write(to: directory) } catch { Self.logOutputError(error) }
    }

    private nonisolated static func logOutputError(_ error: Error) {
        FileHandle.standardError.write(Data("Speech self-test output: \(error)\n".utf8))
    }

    private var samples: [Policy.Sample] { report.steps.last?.attempts.last?.observed.samples ?? [] }

    private func editEvidence(_ edit: (inout Policy.Evidence) -> Void) {
        guard let step = report.steps.indices.last,
              let attempt = report.steps[step].attempts.indices.last,
              report.steps[step].attempts[attempt].passed == nil else { return }
        edit(&report.steps[step].attempts[attempt].observed)
    }

    private func sample() {
        let state = observedState()
        guard state != samples.last?.state else { return }
        let entry = Policy.Sample(at: now, state: state)
        editEvidence { $0.samples.append(entry) }
    }

    private func observedState() -> Policy.State {
        let state = speech.state
        let model = panel.model
        var result = Policy.State(caption: model.wordCaption)
        guard case let .speaking(id, range) = state else { return result }
        result.speaking = Policy.Subject(id)
        if let range, let request = submittedRequest, request.id == id {
            result.range = NSRange(range, in: request.text)
            result.spokenText = String(request.text[range])
        }
        if let side = model.tokenisedSide, let card = model.context?.cardID,
           let run = SentenceSpeech.highlightedRun(
               state: state, cardID: card, side: side, passageText: model.startedPassageText
           ) {
            result.highlightedRun = run
            result.highlightedWord = side.runs[run].text
        }
        return result
    }

    private func passageControl() -> Control {
        let request = panel.model.passageRequest
        let readsTranslation = request.map { $0.id == .passage(card: $0.id.cardID, side: .translation) } ?? false
        return Control(
            label: readsTranslation ? String(localized: "Listen to the Translation") : String(localized: "Listen to the Original"),
            key: .passage, target: request.map { Policy.Subject($0.id) }
        )
    }

    private func tokenControls() -> [Control] {
        guard let card = panel.model.context?.cardID, let side = panel.model.tokenisedSide else { return [] }
        return SentenceSpeech.pieces(of: side.runs).compactMap { piece in
            guard case let .word(run) = piece.kind else { return nil }
            return Control(label: piece.text, key: .token(side: side.side, run: run), target: .token(card: card, run: run))
        }
    }

    private func token(at index: Int) -> Control {
        let tokens = tokenControls()
        return tokens.indices.contains(index) ? tokens[index] : Control(label: "Word \(index + 1)")
    }

    private func readingRows() -> [Policy.Row] {
        let model = panel.model
        guard let context = model.context, let entry = model.systemEntry, let groups = model.pronunciationGroups else { return [] }
        let headword = entry.headword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let language = HeadwordReadings.language(
            sourceLanguage: context.sourceLanguage, headword: headword.isEmpty ? context.source : headword, groups: groups
        ) else { return [] }
        return HeadwordReadings.rows(
            language: language, groups: groups, printed: entry.pronunciation,
            hasVoice: speech.canSpeak(language: language), accents: HeadwordReadings.labelledAccents(in: speech.voices)
        ).map { row in
            let items = row.items.map { item in
                Policy.Row.Item(
                    tag: item.tag?.shortTag, transcription: item.text,
                    speaker: item.button.map { $0.accent?.listenTitle ?? String(localized: "Listen") },
                    speakerKey: item.button.map { .reading(group: row.group, accent: $0.accent) }
                )
            }
            return Policy.Row(group: row.group, label: row.label, items: items)
        }
    }

    private func readingControl(_ accent: EnglishAccent, rows: [Policy.Row], partOfSpeech: String? = nil) -> Control {
        let label = accent.listenTitle
        guard let card = panel.model.context?.cardID,
              let row = rows.first(where: { row in
                  (partOfSpeech.map { row.hasPartOfSpeech($0) } ?? true)
                      && row.items.contains { $0.speakerKey == .reading(group: row.group, accent: accent) }
              }) else { return Control(label: label) }
        return Control(
            label: label, key: .reading(group: row.group, accent: accent),
            target: .reading(card: card, group: row.group, accent: accent.rawValue)
        )
    }

    private func controlLayout() -> SpeechSelfTestLayout? {
        guard let window = panel.windowForSpeechSelfTest, window.isVisible else { return nil }
        window.contentView?.layoutSubtreeIfNeeded()
        return frameRecorder.layout(for: panel.model.context?.cardID, in: window)
    }

    private func recordFrames(_ layout: SpeechSelfTestLayout?) {
        guard let frames = layout?.controlFrames else { return }
        editEvidence { $0.controlFrames.merge(frames) { _, latest in latest } }
    }

    @discardableResult
    private func click(_ control: Control, pictureIndex: Int = 1, precedingFrame: Frame? = nil) -> Policy.Click {
        let pictureFrame = precedingFrame ?? captureFrame()
        let layout = controlLayout()
        recordFrames(layout)
        sample()
        var click = Policy.Click(
            label: control.label, key: control.key, at: now,
            speakingBefore: speech.state.speakingID.map(Policy.Subject.init)
        )
        let events: (NSEvent, NSEvent)?
        let window = panel.windowForSpeechSelfTest
        if let point = click.locate(in: layout), let window, control.target != nil {
            events = mouseEvents(at: point, windowNumber: window.windowNumber)
            if events == nil { click.failure = "AppKit could not create both mouse events." }
        } else {
            events = nil
            if click.failure == nil { click.failure = "The expected speech target was not available." }
        }

        editEvidence { $0.clicks.append(click) }
        if let (down, up) = events, let window {
            window.sendEvent(down)
            click.mouseDownReturned = true
            editEvidence { $0.clicks[$0.clicks.count - 1] = click }
            window.sendEvent(up)
            click.mouseUpReturned = true
            editEvidence { $0.clicks[$0.clicks.count - 1] = click }
        }
        sample()
        let name = "click-\(pictureIndex)"
        let image = pictureFrame ?? (click.mouseUpReturned ? captureFrame() : nil)
        pendingPictures.append(Picture(name: name, frame: image, mark: nil))
        if let point = click.deliveredPoint {
            pendingPictures.append(Picture(name: name + "-marked", frame: image, mark: point))
        }
        return click
    }

    private func mouseEvents(at point: CGPoint, windowNumber: Int) -> (NSEvent, NSEvent)? {
        eventNumber += 1
        let timestamp = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(
            with: .leftMouseDown, location: point, modifierFlags: [], timestamp: timestamp,
            windowNumber: windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 1
        ), let up = NSEvent.mouseEvent(
            with: .leftMouseUp, location: point, modifierFlags: [], timestamp: timestamp,
            windowNumber: windowNumber, context: nil, eventNumber: eventNumber, clickCount: 1, pressure: 0
        ) else { return nil }
        return (down, up)
    }

    private func picture(_ name: String) {
        pendingPictures.append(Picture(name: name, frame: captureFrame(), mark: nil))
    }

    private func captureFrame() -> Frame? {
        guard let window = panel.windowForSpeechSelfTest, window.isVisible,
              let content = window.contentView else { return nil }
        content.layoutSubtreeIfNeeded()
        recordFrames(frameRecorder.layout(for: panel.model.context?.cardID, in: window))
        sample()
        let bounds = content.bounds
        guard !bounds.isEmpty, let bitmap = content.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        let state = observedState()
        let at = now
        content.cacheDisplay(in: bounds, to: bitmap)
        return Frame(bitmap: bitmap, state: state, at: at, windowBounds: content.convert(bounds, to: nil))
    }

    private func writePictures() {
        let step = report.steps.last
        let prefix = String(format: "step-%02d", step?.number ?? 0)
        let attempt = step?.attempts.count ?? 0
        for picture in pendingPictures {
            let name = "\(prefix)-attempt-\(attempt)-\(picture.name).png"
            let failure: String?
            if let frame = picture.frame, let png = png(of: frame, markedAt: picture.mark) {
                do {
                    try png.write(to: directory.appendingPathComponent(name), options: .atomic)
                    failure = nil
                } catch {
                    failure = "Could not write \(name): \(error)"
                }
            } else {
                failure = "Could not capture \(name)."
            }
            let entry = Policy.Snapshot(
                at: picture.frame?.at ?? now, name: picture.name, state: picture.frame?.state ?? observedState(),
                file: name, failure: failure
            )
            editEvidence { $0.snapshots.append(entry) }
        }
        pendingPictures.removeAll()
    }

    private func png(of frame: Frame, markedAt point: CGPoint?) -> Data? {
        guard let point else { return frame.bitmap.representation(using: .png, properties: [:]) }
        guard let image = frame.bitmap.cgImage,
              let context = CGContext(
                  data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bounds = frame.windowBounds
        let x = (point.x - bounds.minX) * width / bounds.width
        let y = (point.y - bounds.minY) * height / bounds.height
        let cross = CGMutablePath()
        cross.move(to: CGPoint(x: x - 10, y: y))
        cross.addLine(to: CGPoint(x: x + 10, y: y))
        cross.move(to: CGPoint(x: x, y: y - 10))
        cross.addLine(to: CGPoint(x: x, y: y + 10))
        context.addPath(cross)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(5)
        context.strokePath()
        context.addPath(cross)
        context.setStrokeColor(CGColor(red: 1, green: 0.15, blue: 0.15, alpha: 1))
        context.setLineWidth(2)
        context.strokePath()
        guard let marked = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: marked).representation(using: .png, properties: [:])
    }
}
