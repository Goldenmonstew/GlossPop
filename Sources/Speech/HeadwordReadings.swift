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
    /// undetected text written in ASCII letters (short English words are often undetected), or undetected text in
    /// Latin letters whose likely language is English ("jalapeño", "naïve").
    static func shouldLookUpGroups(sourceLanguage: String, headword: String, likelyLanguage: String? = nil) -> Bool {
        if isEnglish(sourceLanguage) { return true }
        guard sourceLanguage == "auto" else { return false }
        return isLatinWord(headword) || (likelyLanguage.map(isEnglish) == true && InputClassifier.isLatinScript(headword))
    }

    /// The language the headword is read in, or nil when it cannot be told. A lone Greek letter or a unit such
    /// as "µm" is read by its English name; otherwise a confidently detected source wins; for undetected text
    /// the presence of IPA groups means English, otherwise the script decides.
    static func language(sourceLanguage: String, headword: String, groups: [PronunciationGroup]) -> String? {
        if GreekLetterName.reading(of: headword) != nil || SpokenForm.isUnit(headword) { return "en" }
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
    ///   button labelled UK or US is offered only for those, so it never plays the other accent. When no
    ///   shown accent has its own voice but `hasVoice` says some English voice exists (en-AU, en-IE, or
    ///   only the accent not shown), one unlabelled button reads the spelling with it; the
    ///   transcriptions and tags stay printed.
    /// - `inflection`: the transcriptions of an inflected headword without groups of its own, in learner's
    ///   notation (`InflectedPronunciation`). They are printed beside the buttons, which read the spelling.
    /// - `shown`: the accents word cards show; another accent's tag, transcription and button are left
    ///   out. Accent-less transcriptions and the printed text stay, since their accent is unknown; a
    ///   shown accent without a transcription keeps its tag and button when it has a voice, and is left
    ///   out without one.
    static func rows(
        language: String,
        groups: [PronunciationGroup],
        printed: String,
        inflection: [PronunciationVariant] = [],
        hasVoice: Bool,
        accents: Set<EnglishAccent> = Set(EnglishAccent.allCases),
        shown: Set<EnglishAccent> = Set(EnglishAccent.allCases)
    ) -> [ReadingRow] {
        let printedText = printed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEnglish(language) else {
            let button = hasVoice ? ReadingButton(accent: nil) : nil
            guard !printedText.isEmpty || button != nil else { return [] }
            let item = ReadingItem(tag: nil, text: printedText.isEmpty ? nil : printedText, button: button)
            return [ReadingRow(group: 0, label: "", items: [item])]
        }
        let order = accentOrder.filter(shown.contains)
        let voiced = accents.intersection(shown)
        let unlabelled = offersUnlabelledEnglishButton(hasVoice: hasVoice, accents: voiced)
        guard !groups.isEmpty else {
            var items: [ReadingItem] = []
            if !inflection.isEmpty {
                items = Self.items(for: inflection, hasVoice: hasVoice, accents: voiced, order: order)
            } else if !printedText.isEmpty {
                items.append(ReadingItem(tag: nil, text: LearnerIPA.unlabelled(printedText), button: nil))
            }
            if hasVoice, inflection.isEmpty {
                items += order.filter(voiced.contains).map {
                    ReadingItem(tag: $0, text: nil, button: ReadingButton(accent: $0))
                }
            }
            if unlabelled {
                items.append(ReadingItem(tag: nil, text: nil, button: ReadingButton(accent: nil)))
            }
            return items.isEmpty ? [] : [ReadingRow(group: 0, label: "", items: items)]
        }
        var rows: [ReadingRow] = groups.enumerated().compactMap { index, group in
            let items = items(for: LearnerIPA.variants(group.variants), hasVoice: hasVoice, accents: voiced, order: order)
            return items.isEmpty ? nil : ReadingRow(group: index, label: group.label, items: items)
        }
        // The spelling sounds the same for every reading, so one button serves the whole headword. It sits on
        // the first reading's row, kept even when that reading prints nothing in the shown accents, because
        // auto-play reads group 0 and must match a button the card draws.
        if unlabelled {
            let item = ReadingItem(tag: nil, text: nil, button: ReadingButton(accent: nil))
            if let first = rows.first, first.group == 0 {
                rows[0] = ReadingRow(group: 0, label: first.label, items: first.items + [item])
            } else {
                rows.insert(ReadingRow(group: 0, label: groups[0].label, items: [item]), at: 0)
            }
        }
        return rows
    }

    /// Some English voice exists, but none for an accent in `accents` (the shown accents with their own voice).
    static func offersUnlabelledEnglishButton(hasVoice: Bool, accents: Set<EnglishAccent>) -> Bool {
        hasVoice && accents.isEmpty
    }

    /// Accent-less transcriptions are printed once, before the accent buttons; accented ones next to
    /// their own tag. An accent without a transcription keeps its tag and button.
    private static func items(
        for variants: [PronunciationVariant],
        hasVoice: Bool,
        accents: Set<EnglishAccent>,
        order: [EnglishAccent]
    ) -> [ReadingItem] {
        var items: [ReadingItem] = []
        let plain = variants.filter { $0.accent == nil }.map(\.ipa)
        if !plain.isEmpty { items.append(ReadingItem(tag: nil, text: slashed(plain), button: nil)) }
        for accent in order {
            let ipa = variants.filter { $0.accent == accent }.map(\.ipa)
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

    /// The transcription a word read inside a sentence carries.
    ///
    /// Each group's reading for the button's accent is its first transcription in that accent, else
    /// its first accent-less one, else the other accent's, converted to the button's notation. nil
    /// (read the spelling, so the voice's own lexicon decides) when every group gives the same reading,
    /// which covers a single group, and when this group's reading cannot be converted reliably: in a
    /// sentence the transcription only tells apart readings the spelling leaves open ("record").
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

    /// The transcription a reading button speaks: the group's reading for the button's accent, as for
    /// `transcription(groups:group:accent:)`, even when every group shares it, so the headword is
    /// pronounced as the dictionary prints it ("Ibiza" /ɪˈbiːθə/, "Nehru" /ˈnɛːruː/) rather than as the
    /// voice guesses from the spelling. nil when the group has none for that accent, or it cannot be
    /// converted reliably.
    static func buttonTranscription(groups: [PronunciationGroup], group: Int, accent: EnglishAccent?) -> String? {
        guard let accent, groups.indices.contains(group) else { return nil }
        return reading(of: groups[group], accent: accent)
    }

    /// What a reading button speaks: the headword, in the button's accent, from the dictionary's
    /// transcription (`buttonTranscription`). The utterance still reads the spelling when the voice has
    /// not passed its IPA calibration or the transcription has a sound the voice cannot render
    /// (`SpeechUtteranceFactory`). The unlabelled English button reads the spelling with whichever
    /// English voice selection returns.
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
                : buttonTranscription(groups: groups, group: group, accent: button.accent)
        )
    }

    // MARK: Auto-play

    /// Whether a card reads its headword aloud by itself: only when the user chose it, only for an
    /// English word whose readings are known (possibly none), only once the card shows the headword
    /// and its buttons (on a dictionary miss, the selection, from the first frame) and the voice list
    /// has arrived, only once per card, never after the user started or stopped speech on the card
    /// themselves, and never for the demo and rendering aids. The caller records the card as played
    /// only when the controller accepted the request.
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

    /// Whether a sentence card starts reading its passage by itself: only when the user chose it,
    /// never for the aids, once per card, never after the user acted on the card, and only for the
    /// side shown as tappable words with exactly the request's text (`foreignSide` is the side the
    /// request reads, the source under `PassageSpeechPolicy`): the source from the moment the card
    /// shows it, a translation side only once finished.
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

    /// The request auto-play makes: the reading accent's first reading. `accents` and `shown` are as for
    /// `rows`.
    ///
    /// It is exactly the request of a button the card shows, so that button displays the speaking state
    /// and stops it: the reading accent's button, else the other shown accent's when only that one has a
    /// voice, else the unlabelled English button.
    static func autoPlayRequest(
        cardID: UUID,
        headword: String,
        groups: [PronunciationGroup],
        accent: EnglishAccent,
        accents: Set<EnglishAccent> = Set(EnglishAccent.allCases),
        shown: Set<EnglishAccent> = Set(EnglishAccent.allCases)
    ) -> CardSpeechRequest {
        request(cardID: cardID, headword: headword, language: "en", groups: groups, group: 0,
                button: autoPlayButton(accent: accent, accents: accents.intersection(shown)))
    }

    /// The button whose request auto-play sends; `accents` are the shown accents with a voice of their
    /// own, the accents `rows` offers labelled buttons for.
    static func autoPlayButton(accent: EnglishAccent, accents: Set<EnglishAccent>) -> ReadingButton {
        if accents.contains(accent) { return ReadingButton(accent: accent) }
        if let other = accentOrder.first(where: accents.contains) { return ReadingButton(accent: other) }
        return ReadingButton(accent: nil)
    }
}
