import SwiftUI

extension EnglishAccent {
    /// The short tag printed before a transcription, as dictionaries in the UI language print it.
    var shortTag: String {
        switch self {
        case .british: return String(localized: "UK")
        case .american: return String(localized: "US")
        }
    }

    var listenTitle: String {
        switch self {
        case .british: return String(localized: "Listen — British")
        case .american: return String(localized: "Listen — American")
        }
    }
}

/// A speaker icon that toggles one request. Shows a stop icon while its request is speaking.
struct SpeakerButton: View {
    let isSpeaking: Bool
    /// What the button does when idle, in words ("Listen — British").
    let title: String
    var size: CGFloat = 20
    let action: () -> Void

    private var label: String { isSpeaking ? String(localized: "Stop") : title }

    var body: some View {
        Button(action: action) {
            Image(systemName: isSpeaking ? "stop.circle" : "speaker.wave.2")
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSpeaking ? Color.accentColor : .secondary)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Headword pronunciations with their speaker buttons, built from `HeadwordReadings.rows`.
struct HeadwordReadingsView: View {
    @Environment(\.cardStyle) private var cardStyle
    let rows: [ReadingRow]
    let cardID: UUID
    let headword: String
    let language: String
    let groups: [PronunciationGroup]
    let speech: SpeechController<CardSpeechID>?
    let onSpeak: (CardSpeechRequest) -> Void

    /// One unlabelled row can sit on the headword's line when it fits.
    var fitsBesideHeadword: Bool { rows.count == 1 && rows[0].label.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                VStack(alignment: .leading, spacing: 1) {
                    if !row.label.isEmpty {
                        Text(row.label).font(cardStyle.caption).italic().foregroundStyle(.secondary)
                    }
                    // Accents side by side when they fit the card, one per line otherwise.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) { items(of: row) }
                        VStack(alignment: .leading, spacing: 2) { items(of: row) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func items(of row: ReadingRow) -> some View {
        ForEach(Array(row.items.enumerated()), id: \.offset) { _, item in
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                if let tag = item.tag {
                    Text(tag.shortTag).font(cardStyle.caption).foregroundStyle(.secondary)
                }
                if let text = item.text {
                    Text(text).font(cardStyle.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let button = item.button {
                    speakerButton(button, group: row.group)
                }
            }
        }
    }

    private func speakerButton(_ button: ReadingButton, group: Int) -> some View {
        let request = HeadwordReadings.request(
            cardID: cardID, headword: headword, language: language,
            groups: groups, group: group, button: button
        )
        return SpeakerButton(
            isSpeaking: speech?.isSpeaking(request.id) ?? false,
            title: button.accent?.listenTitle ?? String(localized: "Listen"),
            size: 16
        ) {
            onSpeak(request)
        }
        .font(cardStyle.callout)
        .recordSpeechSelfTestFrame(.reading(group: group, accent: button.accent))
    }
}

/// The headword line and its speaker buttons, shared by both word card layouts.
struct PinnedWordCardHeadword: View {
    let model: PanelModel
    let headword: WordCardHeadword
    let onResultEvent: (ResultCardEvent) -> Void
    @Environment(\.cardStyle) private var cardStyle

    /// Wait for the pronunciation groups before replacing the printed pronunciation with reading rows.
    var readings: HeadwordReadingsView? {
        guard let context = model.context, let groups = model.pronunciationGroups,
              let spoken = model.spokenHeadword else { return nil }
        guard let language = HeadwordReadings.language(
            sourceLanguage: context.sourceLanguage, headword: spoken, groups: groups
        ) else { return nil }
        let rows = HeadwordReadings.rows(
            language: language,
            groups: groups,
            printed: headword.pronunciation,
            inflection: model.inflection,
            hasVoice: model.speech?.canSpeak(language: language) ?? false,
            accents: HeadwordReadings.labelledAccents(in: model.speech?.voices ?? []),
            shown: model.accentDisplay().shownAccents
        )
        guard !rows.isEmpty else { return nil }
        return HeadwordReadingsView(
            rows: rows, cardID: context.cardID, headword: spoken, language: language,
            groups: groups, speech: model.speech
        ) { request in
            onResultEvent(.toggleSpeech(request))
        }
    }

    /// The pronunciation printed beside the headword when no reading rows replace it: the entry's own
    /// text until the readings are known. Known readings that leave no rows had nothing in the accents
    /// the card shows, so the entry's text would print a hidden accent ("AmE …" on a British-only card).
    var printedPronunciation: String {
        guard let groups = model.pronunciationGroups, !groups.isEmpty, readings == nil else {
            return LearnerIPA.labelled(headword.pronunciation)
        }
        return ""
    }

    var body: some View {
        HeadwordHeader(headword: headword.text, pronunciation: printedPronunciation, readings: readings)
            .textSelection(.enabled)
            .cardWidth(cardStyle)
    }
}

/// The headword line of a dictionary section: the headword with its printed pronunciation, or with
/// reading rows when the result card supplies them.
struct HeadwordHeader: View {
    @Environment(\.cardStyle) private var cardStyle
    let headword: String
    let pronunciation: String
    var readings: HeadwordReadingsView?

    var body: some View {
        if let readings, !readings.rows.isEmpty {
            if readings.fitsBesideHeadword {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        headwordText
                        readings
                    }
                    stacked(readings)
                }
            } else {
                stacked(readings)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                headwordText
                if !pronunciation.isEmpty {
                    Text(pronunciation).font(cardStyle.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func stacked(_ readings: HeadwordReadingsView) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            headwordText
            readings
        }
    }

    @ViewBuilder private var headwordText: some View {
        if !headword.isEmpty { Text(headword).font(cardStyle.headword).bold() }
    }
}
