import AVFAudio
import Foundation

/// An installed system voice, reduced to what the selection policy needs.
struct SpeechVoice: Equatable, Hashable, Sendable {
    enum Quality: Int, Comparable, Sendable {
        case standard = 1
        case enhanced = 2
        case premium = 3

        static func < (lhs: Quality, rhs: Quality) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Where a voice comes from, judged by its identifier. macOS lists character voices
    /// (`com.apple.eloquence.*`: Eddy, Flo, Grandma, Reed …) and the old MacinTalk voices
    /// (`com.apple.speech.synthesis.voice.*`: Fred, Kathy, Ralph …) next to the ordinary ones, and only
    /// some of them carry the novelty trait, so the identifier is the reliable signal.
    enum Family: Int, Comparable, Sendable {
        case character = 0
        case legacy = 1
        case ordinary = 2

        static func < (lhs: Family, rhs: Family) -> Bool { lhs.rawValue < rhs.rawValue }

        static func of(identifier: String) -> Family {
            if identifier.hasPrefix("com.apple.eloquence.") { return .character }
            if identifier.hasPrefix("com.apple.speech.synthesis.voice.") { return .legacy }
            return .ordinary
        }
    }

    var identifier: String
    /// BCP 47 tag as the system reports it (`en-GB`, `yue-HK`, `ar-001`).
    var language: String
    var name: String
    var quality: Quality
    /// The voice `AVSpeechSynthesisVoice(language:)` returns for this voice's language.
    var isSystemDefault: Bool
    var isNovelty: Bool
    var isPersonal: Bool

    var family: Family { Family.of(identifier: identifier) }
}

extension SpeechVoice {
    private static let voiceReadQueue = DispatchQueue(label: "GlossPop.voice-list", qos: .utility)

    /// Serialises reads on a dispatch queue because the system may block waiting for work on the
    /// Swift cooperative pool.
    static func loadInstalled(read: @escaping @Sendable () -> [SpeechVoice] = { installed() }) async -> [SpeechVoice] {
        await withCheckedContinuation { continuation in
            voiceReadQueue.async {
                continuation.resume(returning: read())
            }
        }
    }

    /// Whether the voice ships with macOS. Speech-synthesis extensions can register voices of their own
    /// (and report them as enhanced, so the policy would prefer them); such a voice receives the text it
    /// reads and may send it off the Mac. Every voice macOS ships, including the character and legacy
    /// families, has an identifier under `com.apple.`.
    var isSystemVoice: Bool { Self.isSystemVoiceIdentifier(identifier) }

    static func isSystemVoiceIdentifier(_ identifier: String) -> Bool {
        identifier.hasPrefix("com.apple.")
    }

    /// The voices GlossPop may use for speaking or calibration: only the system's own.
    static func systemVoices(_ voices: [SpeechVoice]) -> [SpeechVoice] {
        voices.filter(\.isSystemVoice)
    }

    /// Reads the installed system voices (see `isSystemVoice`) synchronously on `voiceReadQueue`.
    private static func installed() -> [SpeechVoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        var defaultIdentifiers: Set<String> = []
        for language in Set(voices.map(\.language)) {
            if let voice = AVSpeechSynthesisVoice(language: language) {
                defaultIdentifiers.insert(voice.identifier)
            }
        }
        return systemVoices(voices.map { voice in
            SpeechVoice(
                identifier: voice.identifier,
                language: voice.language,
                name: voice.name,
                quality: Quality(voice.quality),
                isSystemDefault: defaultIdentifiers.contains(voice.identifier),
                isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
                isPersonal: voice.voiceTraits.contains(.isPersonalVoice)
            )
        })
    }
}

extension SpeechVoice.Quality {
    init(_ quality: AVSpeechSynthesisVoiceQuality) {
        switch quality {
        case .premium: self = .premium
        case .enhanced: self = .enhanced
        default: self = .standard
        }
    }
}

/// Pure voice choice: which voice language serves a content language, and which voice within it.
enum SpeechVoicePolicy {
    /// The voice that should read text of `contentLanguage` (a `TargetLanguage` code such as `en`,
    /// `zh-Hans`, `ja`), or nil when no usable voice is installed, so the caller can hide its control.
    static func voice(
        forContent contentLanguage: String,
        accent: EnglishAccent,
        in voices: [SpeechVoice]
    ) -> SpeechVoice? {
        let usable = voices.filter(isUsable)
        for language in candidateVoiceLanguages(forContent: contentLanguage, accent: accent, in: usable) {
            if let voice = bestVoice(in: usable, language: language) { return voice }
        }
        return nil
    }

    /// Voice languages to try in order, already restricted to languages with a usable voice.
    static func candidateVoiceLanguages(
        forContent contentLanguage: String,
        accent: EnglishAccent,
        in voices: [SpeechVoice]
    ) -> [String] {
        let usable = voices.filter(isUsable)
        let installed = Set(usable.map { canonicalVoiceLanguage($0.language) })
        let content = Locale.Language(identifier: contentLanguage)
        guard let code = content.languageCode?.identifier.lowercased() else { return [] }

        if code == "en" {
            let other: EnglishAccent = accent == .british ? .american : .british
            var ordered = [accent.voiceLanguage, other.voiceLanguage].map(canonicalVoiceLanguage)
            // Any other English voice (en-AU, en-IE …) still beats no pronunciation.
            ordered += installed.filter { languageCode(of: $0) == "en" && !ordered.contains($0) }.sorted()
            return ordered.filter(installed.contains)
        }

        if let chinese = chineseVoiceLanguage(for: content) {
            return installed.contains(chinese) ? [chinese] : []
        }

        let sameLanguage = installed.filter { languageCode(of: $0) == code }.sorted()
        guard !sameLanguage.isEmpty else { return [] }
        if let region = content.region?.identifier, sameLanguage.contains("\(code)-\(region)") {
            return ["\(code)-\(region)"]
        }
        if let likely = Locale.Language(identifier: content.maximalIdentifier).region?.identifier,
           sameLanguage.contains("\(code)-\(likely)") {
            return ["\(code)-\(likely)"]
        }
        return [sameLanguage[0]]
    }

    /// The voice language for Chinese content, or nil when the content is not Chinese.
    /// Cantonese and Hong Kong / Macau Chinese read as `zh-HK`; Traditional script as `zh-TW`;
    /// everything else Chinese as `zh-CN`.
    static func chineseVoiceLanguage(for content: Locale.Language) -> String? {
        switch content.languageCode?.identifier.lowercased() {
        case "yue":
            return "zh-HK"
        case "zh":
            let region = content.region?.identifier.uppercased()
            if region == "HK" || region == "MO" { return "zh-HK" }
            if region == "TW" || content.script?.identifier == "Hant" { return "zh-TW" }
            return "zh-CN"
        default:
            return nil
        }
    }

    /// Personal voices need the user's per-app consent and novelty voices are effects, not speech.
    static func isUsable(_ voice: SpeechVoice) -> Bool {
        !voice.isPersonal && !voice.isNovelty
    }

    /// The best voice whose language is `language`: higher quality first, then the system default for
    /// that language, then ordinary voices over old and character voices, then a stable order.
    static func bestVoice(in voices: [SpeechVoice], language: String) -> SpeechVoice? {
        let target = canonicalVoiceLanguage(language)
        return voices
            .filter { isUsable($0) && canonicalVoiceLanguage($0.language) == target }
            .min(by: ranksBefore)
    }

    static func ranksBefore(_ a: SpeechVoice, _ b: SpeechVoice) -> Bool {
        if a.quality != b.quality { return a.quality > b.quality }
        if a.isSystemDefault != b.isSystemDefault { return a.isSystemDefault }
        if a.family != b.family { return a.family > b.family }
        if a.name != b.name { return a.name < b.name }
        return a.identifier < b.identifier
    }

    /// `language-REGION` with the system's spelling variations folded together. macOS reports its
    /// Cantonese voice as `yue-HK` while `AVSpeechSynthesisVoice(language: "zh-HK")` returns it, so
    /// both name the same voice language here.
    static func canonicalVoiceLanguage(_ tag: String) -> String {
        let language = Locale.Language(identifier: tag.replacingOccurrences(of: "_", with: "-"))
        guard let code = language.languageCode?.identifier.lowercased() else { return tag }
        if code == "yue" { return "zh-HK" }
        if let region = language.region?.identifier.uppercased() { return "\(code)-\(region)" }
        return code
    }

    private static func languageCode(of canonical: String) -> String {
        String(canonical.split(separator: "-").first ?? Substring(canonical))
    }
}
