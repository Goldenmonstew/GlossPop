import AVFAudio
import Foundation

/// Utterance rates for the rate presets, relative to the system default rate.
enum SpeechRate {
    static let normalMultiplier: Float = 1.0
    /// Slow enough to follow syllables without dragging individual sounds.
    static let slowMultiplier: Float = 0.7

    static func multiplier(for preset: SpeechRatePreset) -> Float {
        switch preset {
        case .normal: return normalMultiplier
        case .slow: return slowMultiplier
        }
    }

    /// The `AVSpeechUtterance.rate` for `preset`, kept inside the range the synthesiser accepts.
    static func utteranceRate(for preset: SpeechRatePreset) -> Float {
        let rate = AVSpeechUtteranceDefaultSpeechRate * multiplier(for: preset)
        return min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }
}

/// What an utterance is built from.
struct SpeechUtteranceInput {
    /// The text to speak, already trimmed and capped.
    var text: String
    /// Dictionary transcription in `accent`'s notation; nil or blank reads the text.
    var transcription: String?
    /// The accent the request asked for.
    var accent: EnglishAccent
    /// The voice that will speak.
    var voice: SpeechVoice
    /// Whether that voice passed its IPA calibration.
    var trustsTranscriptions: Bool
    /// Parts of `text` with their own transcriptions; used only when `transcription` is nil or blank.
    var spans: [SpeechUtteranceSpan] = []
}

/// A transcription on part of the spoken text.
struct SpeechUtteranceSpan: Equatable, Sendable {
    /// UTF-16 range in the spoken text.
    var range: NSRange
    /// In the notation of the request's accent.
    var transcription: String
}

/// Builds the utterance for one request. One small pure step, so another strategy replaces it without
/// touching the controller.
typealias SpeechUtteranceBuilder = @MainActor (SpeechUtteranceInput) -> AVSpeechUtterance

enum SpeechUtteranceFactory {
    /// The text pronounced from its transcription when the voice can be trusted with it: the voice passed
    /// calibration, speaks the accent the transcription is written for, and the transcription
    /// normalises for that accent. Anything else reads the plain text, so the voice's own lexicon decides.
    /// Spans follow the same rule one by one: each that normalises carries its transcription, the
    /// others are read from the spelling.
    static func utterance(for input: SpeechUtteranceInput) -> AVSpeechUtterance {
        let trusted = input.trustsTranscriptions && IPACalibration.accent(of: input.voice) == input.accent
        if let transcription = input.transcription,
           !transcription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard trusted, let ipa = IPANormaliser.normalise(transcription, for: input.accent) else {
                return AVSpeechUtterance(string: input.text)
            }
            return ipaAttributed(text: input.text, transcription: ipa)
        }
        guard trusted else { return AVSpeechUtterance(string: input.text) }
        let spans = input.spans.compactMap { span in
            IPANormaliser.normalise(span.transcription, for: input.accent).map {
                SpeechUtteranceSpan(range: span.range, transcription: $0)
            }
        }
        return attributed(text: input.text, spans: spans)
    }

    /// `text` with each span's transcription on its range; plain when there is none. Ranges must lie
    /// inside `text` and not overlap.
    static func attributed(text: String, spans: [SpeechUtteranceSpan]) -> AVSpeechUtterance {
        let length = (text as NSString).length
        let valid = spans.filter { $0.range.location >= 0 && $0.range.length > 0 && NSMaxRange($0.range) <= length }
        guard !valid.isEmpty else { return AVSpeechUtterance(string: text) }
        let attributed = NSMutableAttributedString(string: text)
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        for span in valid { attributed.addAttribute(key, value: span.transcription, range: span.range) }
        return AVSpeechUtterance(attributedString: attributed)
    }

    /// Whether `utterance` is pronounced from a transcription.
    static func carriesTranscription(_ utterance: AVSpeechUtterance) -> Bool {
        let attributed = utterance.attributedSpeechString
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        var found = false
        attributed.enumerateAttribute(key, in: NSRange(location: 0, length: attributed.length)) { value, _, stop in
            if value != nil { found = true; stop.pointee = true }
        }
        return found
    }

    /// Plain text, or text carrying an IPA transcription over the whole string so the synthesiser
    /// pronounces it as transcribed. A blank transcription is ignored.
    static func ipaAttributed(text: String, transcription: String?) -> AVSpeechUtterance {
        let ipa = transcription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !ipa.isEmpty, !text.isEmpty else { return AVSpeechUtterance(string: text) }
        let attributed = NSMutableAttributedString(string: text)
        attributed.addAttribute(
            NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute),
            value: ipa,
            range: NSRange(location: 0, length: attributed.length)
        )
        return AVSpeechUtterance(attributedString: attributed)
    }
}

/// Input hygiene and range mapping between the request text and what is actually spoken.
enum SpeechText {
    /// Same bound as the model input, so a whole-page selection is not read out for minutes.
    static let maxCharacters = RefinePrompt.maxSourceChars

    /// The part of `text` to speak: trimmed and capped at `maxCharacters` characters. A slice of `text`,
    /// so its indices are valid in `text`. nil when nothing is left.
    static func spokenSlice(of text: String, maxCharacters: Int = SpeechText.maxCharacters) -> Substring? {
        guard maxCharacters > 0 else { return nil }
        let isBlank: (Character) -> Bool = { $0.isWhitespace || $0.isNewline }
        guard let first = text.firstIndex(where: { !isBlank($0) }),
              let last = text.lastIndex(where: { !isBlank($0) }) else { return nil }
        let trimmed = text[first...last]
        let capped = trimmed.prefix(maxCharacters)
        // Capping can end the slice on whitespace; trim that too so the utterance does not end in a pause.
        guard let end = capped.lastIndex(where: { !isBlank($0) }) else { return nil }
        return capped[...end]
    }

    /// The spans that lie inside `spoken` (a slice of `text`), as UTF-16 ranges relative to it. Spans
    /// that are empty, reach outside the spoken part, do not start and end on character boundaries of
    /// `text`, carry a blank transcription, or overlap another span are dropped.
    static func utteranceSpans(
        _ spans: [SpeechTranscriptionSpan],
        spoken: Substring,
        in text: String
    ) -> [SpeechUtteranceSpan] {
        let candidates = spans.filter { span in
            let r = span.range
            return !r.isEmpty
                && r.lowerBound >= spoken.startIndex && r.upperBound <= spoken.endIndex
                && String.Index(r.lowerBound, within: text) != nil
                && String.Index(r.upperBound, within: text) != nil
                && !span.transcription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        var overlapping = Set<Int>()
        var furthest: Int?   // the candidate so far that reaches furthest
        for i in candidates.indices {
            if let f = furthest, candidates[i].range.lowerBound < candidates[f].range.upperBound {
                overlapping.insert(i)
                overlapping.insert(f)
            }
            if furthest.map({ candidates[i].range.upperBound > candidates[$0].range.upperBound }) ?? true { furthest = i }
        }
        let utf16 = text.utf16
        let base = utf16.distance(from: utf16.startIndex, to: spoken.startIndex)
        return candidates.indices.filter { !overlapping.contains($0) }.map { i in
            let r = candidates[i].range
            let location = utf16.distance(from: utf16.startIndex, to: r.lowerBound) - base
            let length = utf16.distance(from: r.lowerBound, to: r.upperBound)
            return SpeechUtteranceSpan(range: NSRange(location: location, length: length),
                                       transcription: candidates[i].transcription)
        }
    }

    /// Maps a range reported by the synthesiser (UTF-16, relative to the spoken string) to whole
    /// characters of `text`. `spoken` must be a slice of `text`. nil for an empty, `NSNotFound` or
    /// out-of-bounds range.
    static func range(
        of reported: NSRange,
        spoken: Substring,
        in text: String
    ) -> Range<String.Index>? {
        guard reported.location != NSNotFound, reported.location >= 0, reported.length > 0 else { return nil }
        let utf16 = text.utf16
        let base = utf16.distance(from: utf16.startIndex, to: spoken.startIndex)
        let spokenLength = spoken.utf16.count
        guard reported.location < spokenLength else { return nil }
        let length = min(reported.length, spokenLength - reported.location)
        let absolute = NSRange(location: base + reported.location, length: length)
        // Widen to whole composed characters so a range splitting a surrogate pair or a combining
        // sequence still maps to valid indices.
        let widened = (text as NSString).rangeOfComposedCharacterSequences(for: absolute)
        guard let mapped = Range(widened, in: text) else { return nil }
        let lower = max(mapped.lowerBound, spoken.startIndex)
        let upper = min(mapped.upperBound, spoken.endIndex)
        return lower < upper ? lower..<upper : nil
    }
}
