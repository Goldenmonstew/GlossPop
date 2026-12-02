import AVFAudio
import XCTest
@testable import GlossPop

final class SpeechUtteranceTests: XCTestCase {
    private let ipaKey = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)

    func testExpectedBehaviourIPAIsAttachedOverTheWholeString() {
        let utterance = SpeechUtteranceFactory.ipaAttributed(text: "𠮷 lead", transcription: " ˈliːd ")
        let attributed = utterance.attributedSpeechString
        XCTAssertEqual(attributed.string, "𠮷 lead")
        var effective = NSRange()
        let value = attributed.attribute(ipaKey, at: 0, longestEffectiveRange: &effective,
                                         in: NSRange(location: 0, length: attributed.length)) as? String
        XCTAssertEqual(value, "ˈliːd")
        XCTAssertEqual(effective, NSRange(location: 0, length: attributed.length))
    }

    func testEdgeCaseMissingOrBlankTranscriptionReadsThePlainText() {
        for transcription in [nil, "", "  "] as [String?] {
            let utterance = SpeechUtteranceFactory.ipaAttributed(text: "lead", transcription: transcription)
            XCTAssertEqual(utterance.speechString, "lead")
            XCTAssertNil(utterance.attributedSpeechString.attribute(ipaKey, at: 0, effectiveRange: nil))
        }
    }

    private func voice(_ language: String) -> SpeechVoice {
        SpeechVoice(identifier: "voice.\(language)", language: language, name: language, quality: .standard,
                    isSystemDefault: true, isNovelty: false, isPersonal: false)
    }

    private func ipa(of utterance: AVSpeechUtterance) -> String? {
        let attributed = utterance.attributedSpeechString
        guard attributed.length > 0 else { return nil }
        return attributed.attribute(ipaKey, at: 0, effectiveRange: nil) as? String
    }

    private func input(_ transcription: String?, accent: EnglishAccent = .british, voice language: String = "en-GB",
                       trusted: Bool = true) -> SpeechUtteranceInput {
        SpeechUtteranceInput(text: "lead", transcription: transcription, accent: accent, voice: voice(language),
                             trustsTranscriptions: trusted)
    }

    func testExpectedBehaviourTrustedVoiceGetsTheNormalisedTranscription() {
        XCTAssertEqual(ipa(of: SpeechUtteranceFactory.utterance(for: input("lɛd"))), "ˈlɛd")
        XCTAssertEqual(ipa(of: SpeechUtteranceFactory.utterance(for: input("lid", accent: .american, voice: "en-US"))), "ˈlid")
    }

    func testEdgeCaseAnythingUntrustedOrUnnormalisableReadsThePlainText() {
        let cases = [
            input("lɛd", trusted: false),
            input("lɛd", accent: .british, voice: "en-US"),   // the British voice is missing
            input("lɛd", voice: "en-AU"),
            input("ˈlɛʔ"),
            input(nil),
            input("  "),
        ]
        for c in cases {
            let utterance = SpeechUtteranceFactory.utterance(for: c)
            XCTAssertEqual(utterance.speechString, "lead")
            XCTAssertNil(ipa(of: utterance))
        }
    }

    func testExpectedBehaviourSpokenSliceTrimsAndCaps() {
        let text = " \n hello world \t"
        let slice = SpeechText.spokenSlice(of: text)
        XCTAssertEqual(slice, "hello world")
        XCTAssertEqual(SpeechText.spokenSlice(of: text, maxCharacters: 6), "hello")
        XCTAssertNil(SpeechText.spokenSlice(of: " \n "))
        XCTAssertNil(SpeechText.spokenSlice(of: ""))
        XCTAssertEqual(SpeechText.maxCharacters, RefinePrompt.maxSourceChars)
    }

    func testEdgeCaseCapCountsCharactersNotCodeUnits() {
        let text = String(repeating: "🙂", count: 10)
        XCTAssertEqual(SpeechText.spokenSlice(of: text, maxCharacters: 4)?.count, 4)
    }

    // MARK: Spans

    private func spanInput(_ text: String, _ spans: [SpeechUtteranceSpan], trusted: Bool = true,
                           accent: EnglishAccent = .british, voice language: String = "en-GB",
                           transcription: String? = nil) -> SpeechUtteranceInput {
        SpeechUtteranceInput(text: text, transcription: transcription, accent: accent, voice: voice(language),
                             trustsTranscriptions: trusted, spans: spans)
    }

    /// Every (range, value) of the IPA attribute.
    private func attributeRuns(_ utterance: AVSpeechUtterance) -> [(NSRange, String)] {
        var runs: [(NSRange, String)] = []
        let attributed = utterance.attributedSpeechString
        attributed.enumerateAttribute(ipaKey, in: NSRange(location: 0, length: attributed.length)) { value, range, _ in
            if let value = value as? String { runs.append((range, value)) }
        }
        return runs
    }

    func testExpectedBehaviourEachQualifyingSpanCarriesItsNormalisedTranscription() {
        let text = "We record the record."
        let utterance = SpeechUtteranceFactory.utterance(for: spanInput(text, [
            SpeechUtteranceSpan(range: NSRange(location: 3, length: 6), transcription: "rɪˈkɔːd"),
            SpeechUtteranceSpan(range: NSRange(location: 14, length: 6), transcription: "ˈrɛkɔːd"),
        ]))
        XCTAssertEqual(utterance.speechString, text)
        let runs = attributeRuns(utterance)
        XCTAssertEqual(runs.map(\.0), [NSRange(location: 3, length: 6), NSRange(location: 14, length: 6)])
        XCTAssertEqual(runs.map(\.1), ["rɪ.ˈkɔd", "ˈrɛ.kɔd"])
        XCTAssertTrue(SpeechUtteranceFactory.carriesTranscription(utterance))
    }

    func testEdgeCaseASpanThatDoesNotNormaliseIsReadFromTheSpelling() {
        let utterance = SpeechUtteranceFactory.utterance(for: spanInput("We record the bʌʔn.", [
            SpeechUtteranceSpan(range: NSRange(location: 3, length: 6), transcription: "rɪˈkɔːd"),
            SpeechUtteranceSpan(range: NSRange(location: 14, length: 4), transcription: "ˈbʌʔn"),
        ]))
        XCTAssertEqual(attributeRuns(utterance).map(\.0), [NSRange(location: 3, length: 6)])
    }

    func testEdgeCaseSpansNeedATrustedVoiceOfTheRequestedAccent() {
        let span = [SpeechUtteranceSpan(range: NSRange(location: 3, length: 6), transcription: "rɪˈkɔːd")]
        for input in [spanInput("We record it.", span, trusted: false),
                      spanInput("We record it.", span, voice: "en-US"),
                      spanInput("We record it.", [SpeechUtteranceSpan(range: NSRange(location: 3, length: 6), transcription: "ˈbʌʔn")])] {
            let utterance = SpeechUtteranceFactory.utterance(for: input)
            XCTAssertTrue(attributeRuns(utterance).isEmpty)
            XCTAssertFalse(SpeechUtteranceFactory.carriesTranscription(utterance))
        }
    }

    func testEdgeCaseAWholeTextTranscriptionWinsOverSpans() {
        let utterance = SpeechUtteranceFactory.utterance(for: spanInput("record", [
            SpeechUtteranceSpan(range: NSRange(location: 0, length: 6), transcription: "ˈrɛkɔːd"),
        ], transcription: "rɪˈkɔːd"))
        XCTAssertEqual(attributeRuns(utterance).map(\.1), ["rɪ.ˈkɔd"])
    }

    private func spans(_ text: String, _ pieces: [(String, String)]) -> [SpeechTranscriptionSpan] {
        pieces.map { word, ipa in SpeechTranscriptionSpan(range: text.range(of: word)!, transcription: ipa) }
    }

    func testExpectedBehaviourSpanRangesAreMappedIntoTheSpokenSlice() {
        let text = "  \n𠮷野家🙂 we record it "
        let spoken = SpeechText.spokenSlice(of: text)!
        let mapped = SpeechText.utteranceSpans(spans(text, [("record", "rɪˈkɔːd")]), spoken: spoken, in: text)
        XCTAssertEqual(mapped.count, 1)
        let spokenText = String(spoken)
        XCTAssertEqual((spokenText as NSString).substring(with: mapped[0].range), "record")
    }

    func testEdgeCaseUnusableSpansAreDropped() {
        let text = " record and record and record "
        let spoken = SpeechText.spokenSlice(of: text, maxCharacters: 20)!   // " record and record a"
        let first = text.range(of: "record")!
        let second = text.range(of: "record", range: first.upperBound..<text.endIndex)!
        let third = text.range(of: "record", options: .backwards)!
        let input = [
            SpeechTranscriptionSpan(range: first, transcription: "ˈrɛkɔːd"),
            SpeechTranscriptionSpan(range: second, transcription: "ˈrɛkɔːd"),
            SpeechTranscriptionSpan(range: second.lowerBound..<text.index(second.lowerBound, offsetBy: 3), transcription: "rɪ"),
            SpeechTranscriptionSpan(range: third, transcription: "ˈrɛkɔːd"),                // beyond the cap
            SpeechTranscriptionSpan(range: text.startIndex..<text.startIndex, transcription: "ə"),  // empty
            SpeechTranscriptionSpan(range: first, transcription: "  "),                      // blank
        ]
        let mapped = SpeechText.utteranceSpans(input, spoken: spoken, in: text)
        // The first survives (at the start of the trimmed slice); the second overlaps a shorter span,
        // so both go.
        XCTAssertEqual(mapped.map(\.range), [NSRange(location: 0, length: 6)])

        let combining = "e\u{301}cole record"
        let inside = combining.unicodeScalars.index(after: combining.startIndex)   // inside "é"
        let split = SpeechText.utteranceSpans(
            [SpeechTranscriptionSpan(range: inside..<combining.index(combining.startIndex, offsetBy: 5), transcription: "ˈkɒl")],
            spoken: combining[...], in: combining
        )
        XCTAssertTrue(split.isEmpty, "a span must start and end on character boundaries")
    }

    func testEdgeCaseOverlapsAreFoundBeyondTheNeighbouringSpan() {
        let text = "aaaaaaaaaa"
        func span(_ a: Int, _ b: Int) -> SpeechTranscriptionSpan {
            SpeechTranscriptionSpan(range: text.index(text.startIndex, offsetBy: a)..<text.index(text.startIndex, offsetBy: b),
                                    transcription: "ə")
        }
        let mapped = SpeechText.utteranceSpans([span(0, 8), span(1, 2), span(5, 6), span(9, 10)], spoken: text[...], in: text)
        XCTAssertEqual(mapped.map(\.range), [NSRange(location: 9, length: 1)])
    }
}
