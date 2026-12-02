import XCTest
@testable import GlossPop

/// Transcription fields of the kinds the bundled dictionaries print (pronunciation fields only).
private enum Fields {
    static let british = [
        "bas", "baʊ", "beɪs", "biːt", "blak", "bled", "bliːd", "bluː", "bləʊ", "breɪk", "briːd", "brɪdʒ", "bɔɪ",
        "bɔːl", "bəʊ", "bəˈnɑːnə", "bəːd", "bɛd", "bɛnd", "bɛː", "bɪld", "bɪˈɡɒt", "bɪˈɡɒtn", "bɪˈɡɛt", "bʊk",
        "bʌɪt", "deɪ", "diːl", "driːm", "drɔː", "drʌɪv", "duː", "dɒɡ", "dɔː", "dəʊ", "dəʊv", "dɛsk", "dɪˈkriːs",
        "dɪˈzəːt", "dʌv", "dʌz", "dʌɪ", "dʌɪv", "dʒʌdʒ", "dʒʌmp", "fiːd", "fiːl", "fliː", "flʌɪ", "friːz", "frɛnd",
        "fuːd", "fəʊn", "fəˈbɪd", "fəˈɡɪv", "fɪ(f)θ", "fɪʃ", "fʊt", "hand", "hjuː", "hjuːn", "hɑːt", "hɒt", "hɔːs",
        "həʊm", "hɛd", "hɛː", "hɜːd", "hɪt", "hɪə", "hʌɪd", "iːt", "juːs", "juːst", "juːz", "jɪə", "kat", "kiːp",
        "klaʊd", "kliːv", "klɒk", "kləʊs", "kləʊz", "kləʊðz", "kriːp", "krɪsp", "kɑː", "kəmˈpjuːtə", "kənˈdʌkt",
        "kənˈtrakt", "kənˈtɛnt", "kɛː", "kʌp", "leɪ", "liːd", "liːf", "liːn", "liːp", "liːv", "liːvz", "luːs",
        "luːz", "lɛd", "lɛnd", "lɪv", "lʌv", "lʌɪ", "lʌɪt", "lʌɪv", "man", "maʊs", "miːn", "miːt", "muːn", "mɔː",
        "məʊ", "mʌn(t)θ", "mʌɪˈnjuːt", "naʊ", "niːl", "nɔɪz", "nəʊ", "nəːs", "nɪə", "nʌɪf", "nʌɪt", "peɪ", "pjʊə",
        "pleɪ", "pliːd", "prə(ʊ)ˈɡrɛs", "prəˈdjuːs", "prəˈdʒɛkt", "prəˈtɛst", "prɪˈzɛnt", "pəˈmɪt", "pəˈteɪtəʊ",
        "pʊt", "raʊ", "red", "reɪn", "riːd", "rəʊ", "rəʊd", "rɛd", "rɛnd", "rɪˈbɛl", "rɪˈfjuːz", "rɪˈkɔːd", "rʌɪd",
        "rʌɪt", "rʌɪz", "saʊ", "seɪ", "siː", "skuːl", "sleɪ", "sliːp", "slɪd", "slʌɪd", "smʌɪt", "snəʊ", "spiːd",
        "spiːk", "splaʃ", "sprɪŋ", "spɛnd", "stiːl", "striːt", "struː", "struːn", "strɒŋ", "strɪŋ", "strʌɪd",
        "strʌɪv", "stɑːt", "swiːp", "swɛː", "sɔː", "səbˈdʒɛkt", "səʊ", "səˈspɛkt", "sɛnd", "sɪt", "teɪk", "triː",
        "trɛd", "tuːθ", "twɛlv", "tɔː", "tɔːn", "tɛː", "tɪə", "tʃuːz", "tʃɛː", "tʃʌɪld", "tʊə", "tʌɪm", "vɔɪs",
        "waʊnd", "weɪk", "wiːp", "wiːv", "wuːnd", "wəːk", "wəːld", "wɛː", "wɪnd", "wʌɪf", "wʌɪnd", "ɑːsk", "ɒks",
        "ɔːˈɡʌst", "əbˈdʒɛkt", "əˈbaʊt", "ɛkˈspɔːt", "ɛnˈtrɑːn(t)s", "ɡlɑːs", "ɡriːn", "ɡrəʊ", "ɡuːs", "ɡəʊ",
        "ɡəːl", "ɡɛt", "ɡɪld", "ɡɪv", "ɡʊd", "ɪmˈpɔːt", "ɪnˈkriːs", "ɪnˈsʌlt", "ɪnˈtrɑːn(t)s", "ɪnˈvalɪd", "ʃeɪk",
        "ʃiːp", "ʃuː", "ʃuːt", "ʃəʊ", "ʃɪp", "ʃʌɪn", "ʌmˈbrɛlə", "ˈapl", "ˈbjuːtɪf(ʊ)l", "ˈbɒtl", "ˈbʌtn", "ˈbʌtə",
        "ˈdiːkriːs", "ˈdɛzət", "ˈfam(ɪ)li", "ˈfɑːðə", "ˈjɛləʊ", "ˈkwɛstʃ(ə)n", "ˈkɒfi", "ˈkɒndʌkt", "ˈkɒntrakt",
        "ˈkɒntɛnt", "ˈkɪtʃ(ɪ)n", "ˈlɪtl", "ˈmaʊntɪn", "ˈmjuːzɪk", "ˈməʊpɛd", "ˈmɛʒə", "ˈmɪnɪt", "ˈmʌni", "ˈmʌðə",
        "ˈnʌmbə", "ˈpiːpl", "ˈprɒdjuːs", "ˈprɒdʒɛkt", "ˈprəʊtɛst", "ˈprəʊɡrɛs", "ˈprɛznt", "ˈpɒlɪʃ", "ˈpəːmɪt",
        "ˈpəːsn", "ˈpɪktʃə", "ˈrɛbl", "ˈrɛfjuːs", "ˈrɛkɔːd", "ˈrɪvə", "ˈrɪð(ə)m", "ˈstrɪvn", "ˈsuːə", "ˈsəʊfə",
        "ˈsʌbdʒɛkt", "ˈsʌbdʒɪkt", "ˈsʌspɛkt", "ˈteɪbl", "ˈtravl", "ˈtʃɒk(ə)lət", "ˈvɪʒn", "ˈwɔːtə", "ˈwɪmɪn",
        "ˈwɪndəʊ", "ˈwʊmən", "ˈɑːn(t)sə", "ˈɒbdʒɛkt", "ˈɒbdʒɪkt", "ˈɒrɪn(d)ʒ", "ˈɛkspɔːt", "ˈɛlɪf(ə)nt",
        "ˈɛntrən(t)s", "ˈɡɑːdn", "ˈɪmpɔːt", "ˈɪnkriːs", "ˈɪnsʌlt", "ˈɪnvəlɪd", "ˈθrɪvn", "θaŋk", "θiːf", "θrəʊ",
        "θrʌɪv", "θɔːt", "θɪŋk",
    ]
    static let american = [
        "baɪt", "baʊ", "beɪs", "bit", "blid", "bloʊ", "blu", "blæk", "boʊ", "breɪk", "brid", "brɪdʒ", "bæs", "bɔl",
        "bɔɪ", "bərd", "bəˈnænə", "bəˈɡɛt", "bɛd", "bɛnd", "bɛr", "bɪld", "bʊk", "daɪ", "daɪv", "deɪ", "dil",
        "doʊ", "doʊv", "draɪv", "drim", "drɔ", "du", "dɔr", "dɔɡ", "dəv", "dəz", "dəˈkris", "dəˈzərt", "dɛsk",
        "dʒədʒ", "dʒəmp", "fid", "fil", "flaɪ", "fli", "foʊn", "friz", "frɛnd", "fud", "fərˈbɪd", "fərˈɡɪv",
        "fɪ(f)θ", "fɪʃ", "fʊt", "haɪd", "hju", "hoʊm", "hænd", "hɑrt", "hɑt", "hɔrs", "hɛd", "hɛr", "hɪr", "hɪt",
        "it", "jus", "juz", "jɪr", "kip", "klaʊd", "kliv", "kloʊ(ð)z", "kloʊs", "kloʊz", "klɑk", "krip", "krɪsp",
        "kæt", "kɑr", "kəmˈpjudər", "kənˈdək(t)", "kənˈtræk(t)", "kənˈtɛnt", "kəp", "kɛr", "laɪ", "laɪt", "laɪv",
        "leɪ", "lid", "lif", "lin", "lip", "liv", "lus", "luz", "ləv", "lɛd", "lɛnd", "lɪv", "maɪˈnut", "maʊs",
        "min", "mit", "moʊ", "mun", "mæn", "mɔr", "mən(t)θ", "naɪf", "naɪt", "naʊ", "nil", "noʊ", "nɔɪz", "nərs",
        "nɪr", "peɪ", "pjʊr", "pleɪ", "plid", "priˈzɛnt", "prəˈdus", "prəˈdʒɛk(t)", "prəˈtɛst", "prəˈɡrɛs",
        "pərˈmɪt", "pəˈteɪdoʊ", "pʊt", "raɪd", "raɪt", "raɪz", "raʊ", "reɪn", "rid", "roʊ", "roʊd", "rəˈbɛl",
        "rəˈfjuz", "rəˈkɔrd", "rɛd", "rɛnd", "saʊ", "seɪ", "si", "skul", "slaɪd", "sleɪ", "slip", "smaɪt", "snoʊ",
        "soʊ", "spid", "spik", "splæʃ", "sprɪŋ", "spɛnd", "stil", "straɪd", "straɪv", "strit", "stru", "strɔŋ",
        "strɪŋ", "stɑrt", "swip", "swɛr", "sɔ", "səbˈdʒɛk(t)", "səˈspɛk(t)", "sɛnd", "sɪt", "taɪm", "teɪk", "tri",
        "trɛd", "tuθ", "twɛlv", "tɛr", "tɪr", "tʃaɪld", "tʃuz", "tʃɛr", "tʊr", "vɔɪs", "waɪf", "waɪnd", "waʊnd",
        "weɪk", "wip", "wiv", "wund", "wərk", "wərld", "wɛr", "wɪnd", "æsk", "ɑks", "ɔˈɡəst", "əbˈdʒɛk(t)",
        "əˈbaʊt", "ɛnˈtræn(t)s", "ɡlæs", "ɡoʊ", "ɡrin", "ɡroʊ", "ɡus", "ɡərl", "ɡɛt", "ɡɪld", "ɡɪv", "ɡʊd",
        "ɪmˈpɔrt", "ɪnˈkris", "ɪnˈsəlt", "ɪnˈtræn(t)s", "ɪnˈvæləd", "ʃaɪn", "ʃeɪk", "ʃip", "ʃoʊ", "ʃu", "ʃut",
        "ʃɪp", "ˈbjudəfəl", "ˈbɑd(ə)l", "ˈbədər", "ˈbətn", "ˈdiˌkris", "ˈdɛzərt", "ˈfæm(ə)li", "ˈfɑðər", "ˈjɛloʊ",
        "ˈkwɛstʃ(ə)n", "ˈkɑntɛnt", "ˈkɑnˌdək(t)", "ˈkɑnˌtræk(t)", "ˈkɔfi", "ˈkɪtʃ(ə)n", "ˈlɪd(ə)l", "ˈmaʊnt(ə)n",
        "ˈmjuzɪk", "ˈmoʊˌpɛd", "ˈməni", "ˈməðər", "ˈmɛʒər", "ˈmɪnət", "ˈnəmbər", "ˈpip(ə)l", "ˈproʊˌdus",
        "ˈproʊˌtɛst", "ˈprɑɡrəs", "ˈprɑˌdus", "ˈprɑˌdʒɛk(t)", "ˈprɛznt", "ˈpɑlɪʃ", "ˈpərmɪt", "ˈpərs(ə)n",
        "ˈpɪk(t)ʃər", "ˈrɛb(ə)l", "ˈrɛkərd", "ˈrɛˌfjuz", "ˈrɪvər", "ˈrɪðəm", "ˈsoʊfə", "ˈsuər", "ˈsəbdʒək(t)",
        "ˈsəbdʒɛk(t)", "ˈsəsˌpɛk(t)", "ˈteɪb(ə)l", "ˈtræv(ə)l", "ˈtʃɑk(ə)lət", "ˈvɪʒən", "ˈwɔdər", "ˈwɪndoʊ",
        "ˈwʊmən", "ˈæn(t)sər", "ˈæp(ə)l", "ˈɑbdʒək(t)", "ˈɑbˌdʒɛkt", "ˈɔr(ə)ndʒ", "ˈɛkˌspɔrt", "ˈɛləfənt",
        "ˈɛntrən(t)s", "ˈɡɑrdən", "ˈɪmˌpɔrt", "ˈɪnvələd", "ˈɪnˌkris", "ˈɪnˌsəlt", "ˌəmˈbrɛlə", "θif", "θraɪv",
        "θroʊ", "θæŋk", "θɔt", "θɪŋk",
    ]

}

/// Expected forms are the ones the system voices render like their own pronunciation of the word.
final class IPANormaliserTests: XCTestCase {
    private func uk(_ ipa: String) -> String? { IPANormaliser.normalise(ipa, for: .british) }
    private func us(_ ipa: String) -> String? { IPANormaliser.normalise(ipa, for: .american) }

    // MARK: British vowels

    func testExpectedBehaviourOxfordBritishVowelsAreRewritten() {
        XCTAssertEqual(uk("kat"), "ˈkæt")            // TRAP printed "a"; the voice reads "a" as PALM
        XCTAssertEqual(uk("naʊ"), "ˈnaʊ")             // but not inside a diphthong
        XCTAssertEqual(uk("tʌɪm"), "ˈtaɪm")
        XCTAssertEqual(uk("hɛː"), "ˈhɛə")
        XCTAssertEqual(uk("bəːd"), "ˈbɜd")
        XCTAssertEqual(uk("həʊm"), "ˈhoʊm")
    }

    func testExpectedBehaviourLengthMarksAreDropped() {
        XCTAssertEqual(uk("siː"), "ˈsi")
        XCTAssertEqual(uk("ˈfɑːðə"), "ˈfɑ.ðə")
        XCTAssertEqual(uk("θɔːt"), "ˈθɔt")
    }

    func testExpectedBehaviourInflectionNotesWriteDressAsE() {
        XCTAssertEqual(uk("red"), "ˈrɛd")
        XCTAssertEqual(uk("bled"), "ˈblɛd")
        XCTAssertEqual(uk("seɪ"), "ˈseɪ")
        XCTAssertEqual(uk("ʃeə"), "ˈʃɛə")
    }

    // MARK: Stress and syllables

    func testExpectedBehaviourMonosyllablesGetAPrimaryStress() {
        XCTAssertEqual(us("kæt"), "ˈkæt")
        XCTAssertEqual(uk("ˈkæt"), "ˈkæt")
    }

    func testExpectedBehaviourSyllablesAreSeparatedByDots() {
        XCTAssertEqual(uk("ˈmʌni"), "ˈmʌ.ni")
        XCTAssertEqual(uk("ˈwɪndəʊ"), "ˈwɪn.doʊ")
        XCTAssertEqual(uk("kəmˈpjuːtə"), "kəm.ˈpju.tə")
        XCTAssertEqual(uk("ˈkwɛstʃ(ə)n"), "ˈkwɛs.tʃən")
        XCTAssertEqual(uk("ˈmjuːzɪk"), "ˈmju.zɪk")
    }

    func testExpectedBehaviourTheBoundaryGoesBeforeAStressMark() {
        XCTAssertEqual(uk("əˈbaʊt"), "ə.ˈbaʊt")
        XCTAssertEqual(us("ˌəmˈbrɛlə"), "ˌəm.ˈbrɛ.lə")
        XCTAssertEqual(uk("ˈmʌ.ni"), "ˈmʌ.ni")
    }

    func testExpectedBehaviourSyllabicConsonantsGetASchwa() {
        XCTAssertEqual(uk("ˈlɪtl"), "ˈlɪ.təl")
        XCTAssertEqual(uk("ˈbʌtn"), "ˈbʌ.tən")
        XCTAssertEqual(uk("ˈeɪnʃnt"), "ˈeɪn.ʃənt")
        XCTAssertEqual(uk("ˈfɪlm"), "ˈfɪlm")
    }

    func testExpectedBehaviourOptionalSoundsAreKept() {
        XCTAssertEqual(uk("ˈkɪtʃ(ɪ)n"), "ˈkɪ.tʃɪn")
        XCTAssertEqual(us("ˈlɪd(ə)l"), "ˈlɪ.dəl")
        XCTAssertEqual(uk("prə(ʊ)ˈɡrɛs"), "proʊ.ˈɡrɛs")
    }

    /// Maximal onsets do not know morpheme boundaries; the voice's own form is ˈtʃɛk.lɪst.
    func testEdgeCaseCompoundsAreSplitByOnsetNotByMorpheme() {
        XCTAssertEqual(uk("ˈtʃɛklɪst"), "ˈtʃɛ.klɪst")
    }

    // MARK: American vowels

    func testExpectedBehaviourAmericanStressedSchwaIsStrut() {
        XCTAssertEqual(us("kəp"), "ˈkʌp")
        XCTAssertEqual(us("ˈməðər"), "ˈmʌ.ðər")
        XCTAssertEqual(us("bərd"), "ˈbərd")
        XCTAssertEqual(us("əˈbaʊt"), "ə.ˈbaʊt")
    }

    func testExpectedBehaviourAmericanNearIsIR() {
        XCTAssertEqual(us("nɪr"), "ˈnir")
        XCTAssertEqual(us("ˈmɪrər"), "ˈmɪ.rər")
    }

    // MARK: Inventory

    func testEdgeCaseSymbolsTheVoicesDropAreRefused() {
        for ipa in ["ˈbʌʔn", "ˈhɨd", "ˈlɒx", "ˈtaɪm ˈaʊt", "ˈwɛl-ɪn", "", "  "] {
            XCTAssertNil(uk(ipa), ipa)
            XCTAssertNil(us(ipa), ipa)
        }
        XCTAssertNil(us("hɒt"), "the American voice drops ɒ")
        XCTAssertNil(uk("ˈbʌɾər"), "the British voice drops ɾ")
    }

    func testExpectedBehaviourEquivalentSpellingsAreFolded() {
        XCTAssertEqual(uk("ɡɹiːn"), "ˈɡrin")
        XCTAssertEqual(uk("griːn"), "ˈɡrin")
        XCTAssertEqual(uk("t͡ʃɪps"), "ˈtʃɪps")
        XCTAssertEqual(us("ˈfɑðɚ"), "ˈfɑ.ðər")
    }

    /// The en-US voice reads "ˈjus" as /juːz/, the verb. Measured on that voice: "ˈjuss" ends in a
    /// 0.24 s fricative (its final /z/ lasts at most 0.10 s, its other final /s/ sounds 0.10–0.13 s)
    /// with the onset and vowel of its own "use"; so the noun is written that way. The verb's form is
    /// still refused, since the spelling reads as /juːz/ anyway.
    func testEdgeCaseAmericanNounUseIsWrittenSoTheVoiceEndsItWithS() {
        XCTAssertEqual(us("jus"), "ˈjuss")
        XCTAssertEqual(us("ˈjuss"), "ˈjuss")
        XCTAssertNil(us("juz"))
        XCTAssertEqual(uk("juːs"), "ˈjus")
        XCTAssertEqual(uk("juːz"), "ˈjuz")
        XCTAssertEqual(us("ˈjuzd"), "ˈjuzd")
        XCTAssertEqual(us("ə.ˈbjus"), "ə.ˈbjus", "only the bare syllable collides")
    }

    // MARK: Accent conversion

    func testExpectedBehaviourSameNotationIsOnlyCleaned() {
        XCTAssertEqual(IPANormaliser.convert(" ˈrɛkɔːd ", from: .british, to: .british), "ˈrɛkɔːd")
        XCTAssertEqual(IPANormaliser.convert("rəˈkɔrd", from: .american, to: .american), "rəˈkɔrd")
        XCTAssertEqual(IPANormaliser.convert("red", from: nil, to: .british), "red")
        XCTAssertNil(IPANormaliser.convert("ˈbʌʔn", from: .british, to: .british))
    }

    func testExpectedBehaviourBritishNotationConvertsForTheAmericanVoice() {
        XCTAssertEqual(IPANormaliser.convert("red", from: nil, to: .american), "rɛd")
        XCTAssertEqual(IPANormaliser.convert("hɜːd", from: nil, to: .american), "hərd")
        XCTAssertEqual(IPANormaliser.convert("bɪˈɡɒt", from: nil, to: .american), "bɪˈɡɑt")
        XCTAssertEqual(IPANormaliser.convert("bɪəd", from: .british, to: .american), "bird")
        XCTAssertNil(IPANormaliser.convert("tɪə", from: .british, to: .american), "final ə: tear or idea")
        XCTAssertEqual(IPANormaliser.convert("lʌɪv", from: nil, to: .american), "laɪv")
    }

    func testEdgeCaseBritishVowelsWithAnUnknownAmericanRAreNotConverted() {
        XCTAssertNil(IPANormaliser.convert("rɪˈkɔːd", from: nil, to: .american))   // door or thought
        XCTAssertNil(IPANormaliser.convert("kɑː", from: nil, to: .american))       // car or father
        XCTAssertNil(IPANormaliser.convert("ˈsəʊfə", from: nil, to: .american))    // sofa or butter
        XCTAssertNil(IPANormaliser.convert("ˈbʌt(ə)", from: nil, to: .american))  // the schwa is still spoken last
    }

    func testExpectedBehaviourAmericanNotationConvertsForTheBritishVoice() {
        XCTAssertEqual(IPANormaliser.convert("ˈprɛznt", from: .american, to: .british), "ˈprɛznt")
        XCTAssertEqual(IPANormaliser.convert("ˈpərmɪt", from: .american, to: .british), "ˈpɜmɪt")
        XCTAssertEqual(IPANormaliser.convert("ˈsəbdʒɛk(t)", from: .american, to: .british), "ˈsʌbdʒɛk(t)")
        XCTAssertEqual(IPANormaliser.convert("nɪr", from: .american, to: .british), "nɪə")
    }

    func testEdgeCaseAmericanVowelsWithSeveralBritishCounterpartsAreNotConverted() {
        XCTAssertNil(IPANormaliser.convert("hɑt", from: .american, to: .british))    // LOT or PALM
        XCTAssertNil(IPANormaliser.convert("æsk", from: .american, to: .british))    // TRAP or BATH
        XCTAssertNil(IPANormaliser.convert("ˈæn(t)sər", from: .american, to: .british))
        XCTAssertEqual(IPANormaliser.convert("kɑr", from: .american, to: .british), "kɑr")
        XCTAssertNil(IPANormaliser.convert("ˈsɑri", from: .american, to: .british))
    }

    func testExpectedBehaviourConvertedFormsNormalise() {
        let american = IPANormaliser.convert("ˈpərmɪt", from: .american, to: .british)
        XCTAssertEqual(american.flatMap { uk($0) }, "ˈpɜ.mɪt")
        let british = IPANormaliser.convert("ˈstrɪvn", from: nil, to: .american)
        XCTAssertEqual(british.flatMap { us($0) }, "ˈstrɪ.vən")
    }

    // MARK: Robustness

    func testExpectedBehaviourNormalisingTwiceChangesNothing() {
        for (accent, fields) in [(EnglishAccent.british, Fields.british), (.american, Fields.american)] {
            var normalised = 0
            for field in fields {
                guard let once = IPANormaliser.normalise(field, for: accent) else { continue }
                normalised += 1
                XCTAssertEqual(IPANormaliser.normalise(once, for: accent), once, "\(accent) \(field)")
            }
            XCTAssertGreaterThan(normalised, fields.count * 9 / 10)
        }
        XCTAssertEqual(us("ˈhəri"), "ˈhə.ri")
        XCTAssertEqual(us("ˈhə.ri"), "ˈhə.ri")
        XCTAssertEqual(us("ˈrɪːr"), "ˈrir")
        XCTAssertEqual(uk("tʌːɪm"), "ˈtaɪm")
        XCTAssertEqual(uk("ˈtaɪm"), "ˈtaɪm")
        XCTAssertEqual(us("ˈbəːrd"), "ˈbərd")

        // Variants built from the fields: length marks on every vowel, and lengths at the bound, where
        // inserted dots and schwas could push a result past it.
        for (accent, fields) in [(EnglishAccent.british, Fields.british), (.american, Fields.american)] {
            for field in fields {
                let lengthened = field.replacingOccurrences(of: "ɪ", with: "ɪː").replacingOccurrences(of: "ə", with: "əː")
                    .replacingOccurrences(of: "ʌ", with: "ʌː")
                let padded = String(repeating: field, count: max(1, IPANormaliser.maxScalars / max(field.unicodeScalars.count, 1)))
                for variant in [lengthened, padded, String(padded.unicodeScalars.prefix(IPANormaliser.maxScalars).map(Character.init))] {
                    guard let once = IPANormaliser.normalise(variant, for: accent) else { continue }
                    XCTAssertLessThanOrEqual(once.unicodeScalars.count, IPANormaliser.maxScalars, variant)
                    XCTAssertEqual(IPANormaliser.normalise(once, for: accent), once, "\(accent) \(variant)")
                }
            }
        }
    }

    func testEdgeCaseMarksWithoutSoundsAreRefused() {
        for ipa in ["()", "ˈ", "ˈ.ˌ", "(ː)", "\u{0329}", "ˈ\u{0329}"] {
            XCTAssertNil(uk(ipa), ipa)
            XCTAssertNil(us(ipa), ipa)
            XCTAssertNil(IPANormaliser.convert(ipa, from: nil, to: .american), ipa)
        }
    }

    func testEdgeCaseOverlongInputIsRefusedAndLongClustersStayCheap() {
        let long = String(repeating: "ˈkæt", count: 20)
        XCTAssertNil(uk(long))
        XCTAssertNil(uk(String(repeating: " ", count: 70) + "kæt"), "the bound applies before trimming")
        let cluster = "ˈæ" + String(repeating: "s", count: IPANormaliser.maxScalars - 4) + "æ"
        XCTAssertNotNil(uk(cluster))
    }

    func testEdgeCaseAmericanFlapIsNotBorrowedForTheBritishVoice() {
        // A flapped d is a British t in butter and water but a d in ladder.
        XCTAssertNil(IPANormaliser.convert("ˈbədər", from: .american, to: .british))
        XCTAssertNil(IPANormaliser.convert("ˈlɪd(ə)l", from: .american, to: .british))
        XCTAssertNil(IPANormaliser.convert("ˈbʌ.dər", from: .american, to: .british))
        XCTAssertNil(IPANormaliser.convert("ˈbʌːdər", from: .american, to: .british))
        XCTAssertNil(IPANormaliser.convert("ˈæn.sər", from: .american, to: .british))
        XCTAssertNil(IPANormaliser.convert("ˈlɪdl", from: .american, to: .british), "the syllabic l becomes əl")
        XCTAssertNil(IPANormaliser.convert("ˈlɪdl̩", from: .american, to: .british))
        XCTAssertNotNil(IPANormaliser.convert("ˈmɪdlənd", from: .american, to: .british), "l starts the next syllable")
        XCTAssertEqual(IPANormaliser.convert("ˈmɛʒər", from: .american, to: .british), "ˈmɛʒər")
    }
}
