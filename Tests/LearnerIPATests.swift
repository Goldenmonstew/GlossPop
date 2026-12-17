import XCTest
@testable import GlossPop

final class LearnerIPATests: XCTestCase {
    private func styled(_ british: String, _ american: String) -> [String] {
        LearnerIPA.variants([.init(accent: .british, ipa: british), .init(accent: .american, ipa: american)]).map(\.ipa)
    }

    func testBothAccentsUseLearnerNotation() {
        XCTAssertEqual(styled("hɛdʒ", "hɛdʒ"), ["hedʒ", "hedʒ"])
        XCTAssertEqual(styled("bəːd", "bərd"), ["bɜːd", "bɜːrd"])
        XCTAssertEqual(styled("prʌɪs", "praɪs"), ["praɪs", "praɪs"])
        XCTAssertEqual(styled("skwɛː", "skwɛr"), ["skweə", "skwer"])
        XCTAssertEqual(styled("ˈtiːtʃə", "ˈtitʃər"), ["ˈtiːtʃə", "ˈtiːtʃər"])
        XCTAssertEqual(styled("ˈhapi", "ˈhæpi"), ["ˈhæpi", "ˈhæpi"])
        XCTAssertEqual(styled("strʌt", "strət"), ["strʌt", "strʌt"])
        XCTAssertEqual(styled("lɒt", "lɑt"), ["lɒt", "lɑːt"])
        XCTAssertEqual(styled("ˈvɪdɪəʊ", "ˈvɪdioʊ"), ["ˈvɪdiəʊ", "ˈvɪdioʊ"])
        XCTAssertEqual(styled("əˈbaʊt", "əˈbaʊt"), ["əˈbaʊt", "əˈbaʊt"])
        XCTAssertEqual(styled("ə(v)", "ə(v)"), ["ə(v)", "ə(v)"])
    }

    func testAnAmericanFlapIsPrintedAsTheLetterItStandsFor() {
        XCTAssertEqual(styled("ˈlɛtə", "ˈlɛdər"), ["ˈletə", "ˈletər"])
        XCTAssertEqual(styled("ˈladə", "ˈlædər"), ["ˈlædə", "ˈlædər"])
    }

    func testFieldsKeepTheirAccentLabelsAndOtherTextIsUntouched() {
        XCTAssertEqual(LearnerIPA.labelled("BrE hɛdʒ, AmE hɛdʒ"), "BrE hedʒ, AmE hedʒ")
        XCTAssertEqual(LearnerIPA.labelled("BrE ˈʃɛdjuːl, ˈskɛdjuːl, AmE ˈskɛdʒəl"), "BrE ˈʃedjuːl, ˈskedjuːl, AmE ˈskedʒəl")
        XCTAssertEqual(LearnerIPA.labelled("ɡānɡà"), "ɡānɡà")
        XCTAssertEqual(LearnerIPA.labelled("pɛʁ"), "pɛʁ", "no label: it may be French")
        XCTAssertEqual(LearnerIPA.unlabelled("/ˈrɛkɔːd/"), "/ˈrekɔːd/")
        XCTAssertEqual(LearnerIPA.unlabelled("REK-ord"), "REK-ord")
    }
}

final class InflectedPronunciationTests: XCTestCase {
    private func group(_ label: String, _ british: String, _ american: String) -> PronunciationGroup {
        PronunciationGroup(label: label, variants: [.init(accent: .british, ipa: british), .init(accent: .american, ipa: american)])
    }
    private func inflected(_ term: String, _ base: String, _ groups: PronunciationGroup...) -> [String]? {
        InflectedPronunciation.variants(of: term, base: base, groups: groups)?.map(\.ipa)
    }

    func testRegularEndings() {
        let hedge = group("", "hɛdʒ", "hɛdʒ")
        XCTAssertEqual(inflected("Hedging", "hedge", hedge), ["ˈhedʒɪŋ", "ˈhedʒɪŋ"])
        XCTAssertEqual(inflected("hedges", "hedge", hedge), ["ˈhedʒɪz", "ˈhedʒɪz"])
        XCTAssertEqual(inflected("hedged", "hedge", hedge), ["hedʒd", "hedʒd"])
        XCTAssertEqual(inflected("stopped", "stop", group("", "stɒp", "stɑp")), ["stɒpt", "stɑːpt"])
        XCTAssertEqual(inflected("waited", "wait", group("", "weɪt", "weɪt")), ["ˈweɪtɪd", "ˈweɪtɪd"])
        XCTAssertEqual(inflected("dogs", "dog", group("", "dɒɡ", "dɔɡ")), ["dɒɡz", "dɔːɡz"])
        XCTAssertEqual(inflected("bigger", "big", group("", "bɪɡ", "bɪɡ")), ["ˈbɪɡə", "ˈbɪɡər"])
    }

    func testBritishEnglishSaysAFinalRBeforeAVowel() {
        XCTAssertEqual(inflected("sharing", "share", group("", "ʃɛː", "ʃɛr")), ["ˈʃeərɪŋ", "ˈʃerɪŋ"])
    }

    func testThePartOfSpeechChoosesTheReading() {
        let noun = group("noun", "ˈrɛkɔːd", "ˈrɛkərd"), verb = group("verb", "rɪˈkɔːd", "rəˈkɔrd")
        XCTAssertEqual(inflected("recording", "record", noun, verb), ["rɪˈkɔːdɪŋ", "rəˈkɔːrdɪŋ"])
        XCTAssertNil(inflected("records", "record", noun, verb), "noun or verb cannot be told")
    }

    func testIrregularOrUncertainFormsGiveNothing() {
        XCTAssertNil(inflected("went", "go", group("", "ɡəʊ", "ɡoʊ")))
        XCTAssertNil(inflected("says", "say", group("", "seɪ", "seɪ")))
        XCTAssertNil(inflected("longer", "long", group("", "lɒŋ", "lɔŋ")))
        XCTAssertNil(inflected("leaves", "leaf", group("", "liːf", "lif")))
        XCTAssertNil(inflected("hedging", "hedge"))
    }

    func testTheCardPrintsItWhileTheButtonsReadTheSpelling() {
        let variants = [PronunciationVariant(accent: .british, ipa: "ˈhedʒɪŋ"), .init(accent: .american, ipa: "ˈhedʒɪŋ")]
        let rows = HeadwordReadings.rows(language: "en", groups: [], printed: "", inflection: variants, hasVoice: true)
        XCTAssertEqual(rows.first?.items.map(\.text), ["/ˈhedʒɪŋ/", "/ˈhedʒɪŋ/"])
        XCTAssertEqual(rows.first?.items.map(\.tag), [.british, .american])
        let request = HeadwordReadings.request(
            cardID: UUID(), headword: "hedging", language: "en", groups: [], group: 0, button: ReadingButton(accent: .british)
        )
        XCTAssertNil(request.transcription)
        XCTAssertEqual(request.text, "hedging")
    }
}
