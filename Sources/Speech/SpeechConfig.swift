import Foundation

/// How fast pronunciation is read. Utterance rates live in `SpeechRate`.
enum SpeechRatePreset: String, CaseIterable, Sendable {
    case normal
    case slow
}

/// The speech preferences in effect for one request.
struct SpeechPreferences: Equatable, Sendable {
    var accent: EnglishAccent
    var rate: SpeechRatePreset
}

// Pronunciation preferences (user settings). Every accessor takes the defaults store so tests can use a
// private suite; the static properties are the app's view on `UserDefaults.standard`.
enum SpeechConfig {
    static let accentKey = "speech.accent"
    static let accentDisplayKey = "speech.accentDisplay"
    static let rateKey = "speech.rate"
    static let autoPlayWordKey = "speech.autoPlayWord"
    static let autoReadSentenceKey = "speech.autoReadSentence"

    // MARK: Accent

    /// The saved accent, else the one derived from the preferred languages.
    static func accent(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> EnglishAccent {
        if let saved = defaults.string(forKey: accentKey).flatMap(EnglishAccent.init(rawValue:)) {
            return saved
        }
        return defaultAccent(preferredLanguages: preferredLanguages)
    }

    static func setAccent(_ accent: EnglishAccent, defaults: UserDefaults = .standard) {
        defaults.set(accent.rawValue, forKey: accentKey)
    }

    /// Whether the user has picked an accent, as opposed to following the preferred languages.
    static func hasSavedAccent(defaults: UserDefaults = .standard) -> Bool {
        defaults.string(forKey: accentKey).flatMap(EnglishAccent.init(rawValue:)) != nil
    }

    /// Forget the saved accent so the default follows the preferred languages again.
    static func resetAccent(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: accentKey)
    }

    static var accent: EnglishAccent {
        get { accent(defaults: .standard) }
        set { setAccent(newValue, defaults: .standard) }
    }

    static func accentDisplay(defaults: UserDefaults = .standard) -> AccentDisplay {
        defaults.string(forKey: accentDisplayKey).flatMap(AccentDisplay.init(rawValue:)) ?? .both
    }

    static func setAccentDisplay(_ display: AccentDisplay, defaults: UserDefaults = .standard) {
        defaults.set(display.rawValue, forKey: accentDisplayKey)
    }

    static var accentDisplay: AccentDisplay {
        get { accentDisplay(defaults: .standard) }
        set { setAccentDisplay(newValue, defaults: .standard) }
    }

    /// The accent English is read in: the one accent word cards show, else the preferred accent
    /// (`accent`), which applies only while both are shown.
    static func readingAccent(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> EnglishAccent {
        accentDisplay(defaults: defaults).single ?? accent(defaults: defaults, preferredLanguages: preferredLanguages)
    }

    static var readingAccent: EnglishAccent { readingAccent(defaults: .standard) }

    /// Regions whose English is usually closer to the British norm. Anything else, a bare `en` or an
    /// unknown region falls to American, which is also the answer when no English is preferred at all.
    static let britishEnglishRegions: Set<String> = [
        "GB", "UK", "AU", "NZ", "IE", "ZA", "IN", "SG", "HK", "MO", "MY", "PK", "BD", "LK", "NG", "KE",
        "GH", "UG", "TZ", "ZW", "ZM", "MW", "BW", "NA", "MT", "CY", "GI", "IM", "JE", "GG", "FK",
        "MU", "FJ", "PG", "150",
    ]

    /// The accent implied by the first English entry of `preferredLanguages`.
    static func defaultAccent(preferredLanguages: [String]) -> EnglishAccent {
        for id in preferredLanguages {
            let language = Locale.Language(identifier: id)
            guard language.languageCode?.identifier == "en" else { continue }
            guard let region = language.region?.identifier.uppercased() else { return .american }
            return britishEnglishRegions.contains(region) ? .british : .american
        }
        return .american
    }

    // MARK: Rate

    static func rate(defaults: UserDefaults = .standard) -> SpeechRatePreset {
        defaults.string(forKey: rateKey).flatMap(SpeechRatePreset.init(rawValue:)) ?? .normal
    }

    static func setRate(_ rate: SpeechRatePreset, defaults: UserDefaults = .standard) {
        defaults.set(rate.rawValue, forKey: rateKey)
    }

    static var rate: SpeechRatePreset {
        get { rate(defaults: .standard) }
        set { setRate(newValue, defaults: .standard) }
    }

    // MARK: Auto-play

    /// Whether a word card reads the headword aloud as soon as it appears. Off unless chosen.
    static func autoPlayWord(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: autoPlayWordKey)
    }

    static func setAutoPlayWord(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: autoPlayWordKey)
    }

    static var autoPlayWord: Bool {
        get { autoPlayWord(defaults: .standard) }
        set { setAutoPlayWord(newValue, defaults: .standard) }
    }

    static func autoReadSentence(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: autoReadSentenceKey)
    }

    static func setAutoReadSentence(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: autoReadSentenceKey)
    }

    static var autoReadSentence: Bool {
        get { autoReadSentence(defaults: .standard) }
        set { setAutoReadSentence(newValue, defaults: .standard) }
    }

    // MARK: Snapshot

    static func preferences(
        defaults: UserDefaults = .standard,
        preferredLanguages: [String] = Locale.preferredLanguages
    ) -> SpeechPreferences {
        SpeechPreferences(
            accent: readingAccent(defaults: defaults, preferredLanguages: preferredLanguages),
            rate: rate(defaults: defaults)
        )
    }
}
