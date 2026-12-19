import AppKit
import Observation

@MainActor
@Observable
final class LookUpModel {
    var text = ""
    /// Changes to put the insertion point back in the field.
    var focusRequest = 0
    private(set) var suggestions: [LookUpSuggestion] = []
    private(set) var selection: Int?
    /// The text whose result is showing.
    fileprivate(set) var submitted: String?

    func show(_ suggestions: [LookUpSuggestion]) {
        self.suggestions = suggestions
        selection = nil
    }

    /// Moves through the list; above the first row the typed text is what Return looks up again.
    func moveSelection(by step: Int) {
        guard !suggestions.isEmpty else { return }
        let next = (selection ?? -1) + step
        selection = next < 0 ? nil : min(next, suggestions.count - 1)
    }

    var selectedText: String? { selection.map { suggestions[$0].text } }
}

/// The typing side of a look-up, shared by the look-up field and the window: suggestions while typing,
/// recent look-ups, arrow keys and Return.
@MainActor
final class LookUpInput {
    let model = LookUpModel()
    /// The window holding the field; its field editor says whether an input method is composing.
    weak var window: NSWindow?
    var onSubmit: ((String) -> Void)?
    /// The text no longer matches the result on show.
    var onEdit: (() -> Void)?
    var recents: () -> [LookUpSuggestion] = { [] }
    var languages: () -> [String] = { [] }
    var suggestionSource: any LookUpSuggestionSource = SystemSuggestionSource()

    /// The main window lists the recent look-ups whenever it has nothing to suggest. The look-up field lists
    /// them only while it is empty, or when ↓ asks for them.
    private let alwaysListsRecents: Bool
    private var suggesting: Task<Void, Never>?

    init(alwaysListsRecents: Bool = false) {
        self.alwaysListsRecents = alwaysListsRecents
    }

    /// The field's editor while the insertion point is in the field, not that of any other text.
    var editor: NSTextView? {
        guard let view = window?.firstResponder as? NSTextView, view.isFieldEditor else { return nil }
        return view
    }

    /// An input method is composing: Esc, the arrows, Return and clicks on its candidate list belong to it.
    var isComposing: Bool { editor?.hasMarkedText() ?? false }

    /// Text typed since the last look-up, which nothing but the user may replace.
    var hasUnsentText: Bool { LookUpPolicy.query(model.text) != nil && model.text != model.submitted }

    /// Puts the insertion point in the field, or selects its text to be read again or typed over. The field
    /// editor exists only after SwiftUI has applied the focus change.
    func focus(selectingText: Bool) {
        model.focusRequest &+= 1
        guard selectingText else { return }
        DispatchQueue.main.async { [weak self] in self?.editor?.selectAll(nil) }
    }

    func submit() {
        guard !isComposing else { return }
        lookUp(model.selectedText ?? model.text)
    }

    /// Puts `text` in the field and looks it up.
    func lookUp(_ text: String) {
        guard let query = LookUpPolicy.query(text) else { return }
        suggesting?.cancel()
        model.submitted = text   // set first, so that putting it in the field does not count as typing
        model.text = text
        model.show([])
        onSubmit?(query)
        listRecentsIfKept()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.alwaysListsRecents { self.editor?.selectAll(nil) } else { self.editor?.moveToEndOfDocument(nil) }
        }
    }

    func textChanged() {
        guard model.text != model.submitted else { return }
        model.submitted = nil
        onEdit?()
        suggesting?.cancel()
        guard window?.isVisible == true else { return }
        guard !model.text.isEmpty else { return model.show(recents()) }
        // A short pause, so that fast typing does not ask for every letter.
        suggesting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self, self.window?.isVisible == true else { return }
            self.model.show(self.isComposing ? [] : LookUpSuggestions.suggestions(
                for: self.model.text, languages: self.languages(), source: self.suggestionSource
            ))
            self.listRecentsIfKept()
        }
    }

    /// Lists the recent look-ups where they are always on show and nothing else is listed.
    func listRecentsIfKept() {
        guard alwaysListsRecents, model.suggestions.isEmpty || model.suggestions[0].kind == .recent else { return }
        model.show(recents())
    }

    /// Drops the suggestions and the choice among them, so that Return looks up the text itself.
    func dismissSuggestions() {
        suggesting?.cancel()
        model.show(alwaysListsRecents ? recents() : [])
    }

    /// Returns whether the arrow was used; otherwise it moves the insertion point as usual.
    func handlesArrow(down: Bool) -> Bool {
        let isAtEnd = editor.map { NSMaxRange($0.selectedRange()) == $0.string.utf16.count } ?? false
        guard !model.suggestions.isEmpty else {
            // Down from the end of the text opens the recent look-ups.
            guard down, isAtEnd else { return false }
            model.show(recents().filter { $0.text != model.text })
            return !model.suggestions.isEmpty
        }
        // Where the recent look-ups are always on show, the arrows still move through a text of several lines.
        if alwaysListsRecents, model.selection == nil, model.suggestions[0].kind == .recent, !down || !isAtEnd {
            return false
        }
        model.moveSelection(by: down ? 1 : -1)
        return true
    }

    /// Forgets which text was looked up and empties the list; the text itself stays.
    func reset() {
        suggesting?.cancel()
        model.show([])
        model.submitted = nil
    }
}
