import Foundation

/// A speaker button in a reading row. `accent` is nil for a language without accent buttons.
struct ReadingButton: Equatable, Sendable {
    let accent: EnglishAccent?
}

/// One piece of a reading row: an optional accent tag, the printed pronunciation, and a button.
/// At least one of the three is present.
struct ReadingItem: Equatable, Sendable {
    let tag: EnglishAccent?
    /// Ready to print: "/ˈʃɛdjuːl, ˈskɛdjuːl/" for IPA, the dictionary's own text otherwise.
    let text: String?
    let button: ReadingButton?
}

/// The pronunciations of one reading of a headword.
struct ReadingRow: Equatable, Sendable {
    /// Index into the groups the row was built from (0 when there were none).
    let group: Int
    /// "" for a single reading; otherwise as printed ("noun", "past tense, past participle read").
    let label: String
    let items: [ReadingItem]
}

/// Pure layout and speech decisions for the headword pronunciation of a word or phrase card.
enum HeadwordReadings {
    /// Accent buttons are offered in dictionary order.
    static let accentOrder: [EnglishAccent] = [.british, .american]

    static func isEnglish(_ language: String) -> Bool {
        Locale.Language(identifier: language).languageCode?.identifier.lowercased() == "en"
    }

    // MARK: Language

    /// Whether the system dictionary groups are worth looking up for this card: the source is English,
    /// or undetected text written in Latin letters (short English words are often undetected).
    static func shouldLookUpGroups(sourceLanguage: String, headword: String) -> Bool {
        if isEnglish(sourceLanguage) { return true }
        return sourceLanguage == "auto" && isLatinWord(headword)
    }

    /// The language the headword is read in, or nil when it cannot be told. A confidently detected
    /// source wins; for undetected text the presence of IPA groups means English, otherwise the
    /// script decides.
    static func language(sourceLanguage: String, headword: String, groups: [PronunciationGroup]) -> String? {
        if sourceLanguage != "auto", !sourceLanguage.isEmpty { return sourceLanguage }
        if !groups.isEmpty || isLatinWord(headword) { return "en" }
        var hasHan = false
        for scalar in headword.unicodeScalars {
            switch scalar.value {
            case 0x3040...0x30FF: return "ja"
            case 0xAC00...0xD7A3, 0x1100...0x11FF: return "ko"
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF: hasHan = true
            default: break
            }
        }
        return hasHan ? "zh" : nil
    }

    /// ASCII letters with the spaces, hyphens, apostrophes and dots English words and phrases carry.
    static func isLatinWord(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        var letters = 0
        for scalar in t.unicodeScalars {
            switch scalar.value {
            case 0x41...0x5A, 0x61...0x7A: letters += 1
            case 0x20, 0x27, 0x2D, 0x2E, 0x2019: break
            default: return false
            }
        }
        return letters > 0
    }

    /// Whether a finished group lookup still belongs on screen: the card it was started for is the
    /// current one and still shows a dictionary entry (a fallback to a plain translation does not).
    static func acceptsLookup(for cardID: UUID, currentCardID: UUID?, isWordCard: Bool) -> Bool {
        currentCardID == cardID && isWordCard
    }

    // MARK: Rows

    /// The rows to print under (or beside) the headword.
    /// - `printed`: the pronunciation text the section already carries (pinyin, an AI transcription),
    ///   used when there are no groups.
    /// - `hasVoice`: whether a voice exists for `language`; without one no buttons are offered.
    /// - `accents`: for English, the accents with a voice of that very accent (`labelledAccents`); a
    ///   button labelled UK or US is offered only for those, so it never plays the other accent. When
    ///   neither accent has its own voice but `hasVoice` says some English voice exists (en-AU, en-IE …),
    ///   one unlabelled button reads the spelling with it; the transcriptions and tags stay printed.
    static func rows(
        language: String,
        groups: [PronunciationGroup],
        printed: String,
        hasVoice: Bool,
        accents: Set<EnglishAccent> = Set(EnglishAccent.allCases)
    ) -> [ReadingRow] {
        let printedText = printed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnglish(language) else {
            let button = hasVoice ? ReadingButton(accent: nil) : nil
            guard !printedText.isEmpty || button != nil else { return [] }
            let item = ReadingItem(tag: nil, text: printedText.isEmpty ? nil : printedText, button: button)
            return [ReadingRow(group: 0, label: "", items: [item])]
        }
        guard !groups.isEmpty else {
            var items: [ReadingItem] = []
            if !printedText.isEmpty { items.append(ReadingItem(tag: nil, text: printedText, button: nil)) }
            if hasVoice {
                items += accentOrder.filter(accents.contains).map {
                    ReadingItem(tag: $0, text: nil, button: ReadingButton(accent: $0))
                }
            }
            if offersUnlabelledEnglishButton(hasVoice: hasVoice, accents: accents) {
                items.append(ReadingItem(tag: nil, text: nil, button: ReadingButton(accent: nil)))
            }
            return items.isEmpty ? [] : [ReadingRow(group: 0, label: "", items: items)]
        }
        var rows: [ReadingRow] = groups.enumerated().compactMap { index, group in
            let items = items(for: group, hasVoice: hasVoice, accents: accents)
            return items.isEmpty ? nil : ReadingRow(group: index, label: group.label, items: items)
        }
        // The spelling sounds the same for every reading, so one button serves the whole headword.
        if offersUnlabelledEnglishButton(hasVoice: hasVoice, accents: accents), let first = rows.first {
            rows[0] = ReadingRow(
                group: first.group, label: first.label,
                items: first.items + [ReadingItem(tag: nil, text: nil, button: ReadingButton(accent: nil))]
            )
        }
        return rows
    }

    /// Some English voice exists, but neither a British nor an American one.
    static func offersUnlabelledEnglishButton(hasVoice: Bool, accents: Set<EnglishAccent>) -> Bool {
        hasVoice && accents.isEmpty
    }

    /// Accent-less transcriptions are printed once, before the accent buttons; accented ones next to
    /// their own tag. An accent without a transcription keeps its tag and button.
    private static func items(
        for group: PronunciationGroup,
        hasVoice: Bool,
        accents: Set<EnglishAccent>
    ) -> [ReadingItem] {
        var items: [ReadingItem] = []
        let plain = group.variants.filter { $0.accent == nil }.map(\.ipa)
        if !plain.isEmpty { items.append(ReadingItem(tag: nil, text: slashed(plain), button: nil)) }
        for accent in accentOrder {
            let ipa = group.variants.filter { $0.accent == accent }.map(\.ipa)
            let text = ipa.isEmpty ? nil : slashed(ipa)
            let button = hasVoice && accents.contains(accent) ? ReadingButton(accent: accent) : nil
            guard text != nil || button != nil else { continue }
            items.append(ReadingItem(tag: accent, text: text, button: button))
        }
        return items
    }

    /// The English accents an installed voice speaks as such. Voice selection falls back to the other
    /// accent when one is missing, which is right for an unlabelled speaker but not for a button
    /// labelled UK or US.
    static func labelledAccents(in voices: [SpeechVoice]) -> Set<EnglishAccent> {
        Set(EnglishAccent.allCases.filter { accent in
            guard let voice = SpeechVoicePolicy.voice(forContent: "en", accent: accent, in: voices) else { return false }
            return SpeechVoicePolicy.canonicalVoiceLanguage(voice.language)
                == SpeechVoicePolicy.canonicalVoiceLanguage(accent.voiceLanguage)
        })
    }

    static func slashed(_ transcriptions: [String]) -> String {
        "/" + transcriptions.joined(separator: ", ") + "/"
    }

    // MARK: Speech

    /// The single place that decides which transcription, if any, goes into a reading request.
    ///
    /// Each group's reading for the button's accent is its first transcription in that accent, else
    /// its first accent-less one, else the other accent's, converted to the button's notation. nil
    /// (read the spelling, so the voice's own lexicon decides) when every group gives the same reading,
    /// which covers a single group, and when this group's reading cannot be converted reliably. The
    /// spelling is the better choice whenever it is not ambiguous: it never depends on how well a
    /// transcription survives normalisation.
    static func transcription(groups: [PronunciationGroup], group: Int, accent: EnglishAccent?) -> String? {
        guard let accent, groups.indices.contains(group) else { return nil }
        let readings = groups.map { reading(of: $0, accent: accent) }
        guard let chosen = readings[group] else { return nil }
        if readings.allSatisfy({ $0 == chosen }) { return nil }
        return chosen
    }

    /// The group's transcription for `accent`, in that accent's notation.
    private static func reading(of group: PronunciationGroup, accent: EnglishAccent) -> String? {
        if let own = group.variants.first(where: { $0.accent == accent }) {
            return IPANormaliser.convert(own.ipa, from: accent, to: accent)
        }
        if let plain = group.variants.first(where: { $0.accent == nil }) {
            return IPANormaliser.convert(plain.ipa, from: nil, to: accent)
        }
        if let other = group.variants.first(where: { $0.accent != nil }) {
            return IPANormaliser.convert(other.ipa, from: other.accent, to: accent)
        }
        return nil
    }

    /// What a reading button speaks: the headword, in the button's accent. The unlabelled English
    /// button reads the spelling with whichever English voice selection returns.
    static func request(
        cardID: UUID,
        headword: String,
        language: String,
        groups: [PronunciationGroup],
        group: Int,
        button: ReadingButton
    ) -> CardSpeechRequest {
        CardSpeechRequest(
            id: .reading(card: cardID, group: group, accent: button.accent),
            text: headword,
            language: isEnglish(language) ? "en" : language,
            accent: isEnglish(language) ? button.accent : nil,
            transcription: isEnglish(language) && button.accent == nil
                ? nil
                : transcription(groups: groups, group: group, accent: button.accent)
        )
    }

    // MARK: Auto-play

    /// Whether a card reads its headword aloud by itself: only when the user chose it, only for an
    /// English word whose readings are known (possibly none), only once the card shows a headword (an
    /// AI card still loading may turn into a plain translation) and the voice list has arrived, only
    /// once per card, never after the user started or stopped speech on the card themselves, and
    /// never for the demo and rendering aids. The caller records the card as
    /// played only when the controller accepted the request.
    static func shouldAutoPlay(
        enabled: Bool,
        isAid: Bool,
        kind: InputKind,
        isWordCard: Bool,
        headwordVisible: Bool,
        voicesReady: Bool,
        manualActionOnCard: Bool,
        language: String?,
        groupsKnown: Bool,
        cardID: UUID,
        lastAutoPlayedCardID: UUID?
    ) -> Bool {
        guard enabled, !isAid, kind == .word, isWordCard, headwordVisible, voicesReady, !manualActionOnCard,
              groupsKnown,
              let language, isEnglish(language) else { return false }
        return lastAutoPlayedCardID != cardID
    }

    static func shouldAutoReadSentence(
        enabled: Bool,
        isAid: Bool,
        kind: InputKind,
        isWordCard: Bool,
        request: CardSpeechRequest,
        translationUnderWay: Bool,
        translationFinished: Bool,
        voicesReady: Bool,
        manualActionOnCard: Bool,
        tokenisedSide: TokenisedSide?,
        lastAutoReadCardID: UUID?
    ) -> Bool {
        guard enabled, !isAid, kind == .sentence, !isWordCard, voicesReady,
              !manualActionOnCard, case .passage(let cardID, let foreignSide) = request.id,
              lastAutoReadCardID != cardID,
              let tokenisedSide, tokenisedSide.side == foreignSide,
              SentenceSpeech.sameRepresentation(tokenisedSide.text, request.text) else { return false }
        return translationFinished || (foreignSide == .source && translationUnderWay)
    }

    /// The request auto-play makes: the configured accent's first reading.
    ///
    /// It is exactly the request of a button the card shows, so that button displays the speaking state
    /// and stops it: the configured accent's button, else the other accent's when only that one has a
    /// voice, else the unlabelled English button.
    static func autoPlayRequest(
        cardID: UUID,
        headword: String,
        groups: [PronunciationGroup],
        accent: EnglishAccent,
        accents: Set<EnglishAccent> = Set(EnglishAccent.allCases)
    ) -> CardSpeechRequest {
        request(cardID: cardID, headword: headword, language: "en", groups: groups, group: 0,
                button: autoPlayButton(accent: accent, accents: accents))
    }

    /// The button whose request auto-play sends; `accents` as for `rows`.
    static func autoPlayButton(accent: EnglishAccent, accents: Set<EnglishAccent>) -> ReadingButton {
        if accents.contains(accent) { return ReadingButton(accent: accent) }
        if let other = accentOrder.first(where: accents.contains) { return ReadingButton(accent: other) }
        return ReadingButton(accent: nil)
    }
}
