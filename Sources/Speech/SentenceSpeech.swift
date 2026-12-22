import Foundation

/// The side of a translation card whose words can be tapped.
struct TokenisedSide: Equatable, Sendable {
    let side: PassageSide
    /// Language code of `text`.
    let language: String
    /// Exactly the string the footer passage request reads, so spoken ranges index into `runs`.
    let text: String
    let runs: [SentenceRun]
}

/// What the dictionary and the sentence tell us about a word, gathered off the main actor.
struct TokenContext: Equatable, Sendable {
    var partOfSpeech: String?
    /// Headword of the entry the word looks up to ("record" for "records"); nil without an entry.
    var headword: String?
    var groups: [PronunciationGroup]
    var cues: ReadingInContext.Cues? = nil

    static let empty = TokenContext(partOfSpeech: nil, headword: nil, groups: [])

    func group(for word: String) -> PronunciationGroup? {
        guard let headword else { return nil }
        let fallback = ReadingInContext.group(for: word, headword: headword, partOfSpeech: partOfSpeech, in: groups)
        guard let cues else { return fallback }
        return ReadingInContext.chooseGroup(for: word, headword: headword, in: groups, cues: cues, fallback: fallback)
    }
}

/// The reading a tapped word was spoken with, for the request and the caption.
struct TokenReading: Equatable, Sendable {
    let word: String
    /// Label of the reading chosen from context; nil when none was chosen.
    let label: String?
    /// Transcription passed to the synthesiser; nil reads the spelling.
    let transcription: String?
    /// Transcription printed in the caption ("/rɪˈkɔːd/"); nil prints no caption.
    let printed: String?
}

/// One piece of tokenised text as the wrapping layout sees it.
struct TokenPiece: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// A tappable word; `run` indexes the runs.
        case word(run: Int)
        /// Punctuation or other inert text.
        case text
        /// Horizontal white space, dropped at the start and end of a line.
        case space
        /// A line break in the text.
        case lineBreak
    }

    let kind: Kind
    let text: String
    /// Whether the line may break before this piece. Closing punctuation stays with the word before
    /// it and opening punctuation with the word after it.
    let breaksBefore: Bool
}

/// Remembers the runs of the last tokenised text. A hit needs the exact representation, because the
/// runs' ranges are indices into that very string.
struct SentenceRunsCache {
    private var entry: (text: String, language: String, runs: [SentenceRun]?)?

    mutating func runs(
        of text: String,
        language: String,
        compute: (String, String) -> [SentenceRun]? = { SentenceTokens.runs(of: $0, language: $1) }
    ) -> [SentenceRun]? {
        if let entry, entry.language == language, SentenceSpeech.sameRepresentation(entry.text, text) {
            return entry.runs
        }
        let runs = compute(text, language)
        entry = (text, language, runs)
        return runs
    }

    mutating func clear() { entry = nil }
}

/// Pure decisions for tappable words in sentence cards.
enum SentenceSpeech {
    // MARK: Which side

    /// The text to tokenise and its side, or nil when the card shows plain text: only sentence cards,
    /// only the side the footer speaker reads (`PassageSpeechPolicy`: the source), only with a voice
    /// for it. The source is shown while the translation is under way or finished, not on a failed
    /// card; the translation only once it has finished streaming. Right-to-left text stays plain,
    /// because the word layout runs left to right.
    static func tokenisedText(
        kind: InputKind?,
        isWordCard: Bool,
        choice: PassageSpeechPolicy.Choice?,
        source: String,
        translationUnderWay: Bool,
        finishedTranslation: String?,
        hasVoice: Bool
    ) -> (side: PassageSide, language: String, text: String)? {
        guard kind == .sentence, !isWordCard, let choice, hasVoice,
              !isRightToLeft(choice.language) else { return nil }
        let text: String?
        switch choice.side {
        case .source:
            text = translationUnderWay || finishedTranslation != nil ? source : nil
        case .translation:
            text = finishedTranslation
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return (choice.side, choice.language, text)
    }

    // MARK: Layout pieces

    /// Splits runs into layout pieces: words, inert text, spaces and line breaks.
    static func pieces(of runs: [SentenceRun]) -> [TokenPiece] {
        var pieces: [TokenPiece] = []
        for (index, run) in runs.enumerated() {
            switch run.kind {
            case .word:
                let afterOpening = pieces.last.map { $0.kind == .text && $0.breaksBefore } ?? false
                pieces.append(TokenPiece(kind: .word(run: index), text: run.text, breaksBefore: !afterOpening))
            case .separator:
                for chunk in chunks(of: run.text) {
                    switch chunk.kind {
                    case .lineBreak, .space:
                        pieces.append(TokenPiece(kind: chunk.kind, text: chunk.text, breaksBefore: true))
                    default:
                        // Text right after a word closes it; anywhere else it opens what follows.
                        let closes: Bool
                        if case .word = pieces.last?.kind { closes = true } else { closes = false }
                        pieces.append(TokenPiece(kind: .text, text: chunk.text, breaksBefore: !closes))
                    }
                }
            }
        }
        return pieces
    }

    private static func chunks(of separator: String) -> [(kind: TokenPiece.Kind, text: String)] {
        var out: [(kind: TokenPiece.Kind, text: String)] = []
        for character in separator {
            let kind: TokenPiece.Kind
            if character.isNewline {
                kind = .lineBreak
            } else if character.isWhitespace {
                kind = .space
            } else {
                kind = .text
            }
            if kind != .lineBreak, let last = out.last, last.kind == kind {
                out[out.count - 1].text.append(character)
            } else {
                out.append((kind, String(character)))
            }
        }
        return out
    }

    // MARK: Requests and readings

    /// The request a tapped word makes: the word as written, in the side's language and the configured
    /// accent, with the reading's transcription when one was chosen.
    static func tokenRequest(
        cardID: UUID,
        side: TokenisedSide,
        run: Int,
        accent: EnglishAccent,
        reading: TokenReading?
    ) -> CardSpeechRequest? {
        guard side.runs.indices.contains(run), side.runs[run].kind == .word else { return nil }
        let english = HeadwordReadings.isEnglish(side.language)
        return CardSpeechRequest(
            id: .token(card: cardID, word: run),
            text: side.runs[run].text,
            language: english ? "en" : side.language,
            accent: english ? accent : nil,
            transcription: english ? reading?.transcription : nil
        )
    }

    /// The reading of `word` in its sentence: the group chosen from context, whose
    /// transcription comes from `HeadwordReadings.transcription`; a letter or symbol the dictionary files
    /// under its English name, read by that name's single reading; otherwise the spelling is read, and
    /// the caption still prints the transcription when the dictionary has exactly one reading of the
    /// word itself.
    static func reading(word: String, context: TokenContext, accent: EnglishAccent) -> TokenReading {
        let groups = context.groups
        if let group = context.group(for: word),
           let index = groups.firstIndex(of: group) {
            return TokenReading(
                word: word,
                label: group.label.isEmpty ? nil : group.label,
                transcription: HeadwordReadings.transcription(groups: groups, group: index, accent: accent),
                printed: printed(group, accent: accent)
            )
        }
        if groups.count == 1, let headword = context.headword {
            if word.compare(headword, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                return TokenReading(word: word, label: nil, transcription: nil, printed: printed(groups[0], accent: accent))
            }
            // Left to the voice, "μ" comes out as "Greek letter mu".
            if isNamedSymbol(word, headword: headword) {
                return TokenReading(
                    word: word, label: nil,
                    transcription: HeadwordReadings.buttonTranscription(groups: groups, group: 0, accent: accent),
                    printed: printed(groups[0], accent: accent)
                )
            }
        }
        return TokenReading(word: word, label: nil, transcription: nil, printed: nil)
    }

    /// A Greek letter standing on its own in English text, as in a formula, whose headword is its English
    /// name ("μ" under "mu", "Ω" under "ohm").
    static func isNamedSymbol(_ word: String, headword: String) -> Bool {
        GreekLetterName.reading(of: word) != nil
            && InputClassifier.isLatinScript(headword) && headword.allSatisfy(\.isLetter)
    }

    /// The transcriptions of `accent` in a group, else its accent-less ones, else the other accent's.
    static func printed(_ group: PronunciationGroup, accent: EnglishAccent) -> String? {
        let picks: [(PronunciationVariant) -> Bool] = [
            { $0.accent == accent }, { $0.accent == nil }, { $0.accent != accent },
        ]
        for pick in picks {
            let ipa = LearnerIPA.variants(group.variants).filter(pick).map(\.ipa)
            if !ipa.isEmpty { return HeadwordReadings.slashed(ipa) }
        }
        return nil
    }

    /// "record · verb · /rɪˈkɔːd/", or nil when nothing is known about the reading.
    static func caption(_ reading: TokenReading?) -> String? {
        guard let reading, let printed = reading.printed else { return nil }
        return [reading.word, reading.label, printed].compactMap { $0 }.joined(separator: " · ")
    }

    static func isRightToLeft(_ language: String) -> Bool {
        Locale.Language(identifier: language).characterDirection == .rightToLeft
    }

    // MARK: Highlight and staleness

    /// Whether two strings have the same representation, not only canonical equality: indices of one
    /// are valid in the other only then ("Café" precomposed and decomposed compare equal with `==`
    /// but have different indices).
    static func sameRepresentation(_ a: String, _ b: String) -> Bool {
        a.utf8.elementsEqual(b.utf8)
    }

    /// The exact text of the passage request that is being read, kept from the moment it started so
    /// a translation replaced on the same card is not highlighted with the old utterance's ranges.
    /// A toggle that started a passage records its text; a toggle that started a reading records
    /// nothing; a stop keeps the old snapshot, which no longer matters once nothing speaks.
    static func startedPassageText(after request: CardSpeechRequest, isSpeaking: Bool, previous: String?) -> String? {
        guard isSpeaking else { return previous }
        if case .passage = request.id { return request.text }
        return nil
    }

    /// The run to highlight on `side` of `cardID`: the word the passage is speaking, or the tapped
    /// word while it speaks. A passage range is used only when `passageText`, the text of the passage
    /// request that was started (the string the range indexes), still has the tokenised text's exact
    /// representation.
    static func highlightedRun(
        state: SpeechState<CardSpeechID>,
        cardID: UUID,
        side: TokenisedSide,
        passageText: String?
    ) -> Int? {
        guard case .speaking(let id, let range) = state else { return nil }
        switch id {
        case .passage(let card, let spokenSide) where card == cardID && spokenSide == side.side:
            guard let range, let passageText, sameRepresentation(passageText, side.text) else { return nil }
            return SentenceTokens.wordIndex(spoken: range, in: side.runs)
        case .token(let card, let word) where card == cardID:
            return side.runs.indices.contains(word) && side.runs[word].kind == .word ? word : nil
        default:
            return nil
        }
    }

    /// Whether a lookup started for a tap on `text` of `cardID` may still speak: the card and its
    /// tokenised text are unchanged.
    static func acceptsTap(cardID: UUID, text: String, currentCardID: UUID?, current: TokenisedSide?) -> Bool {
        guard currentCardID == cardID, let current else { return false }
        return sameRepresentation(current.text, text)
    }
}

extension TokenContext {
    /// The entry's headword and readings, and the sentence context that may choose a group. A lone Greek
    /// letter is read by its English name (`GreekLetterName`), a place by its own (`PlaceNameReading`), and a
    /// form in -s with its ending (`WrittenForm`). Blocking dictionary and tagger work; call it off the main actor.
    static func lookUp(run: SentenceRun, in text: String, language: String) -> TokenContext {
        if let letter = GreekLetterName.reading(of: run.text) {
            return TokenContext(partOfSpeech: nil, headword: letter.name, groups: [letter.group])
        }
        if let place = PlaceNameReading.groups(for: run, in: text, language: language) {
            return TokenContext(partOfSpeech: "noun", headword: run.text, groups: place)
        }
        return make(run: run, in: text, language: language, form: WrittenForm.lookUp(run.text))
    }

    /// The same once the word has been looked up; `form` is nil without an entry.
    static func make(run: SentenceRun, in text: String, language: String, form: WrittenForm?) -> TokenContext {
        let (tags, cues) = ReadingInContext.taggedContext(
            of: run.range, in: text, language: language, includeCues: (form?.groups.count ?? 0) > 1
        )
        guard let form else {
            return TokenContext(partOfSpeech: tags.partOfSpeech, headword: nil, groups: [])
        }
        if form.isFormInS {
            return TokenContext(
                partOfSpeech: cues.flatMap { ReadingInContext.partOfSpeechOfFormInS(tags, cues: $0) },
                headword: form.headword, groups: form.groups
            )
        }
        let isDoubtful = cues.map(ReadingInContext.isLabelDoubtful) ?? false
        var context = TokenContext(
            partOfSpeech: !isDoubtful && ReadingInContext.choosesReading(tags, headword: form.headword) ? tags.partOfSpeech : nil,
            headword: form.headword,
            groups: form.groups,
            cues: cues
        )
        if let cues, ReadingInContext.isCertainlyNoun(cues), let chosen = context.group(for: run.text) {
            context.groups = ReadingInContext.groups(form.groups, toldApartFrom: chosen)
        }
        return context
    }
}
