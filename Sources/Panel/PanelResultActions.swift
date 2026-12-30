import AppKit
import Foundation

struct PanelRequestContext: Equatable, Sendable {
    let cardID: UUID
    let source: String
    let kind: InputKind
    let sourceLanguage: String
    let targetLanguage: String
    /// The recogniser's guess at the source language when it was not confident enough to report one
    /// (`sourceLanguage` is "auto"). It only chooses the voice for the source text; routing, vocabulary
    /// and subtitles keep "auto".
    var likelySourceLanguage: String? = nil
    /// Typed in the reader's own language in the look-up window: the model offers several ways to say it
    /// instead of analysing its grammar.
    var asksForWordings = false
    /// A word or phrase of the reader's own language: the card offers to compare its translations.
    var offersComparison = false
    /// What the card says first when it shows something other than the selection.
    var sourceNote: String? = nil
}

struct PanelResultPayload: Equatable, Sendable {
    let cardID: UUID
    let copyText: String
    let vocabularyDraft: VocabularyDraft?
}

enum ResultCardEvent: Equatable, Sendable {
    case copy(cardID: UUID)
    /// One of the offered wordings, rather than the card's main result.
    case copyWording(cardID: UUID, text: String)
    case setSaved(cardID: UUID, saved: Bool)
    /// A speaker button: stop the request if it is speaking, otherwise speak it.
    case toggleSpeech(CardSpeechRequest)
    /// A word of the tokenised side: stop it if it is speaking, otherwise read it in context.
    case tapWord(cardID: UUID, side: PassageSide, run: Int)
    /// The footer link: open the card's Cambridge Dictionary page in the browser.
    case openDictionary(cardID: UUID)
    /// Show a long source line in full, or its first lines again.
    case toggleSource(cardID: UUID)
    /// One of the spellings offered for a word the dictionary does not have.
    case lookUp(cardID: UUID, text: String)
}

enum PanelResultActionOutcome: Equatable {
    case ignored
    case copied
    case saved(Bool)
}

enum PanelResultActionError: LocalizedError, Equatable {
    case copyFailed
    case clipboardRestoreFailed
    case openDictionaryFailed

    var errorDescription: String? {
        switch self {
        case .copyFailed:
            return String(localized: "The result could not be copied.")
        case .clipboardRestoreFailed:
            return String(
                localized: "The previous clipboard contents could not be restored."
            )
        case .openDictionaryFailed:
            return String(localized: "The page could not be opened in your browser.")
        }
    }
}

enum PanelResultActionBuilder {
    static func word(
        context: PanelRequestContext,
        systemEntry: SystemDictionary.Entry?,
        aiEntry: DictionaryEntry?
    ) -> PanelResultPayload? {
        guard context.kind == .word || context.kind == .phrase else { return nil }
        let copyText = firstNonEmpty(
            systemEntry.flatMap { firstNonEmpty($0.body, $0.headword) },
            aiEntry.flatMap(aiCopyText)
        )
        guard let copyText else { return nil }

        return PanelResultPayload(
            cardID: context.cardID,
            copyText: copyText,
            vocabularyDraft: VocabularyDraft(
                term: context.source,
                languagePair: VocabularyLanguagePair(
                    sourceLanguage: context.sourceLanguage,
                    targetLanguage: context.targetLanguage
                ),
                systemEntry: systemEntry.map(VocabularySystemSnapshot.init),
                aiEntry: aiEntry.map(VocabularyAISnapshot.init)
            )
        )
    }

    static func plain(
        context: PanelRequestContext,
        text: String,
        allowsVocabulary: Bool
    ) -> PanelResultPayload? {
        guard let copyText = firstNonEmpty(text) else { return nil }
        let canSave = allowsVocabulary && (context.kind == .word || context.kind == .phrase)
        let draft: VocabularyDraft? = canSave
            ? VocabularyDraft(
                term: context.source,
                languagePair: VocabularyLanguagePair(
                    sourceLanguage: context.sourceLanguage,
                    targetLanguage: context.targetLanguage
                ),
                systemEntry: nil,
                aiEntry: VocabularyAISnapshot(
                    headword: context.source,
                    pronunciation: "",
                    senses: [
                        VocabularySense(
                            partOfSpeech: "",
                            definition: "",
                            translation: copyText,
                            register: "",
                            examples: [],
                            synonyms: []
                        ),
                    ],
                    idioms: []
                )
            )
            : nil
        return PanelResultPayload(
            cardID: context.cardID,
            copyText: copyText,
            vocabularyDraft: draft
        )
    }

    static func enrichmentDraft(
        existing: VocabularyEntry,
        with draft: VocabularyDraft
    ) -> VocabularyDraft? {
        let systemEntry = existing.systemEntry == nil ? draft.systemEntry : nil
        let aiEntry = existing.aiEntry == nil ? draft.aiEntry : nil
        guard systemEntry != nil || aiEntry != nil else { return nil }
        return VocabularyDraft(
            term: existing.term,
            languagePair: existing.languagePair,
            systemEntry: systemEntry,
            aiEntry: aiEntry
        )
    }

    private static func aiCopyText(_ entry: DictionaryEntry) -> String? {
        for sense in entry.senses {
            if let value = firstNonEmpty(sense.translation, sense.definition) {
                return value
            }
        }
        for idiom in entry.idioms {
            if let value = firstNonEmpty(idiom.meaning, idiom.phrase) {
                return value
            }
        }
        return nil
    }

    private static func firstNonEmpty(_ values: String?...) -> String? {
        values.lazy.compactMap { value in
            guard let value else { return nil }
            return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : value
        }.first
    }
}

@MainActor
enum PanelResultActionPerformer {
    static func perform(
        _ event: ResultCardEvent,
        currentCardID: UUID?,
        currentCopyText: String?,
        currentVocabularyDraft: VocabularyDraft?,
        vocabularyStore: VocabularyStore,
        pasteboard: NSPasteboard = .general,
        snapshotContents: (NSPasteboard) -> PasteboardSnapshot? = { PasteboardSnapshot($0) },
        writeString: ((String, NSPasteboard) -> Bool)? = nil,
        restoreContents: ((NSPasteboard) -> Bool)? = nil
    ) throws -> PanelResultActionOutcome {
        guard event.cardID == currentCardID else { return .ignored }

        switch event {
        case .copy, .copyWording:
            var copyText = currentCopyText
            if case let .copyWording(_, wording) = event { copyText = wording }
            guard let text = copyText else { return .ignored }
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PanelResultActionError.copyFailed
            }
            let previousContents = snapshotContents(pasteboard)
            pasteboard.clearContents()
            let didWrite = writeString?(text, pasteboard)
                ?? pasteboard.setString(text, forType: .string)
            guard didWrite else {
                if let previousContents {
                    let didRestore = restoreContents?(pasteboard)
                        ?? previousContents.restore(to: pasteboard)
                    guard didRestore else {
                        throw PanelResultActionError.clipboardRestoreFailed
                    }
                }
                throw PanelResultActionError.copyFailed
            }
            return .copied

        case let .setSaved(_, saved):
            guard let draft = currentVocabularyDraft else { return .ignored }
            if saved {
                _ = try vocabularyStore.upsert(draft)
            } else {
                _ = try vocabularyStore.remove(
                    term: draft.term,
                    languagePair: draft.languagePair
                )
            }
            return .saved(
                vocabularyStore.contains(
                    term: draft.term,
                    languagePair: draft.languagePair
                )
            )

        case .toggleSpeech, .tapWord, .openDictionary, .toggleSource, .lookUp:
            // Speech belongs to the speech controller, the link to `openDictionary`, the source line
            // and the offered spellings to the card, not to the clipboard and vocabulary actions.
            return .ignored
        }
    }

    /// Opens the current card's dictionary page with `open`. Returns false, opening nothing, for another
    /// card or a card without a link; throws when `open` fails. `open` has no default, so a test can never
    /// reach a real browser.
    static func openDictionary(_ cardID: UUID, currentCardID: UUID?, link: URL?, open: (URL) -> Bool) throws -> Bool {
        guard cardID == currentCardID, let link else { return false }
        guard open(link) else { throw PanelResultActionError.openDictionaryFailed }
        return true
    }
}

struct PasteboardSnapshot {
    private struct Value {
        let type: NSPasteboard.PasteboardType
        let data: Data
    }

    private let items: [[Value]]

    init?(_ pasteboard: NSPasteboard) {
        guard let pasteboardItems = pasteboard.pasteboardItems else { return nil }
        var captured: [[Value]] = []
        for item in pasteboardItems {
            var values: [Value] = []
            for type in item.types {
                guard let data = item.data(forType: type) else {
                    return nil
                }
                values.append(Value(type: type, data: data))
            }
            captured.append(values)
        }
        items = captured
    }

    func restore(to pasteboard: NSPasteboard) -> Bool {
        var restored: [NSPasteboardItem] = []
        for values in items {
            let item = NSPasteboardItem()
            for value in values {
                guard item.setData(value.data, forType: value.type) else {
                    return false
                }
            }
            restored.append(item)
        }
        pasteboard.clearContents()
        return restored.isEmpty || pasteboard.writeObjects(restored)
    }
}

extension ResultCardEvent {
    var cardID: UUID {
        switch self {
        case let .copy(cardID), let .copyWording(cardID, _), let .setSaved(cardID, _), let .openDictionary(cardID), let .toggleSource(cardID):
            return cardID
        case let .toggleSpeech(request):
            return request.id.cardID
        case let .tapWord(cardID, _, _), let .lookUp(cardID, _):
            return cardID
        }
    }
}
