import Foundation

// Two-language model (user-configurable, works for any language pair):
//   firstLanguage  = the user's native / primary reading language (translation TARGET; AI dict "meaning")
//   secondLanguage = the study / comparison language (AI dict "definition"; target when source IS the first)
// Replaces the old single `target.override`. Keeps zh-Hans/zh-Hant script.
enum TargetLanguage {
    private static let kFirst = "lang.first"
    private static let kSecond = "lang.second"
    private static let kOldOverride = "target.override"

    static var firstLanguage: String {
        get {
            let v = UserDefaults.standard.string(forKey: kFirst) ?? ""
            return v.isEmpty ? defaultFirst() : v
        }
        set { UserDefaults.standard.set(newValue, forKey: kFirst) }
    }
    static var secondLanguage: String {
        get {
            let v = UserDefaults.standard.string(forKey: kSecond) ?? ""
            return v.isEmpty ? defaultSecond(for: firstLanguage) : v
        }
        set { UserDefaults.standard.set(newValue, forKey: kSecond) }
    }

    /// One-time migration from the legacy single override. An EMPTY legacy override meant "follow the
    /// system" LIVE — keep that: write nothing, the getters fall back to defaultFirst()/defaultSecond()
    /// on every read, so later system-language changes still take effect.
    /// A concrete value is pinned only when the user had one, or when they save in Settings.
    static func migrate() {
        guard UserDefaults.standard.object(forKey: kFirst) == nil else { return }
        let old = UserDefaults.standard.string(forKey: kOldOverride) ?? ""
        guard !old.isEmpty else { return }
        firstLanguage = old
        secondLanguage = defaultSecond(for: old)
    }

    /// Best guess at the user's NATIVE language (母语), not just the macOS UI language: a Chinese speaker
    /// running macOS in English has preferredLanguages like [en-GB, zh-Hans-GB] — for them "first = en"
    /// inverts the AI dictionary (释义/意思 swapped). Chinese speakers are the main audience, so when ANY
    /// preferred language is Chinese it is assumed to be the native language; otherwise the system
    /// primary. This is only the default — the user can change both languages in Settings.
    static func defaultFirst(preferred: [String] = Locale.preferredLanguages) -> String {
        for id in preferred {
            let lang = Locale.Language(identifier: id)
            if lang.languageCode?.identifier == "zh" { return displayCode(lang) }
        }
        if let id = preferred.first { return displayCode(Locale.Language(identifier: id)) }
        return "en"
    }
    static func defaultSecond(for first: String, preferred: [String] = Locale.preferredLanguages) -> String {
        let firstLang = Locale.Language(identifier: first)
        for id in preferred {
            let code = displayCode(Locale.Language(identifier: id))
            if !sameLanguage(Locale.Language(identifier: code), firstLang) { return code }
        }
        return first.hasPrefix("en") ? "zh-Hans" : "en"
    }

    /// Which of the two languages is the reader's own and which the one they are learning. Usually the first
    /// is their own, but someone who reads mostly English may put it first although their own language is
    /// Chinese; the system's language list tells the two apart (see `defaultFirst`).
    static func ownAndOther(
        first: String, second: String, preferred: [String] = Locale.preferredLanguages
    ) -> (own: String, other: String) {
        func code(_ language: String) -> String? { Locale.Language(identifier: language).languageCode?.identifier }
        let native = code(defaultFirst(preferred: preferred))
        return code(first) != native && code(second) == native ? (second, first) : (first, second)
    }

    /// Translation target: the first language, unless the text already IS the first language → second.
    /// A Chinese `source` is expected to carry the evidence-based script from `normalisedSource`.
    static func resolve(source: Locale.Language) -> Locale.Language {
        resolve(source: source, first: firstLanguage, second: secondLanguage)
    }

    static func resolve(source: Locale.Language, first: String, second: String) -> Locale.Language {
        let firstLang = Locale.Language(identifier: first)
        let secondLang = Locale.Language(identifier: second)
        if isChinese(source), isChinese(firstLang) {
            // Chinese text for a Chinese native goes to the study language whatever its script, unless
            // the pair is itself cross-script (zh-Hans + zh-Hant): then only text that is clearly in the
            // other script is translated into the first language.
            guard isChinese(secondLang), source.script != nil else { return secondLang }
            return sameLanguage(firstLang, source) ? secondLang : firstLang
        }
        return sameLanguage(firstLang, source) ? secondLang : firstLang
    }

    /// The source language to report and route by. For Chinese the recogniser's zh-Hans/zh-Hant guess is
    /// replaced by the script the characters show; script-neutral text takes the script of the user's own
    /// Chinese language (first, else second), and keeps the recogniser's guess only when neither is Chinese.
    static func normalisedSource(
        detected: Locale.Language,
        evidence: ChineseScriptEvidence,
        first: String,
        second: String
    ) -> Locale.Language {
        guard isChinese(detected) else { return detected }
        if let script = evidence.scriptCode { return Locale.Language(identifier: "zh-\(script)") }
        for code in [first, second] {
            let language = Locale.Language(identifier: code)
            if isChinese(language), let script = language.script?.identifier {
                return Locale.Language(identifier: "zh-\(script)")
            }
        }
        return detected
    }

    static func isChinese(_ language: Locale.Language) -> Bool {
        language.languageCode?.identifier == "zh"
    }

    // zh-Hans → zh-Hant is a legitimate target (script differs), so only Chinese-with-same-script is "same".
    static func sameLanguage(_ a: Locale.Language, _ b: Locale.Language) -> Bool {
        guard a.languageCode == b.languageCode else { return false }
        if a.languageCode?.identifier == "zh" { return a.script == b.script }
        return true
    }

    // Only Chinese needs the script (zh-Hans vs zh-Hant); everything else is the bare code ("en", not "en-Latn").
    static func displayCode(_ language: Locale.Language) -> String {
        guard let lang = language.languageCode?.identifier else { return language.minimalIdentifier }
        if lang == "zh", let script = language.script?.identifier { return "\(lang)-\(script)" }
        return lang
    }

    // Human label for a code, for the Settings pickers. Unlisted codes (e.g. a migrated "pt") get a
    // localized language name instead of the raw code.
    static func label(_ code: String) -> String {
        switch code {
        case "zh-Hans": return "简体中文"
        case "zh-Hant": return "繁體中文"
        case "en": return "English"
        case "ja": return "日本語"
        case "ko": return "한국어"
        case "fr": return "Français"
        case "de": return "Deutsch"
        case "es": return "Español"
        case "ru": return "Русский"
        default:
            if let name = Locale.current.localizedString(forIdentifier: code) { return "\(name)(\(code))" }
            return code
        }
    }
    static let choices = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "fr", "de", "es", "ru"]
}
