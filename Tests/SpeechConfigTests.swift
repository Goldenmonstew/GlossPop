import AVFAudio
import XCTest
@testable import GlossPop

final class SpeechConfigTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "SpeechConfigTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: Default accent

    func testExpectedBehaviourFirstEnglishEntryDecidesTheAccent() {
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en-GB"]), .british)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en-US"]), .american)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["zh-Hans-CN", "en-AU", "en-US"]), .british)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["ja-JP", "en-CA", "en-GB"]), .american)
    }

    func testExpectedBehaviourRegionsMapToTheirUsualAccent() {
        for region in ["GB", "AU", "NZ", "IE", "ZA", "IN", "SG", "HK"] {
            XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en-\(region)"]), .british, region)
        }
        for region in ["US", "CA", "PH", "PR"] {
            XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en-\(region)"]), .american, region)
        }
    }

    func testEdgeCaseNoEnglishOrBareEnglishIsAmerican() {
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: []), .american)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["zh-Hans-GB", "fr-FR"]), .american)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en"]), .american)
    }

    func testEdgeCaseScriptAndUnderscoreFormsAreUnderstood() {
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en-Latn-GB"]), .british)
        XCTAssertEqual(SpeechConfig.defaultAccent(preferredLanguages: ["en_NZ"]), .british)
    }

    // MARK: Persistence

    func testExpectedBehaviourDefaultsWhenNothingIsSaved() {
        XCTAssertEqual(SpeechConfig.accent(defaults: defaults, preferredLanguages: ["en-GB"]), .british)
        XCTAssertEqual(SpeechConfig.accent(defaults: defaults, preferredLanguages: ["en-US"]), .american)
        XCTAssertFalse(SpeechConfig.hasSavedAccent(defaults: defaults))
        XCTAssertEqual(SpeechConfig.rate(defaults: defaults), .normal)
        XCTAssertFalse(SpeechConfig.autoPlayWord(defaults: defaults))
    }

    func testExpectedBehaviourSavedValuesPersistUnderSpeechKeys() {
        SpeechConfig.setAccent(.british, defaults: defaults)
        SpeechConfig.setRate(.slow, defaults: defaults)
        SpeechConfig.setAutoPlayWord(true, defaults: defaults)

        let reopened = UserDefaults(suiteName: suiteName)!
        XCTAssertEqual(SpeechConfig.accent(defaults: reopened, preferredLanguages: ["en-US"]), .british)
        XCTAssertTrue(SpeechConfig.hasSavedAccent(defaults: reopened))
        XCTAssertEqual(SpeechConfig.rate(defaults: reopened), .slow)
        XCTAssertTrue(SpeechConfig.autoPlayWord(defaults: reopened))
        XCTAssertEqual(reopened.string(forKey: "speech.accent"), "british")
        XCTAssertEqual(reopened.string(forKey: "speech.rate"), "slow")
        XCTAssertTrue(reopened.bool(forKey: "speech.autoPlayWord"))

        XCTAssertEqual(
            SpeechConfig.preferences(defaults: reopened, preferredLanguages: ["en-US"]),
            SpeechPreferences(accent: .british, rate: .slow)
        )
    }

    func testExpectedBehaviourSentenceAutoReadDefaultsOffAndPersistsIndependentlyOfWordAutoPlay() {
        XCTAssertFalse(SpeechConfig.autoReadSentence(defaults: defaults))
        SpeechConfig.setAutoReadSentence(true, defaults: defaults)

        let reopened = UserDefaults(suiteName: suiteName)!
        XCTAssertTrue(SpeechConfig.autoReadSentence(defaults: reopened))
        XCTAssertTrue(reopened.bool(forKey: "speech.autoReadSentence"))
        XCTAssertFalse(SpeechConfig.autoPlayWord(defaults: reopened))

        SpeechConfig.setAutoPlayWord(true, defaults: reopened)
        SpeechConfig.setAutoReadSentence(false, defaults: reopened)
        XCTAssertFalse(SpeechConfig.autoReadSentence(defaults: defaults))
        XCTAssertTrue(SpeechConfig.autoPlayWord(defaults: defaults))
    }

    func testEdgeCaseResetAccentFollowsThePreferredLanguagesAgain() {
        SpeechConfig.setAccent(.british, defaults: defaults)
        SpeechConfig.resetAccent(defaults: defaults)
        XCTAssertEqual(SpeechConfig.accent(defaults: defaults, preferredLanguages: ["en-US"]), .american)
        XCTAssertFalse(SpeechConfig.hasSavedAccent(defaults: defaults))
    }

    func testEdgeCaseUnknownStoredValuesFallBackToDefaults() {
        defaults.set("scottish", forKey: SpeechConfig.accentKey)
        defaults.set("ludicrous", forKey: SpeechConfig.rateKey)
        XCTAssertEqual(SpeechConfig.accent(defaults: defaults, preferredLanguages: ["en-GB"]), .british)
        XCTAssertFalse(SpeechConfig.hasSavedAccent(defaults: defaults))
        XCTAssertEqual(SpeechConfig.rate(defaults: defaults), .normal)
    }

    func testExpectedBehaviourAccentDisplayDefaultsToBothAndPersists() {
        XCTAssertEqual(SpeechConfig.accentDisplay(defaults: defaults), .both)
        SpeechConfig.setAccentDisplay(.american, defaults: defaults)

        let reopened = UserDefaults(suiteName: suiteName)!
        XCTAssertEqual(SpeechConfig.accentDisplay(defaults: reopened), .american)
        XCTAssertEqual(reopened.string(forKey: "speech.accentDisplay"), "american")
    }

    func testExpectedBehaviourOneShownAccentIsTheReadingAccentAndKeepsThePreference() {
        SpeechConfig.setAccent(.american, defaults: defaults)
        XCTAssertEqual(SpeechConfig.readingAccent(defaults: defaults, preferredLanguages: ["en-GB"]), .american)

        SpeechConfig.setAccentDisplay(.british, defaults: defaults)
        XCTAssertEqual(SpeechConfig.readingAccent(defaults: defaults, preferredLanguages: ["en-US"]), .british)
        XCTAssertEqual(SpeechConfig.accent(defaults: defaults, preferredLanguages: ["en-US"]), .american)
        XCTAssertEqual(SpeechConfig.preferences(defaults: defaults, preferredLanguages: ["en-US"]).accent, .british)

        SpeechConfig.setAccentDisplay(.both, defaults: defaults)
        XCTAssertEqual(SpeechConfig.readingAccent(defaults: defaults, preferredLanguages: ["en-GB"]), .american)

        SpeechConfig.resetAccent(defaults: defaults)
        XCTAssertEqual(SpeechConfig.readingAccent(defaults: defaults, preferredLanguages: ["en-GB"]), .british)
    }

    func testEdgeCaseUnknownAccentDisplayFallsBackToBoth() {
        defaults.set("scottish", forKey: SpeechConfig.accentDisplayKey)
        XCTAssertEqual(SpeechConfig.accentDisplay(defaults: defaults), .both)
    }

    func testExpectedBehaviourAccentDisplayNamesItsAccents() {
        XCTAssertEqual(AccentDisplay.both.shownAccents, [.british, .american])
        XCTAssertNil(AccentDisplay.both.single)
        XCTAssertEqual(AccentDisplay.british.shownAccents, [.british])
        XCTAssertEqual(AccentDisplay.british.single, .british)
        XCTAssertEqual(AccentDisplay.american.shownAccents, [.american])
        XCTAssertEqual(AccentDisplay.american.single, .american)
    }

    // MARK: Rate

    func testExpectedBehaviourRatePresetsAreRelativeToTheSystemDefault() {
        XCTAssertEqual(SpeechRate.utteranceRate(for: .normal), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertEqual(
            SpeechRate.utteranceRate(for: .slow),
            AVSpeechUtteranceDefaultSpeechRate * SpeechRate.slowMultiplier,
            accuracy: 0.0001
        )
        XCTAssertLessThan(SpeechRate.utteranceRate(for: .slow), SpeechRate.utteranceRate(for: .normal))
        for preset in SpeechRatePreset.allCases {
            let rate = SpeechRate.utteranceRate(for: preset)
            XCTAssertGreaterThanOrEqual(rate, AVSpeechUtteranceMinimumSpeechRate)
            XCTAssertLessThanOrEqual(rate, AVSpeechUtteranceMaximumSpeechRate)
        }
    }
}
