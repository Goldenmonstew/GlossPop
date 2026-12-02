import XCTest
@testable import GlossPop

final class SpeechVoicePolicyTests: XCTestCase {
    private func voice(
        _ identifier: String,
        _ language: String,
        _ name: String,
        quality: SpeechVoice.Quality = .standard,
        isDefault: Bool = false,
        novelty: Bool = false,
        personal: Bool = false
    ) -> SpeechVoice {
        SpeechVoice(
            identifier: identifier, language: language, name: name, quality: quality,
            isSystemDefault: isDefault, isNovelty: novelty, isPersonal: personal
        )
    }

    private func characterVoices(_ language: String) -> [SpeechVoice] {
        ["Eddy", "Flo", "Grandma", "Grandpa", "Reed", "Rocko", "Sandy", "Shelley"].map {
            voice("com.apple.eloquence.\(language).\($0)", language, $0)
        }
    }

    /// Mirrors a stock install: one ordinary voice per language next to the character voices, all
    /// default quality, character voices listed first and none flagged as novelty.
    private var stockVoices: [SpeechVoice] {
        characterVoices("en-GB")
            + [voice("com.apple.voice.compact.en-GB.Daniel", "en-GB", "Daniel", isDefault: true)]
            + characterVoices("en-US")
            + [
                voice("com.apple.voice.compact.en-US.Samantha", "en-US", "Samantha", isDefault: true),
                voice("com.apple.speech.synthesis.voice.Albert", "en-US", "Albert", novelty: true),
                voice("com.apple.speech.synthesis.voice.Fred", "en-US", "Fred"),
                voice("com.apple.voice.super-compact.en-AU.Karen", "en-AU", "Karen", isDefault: true),
            ]
            + characterVoices("zh-CN")
            + [
                voice("com.apple.voice.compact.zh-CN.Tingting", "zh-CN", "Tingting", isDefault: true),
                voice("com.apple.voice.compact.zh-TW.Meijia", "zh-TW", "Meijia", isDefault: true),
                voice("com.apple.voice.super-compact.zh-HK.Sinji", "yue-HK", "Sinji", isDefault: true),
                voice("com.apple.voice.compact.ja-JP.Kyoko", "ja-JP", "Kyoko", isDefault: true),
                voice("com.apple.voice.super-compact.pt-PT.Joana", "pt-PT", "Joana", isDefault: true),
                voice("com.apple.voice.super-compact.pt-BR.Luciana", "pt-BR", "Luciana", isDefault: true),
                voice("com.apple.voice.super-compact.fr-CA.Amelie", "fr-CA", "Amélie", isDefault: true),
                voice("com.apple.voice.super-compact.fr-FR.Thomas", "fr-FR", "Thomas", isDefault: true),
                voice("com.apple.voice.super-compact.ar-001.Maged", "ar-001", "Majed", isDefault: true),
            ]
            + characterVoices("fr-FR")
    }

    private func chosen(_ language: String, _ accent: EnglishAccent = .british, in voices: [SpeechVoice]? = nil) -> String? {
        SpeechVoicePolicy.voice(forContent: language, accent: accent, in: voices ?? stockVoices)?.name
    }

    // MARK: Stock install

    func testExpectedBehaviourStockInstallPicksTheOrdinaryVoiceOverCharacterVoices() {
        XCTAssertEqual(chosen("en", .british), "Daniel")
        XCTAssertEqual(chosen("en", .american), "Samantha")
        XCTAssertEqual(chosen("zh-Hans"), "Tingting")
        XCTAssertEqual(chosen("fr"), "Thomas")
        XCTAssertEqual(chosen("ja"), "Kyoko")
    }

    func testExpectedBehaviourCharacterVoicesAreRecognisedByIdentifier() {
        XCTAssertEqual(SpeechVoice.Family.of(identifier: "com.apple.eloquence.en-GB.Reed"), .character)
        XCTAssertEqual(SpeechVoice.Family.of(identifier: "com.apple.speech.synthesis.voice.Fred"), .legacy)
        XCTAssertEqual(SpeechVoice.Family.of(identifier: "com.apple.voice.compact.en-GB.Daniel"), .ordinary)
        XCTAssertEqual(SpeechVoice.Family.of(identifier: "com.example.voice.Custom"), .ordinary)
    }

    func testEdgeCaseWithoutDefaultFlagsTheOrdinaryVoiceStillBeatsCharacterAndLegacyVoices() {
        let voices = stockVoices.map { v -> SpeechVoice in
            var copy = v
            copy.isSystemDefault = false
            return copy
        }
        XCTAssertEqual(chosen("en", .british, in: voices), "Daniel")
        XCTAssertEqual(chosen("en", .american, in: voices), "Samantha")
    }

    func testEdgeCaseOnlyCharacterVoicesAreStillUsedRatherThanNothing() {
        XCTAssertEqual(chosen("ko", in: characterVoices("ko-KR")), "Eddy")
    }

    // MARK: Better voices installed

    private var upgradedVoices: [SpeechVoice] {
        stockVoices + [
            voice("com.apple.voice.enhanced.en-GB.Serena", "en-GB", "Serena", quality: .enhanced),
            voice("com.apple.voice.premium.en-GB.Jamie", "en-GB", "Jamie", quality: .premium),
            voice("com.apple.voice.enhanced.en-US.Ava", "en-US", "Ava", quality: .enhanced),
            voice("com.apple.voice.premium.en-US.Zoe", "en-US", "Zoe", quality: .premium, personal: true),
            voice("com.apple.voice.premium.en-US.Fun", "en-US", "Fun", quality: .premium, novelty: true),
            voice("com.apple.voice.enhanced.zh-CN.Lili", "zh-CN", "Lili", quality: .enhanced),
            voice("com.apple.voice.enhanced.zh-CN.Yue", "zh-CN", "Yue", quality: .enhanced, isDefault: true),
        ]
    }

    func testExpectedBehaviourHigherQualityWinsAndPersonalOrNoveltyVoicesAreSkipped() {
        XCTAssertEqual(chosen("en", .british, in: upgradedVoices), "Jamie")
        XCTAssertEqual(chosen("en", .american, in: upgradedVoices), "Ava")
    }

    func testExpectedBehaviourAtEqualQualityTheSystemDefaultWins() {
        XCTAssertEqual(chosen("zh-Hans", in: upgradedVoices), "Yue")
    }

    // MARK: Language mapping

    func testExpectedBehaviourChineseCodesMapToTheirVoiceLanguages() {
        for code in ["zh", "zh-Hans", "zh-CN"] {
            XCTAssertEqual(chosen(code), "Tingting", code)
        }
        for code in ["zh-Hant", "zh-TW"] {
            XCTAssertEqual(chosen(code), "Meijia", code)
        }
        for code in ["zh-HK", "yue", "zh-Hant-HK"] {
            XCTAssertEqual(chosen(code), "Sinji", code)
        }
    }

    func testExpectedBehaviourCantoneseVoiceLanguageIsTheSameAsHongKongChinese() {
        XCTAssertEqual(SpeechVoicePolicy.canonicalVoiceLanguage("yue-HK"), "zh-HK")
        XCTAssertEqual(SpeechVoicePolicy.canonicalVoiceLanguage("zh_HK"), "zh-HK")
        XCTAssertEqual(SpeechVoicePolicy.canonicalVoiceLanguage("en-GB"), "en-GB")
    }

    func testExpectedBehaviourEnglishCodesUseTheRequestedAccent() {
        XCTAssertEqual(chosen("en-US", .british), "Daniel")
        XCTAssertEqual(chosen("en-GB", .american), "Samantha")
    }

    func testExpectedBehaviourOtherLanguagesUseTheLikelyRegion() {
        XCTAssertEqual(chosen("pt"), "Luciana")
        XCTAssertEqual(chosen("fr"), "Thomas")
        XCTAssertEqual(chosen("pt-PT"), "Joana")
        XCTAssertEqual(chosen("fr-CA"), "Amélie")
    }

    func testEdgeCaseLikelyRegionMissingFallsBackToAStableFirstChoice() {
        // Arabic's likely region is Egypt; the installed voice is the world variant.
        XCTAssertEqual(chosen("ar"), "Majed")
        let voices = [
            voice("x.es-US", "es-US", "Uno", isDefault: true),
            voice("x.es-MX", "es-MX", "Dos", isDefault: true),
        ]
        XCTAssertEqual(chosen("es", in: voices), "Dos")
        XCTAssertEqual(chosen("es", in: voices.reversed()), "Dos")
    }

    func testEdgeCaseEnglishFallsBackToTheOtherAccentThenAnyEnglish() {
        let americanOnly = stockVoices.filter { $0.language != "en-GB" }
        XCTAssertEqual(chosen("en", .british, in: americanOnly), "Samantha")
        let australianOnly = stockVoices.filter { !["en-GB", "en-US"].contains($0.language) }
        XCTAssertEqual(chosen("en", .british, in: australianOnly), "Karen")
    }

    func testEdgeCaseNoVoiceForTheLanguageIsNil() {
        XCTAssertNil(chosen("ko"))
        XCTAssertNil(chosen("sw"))
        XCTAssertNil(chosen(""))
        let onlyNovelty = [voice("x.en-US.Bells", "en-US", "Bells", novelty: true)]
        XCTAssertNil(chosen("en", in: onlyNovelty))
        let noTraditional = stockVoices.filter { $0.language != "zh-TW" }
        XCTAssertNil(chosen("zh-Hant", in: noTraditional))
    }

    func testEdgeCaseOnlySystemVoicesAreKept() {
        func voice(_ identifier: String) -> SpeechVoice {
            SpeechVoice(identifier: identifier, language: "en-GB", name: identifier, quality: .premium,
                        isSystemDefault: false, isNovelty: false, isPersonal: false)
        }
        let all = [
            voice("com.apple.voice.compact.en-GB.Daniel"), voice("com.apple.eloquence.en-GB.Eddy"),
            voice("com.apple.speech.synthesis.voice.Fred"), voice("com.example.speech.en-GB.Studio"),
            voice("apple.voice.en-GB"),
        ]
        XCTAssertEqual(SpeechVoice.systemVoices(all).map(\.identifier), [
            "com.apple.voice.compact.en-GB.Daniel", "com.apple.eloquence.en-GB.Eddy", "com.apple.speech.synthesis.voice.Fred",
        ])
        XCTAssertFalse(voice("com.example.speech.en-GB.Studio").isSystemVoice)
    }
}
