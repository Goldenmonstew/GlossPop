import AppKit
import Observation
import SwiftUI

@MainActor
@Observable
final class LookUpModel {
    var text = ""
    /// Changes each time the panel opens, to put the insertion point back in the field.
    var focusRequest = 0
    private(set) var suggestions: [LookUpSuggestion] = []
    private(set) var selection: Int?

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

/// The search field with its suggestions. The result card opens directly below it.
struct LookUpBar: View {
    @Bindable var model: LookUpModel
    let onSubmit: () -> Void
    let onChoose: (String) -> Void
    let onEdit: () -> Void
    let onHeightChange: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            if !model.suggestions.isEmpty {
                Divider().padding(.horizontal, 14)
                LookUpSuggestionList(suggestions: model.suggestions, selection: model.selection, onChoose: onChoose)
            }
        }
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in onHeightChange() }
        .onAppear { isFocused = true }
        .onChange(of: model.focusRequest) { isFocused = true }
        .onChange(of: model.text) { onEdit() }
    }

    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Look up a word or type a sentence", text: $model.text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($isFocused)
                .onSubmit(onSubmit)
            if !model.text.isEmpty {
                Button {
                    model.text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(String(localized: "Clear"))
                .accessibilityLabel(String(localized: "Clear"))
            }
        }
        .font(.title3)
        .padding(14)
    }
}

struct LookUpSuggestionList: View {
    let suggestions: [LookUpSuggestion]
    let selection: Int?
    let onChoose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if suggestions.first?.kind == .correction {
                Text("Did you mean").font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
            }
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                let isSelected = index == selection
                Button { onChoose(suggestion.text) } label: {
                    HStack(spacing: 8) {
                        if suggestion.kind == .recent {
                            Image(systemName: "clock").font(.caption)
                                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                                .accessibilityLabel(String(localized: "Recent"))
                        }
                        Text(suggestion.text).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(isSelected ? Color.accentColor : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(6)
    }
}

/// A borderless panel refuses key status by default; the search field needs it to receive typing.
private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The look-up window. Like the result card it never activates GlossPop: it takes the keyboard while it
/// is open and gives it back to the app underneath when it closes. Its event monitors exist only while
/// it is visible.
@MainActor
final class LookUpPanelController {
    let model = LookUpModel()
    var onSubmit: ((String) -> Void)?
    var onClose: (() -> Void)?
    var onMove: (() -> Void)?
    /// The text no longer matches the card below it.
    var onEdit: (() -> Void)?
    var recents: () -> [LookUpSuggestion] = { [] }
    var languages: () -> [String] = { [] }
    var suggestionSource: any LookUpSuggestionSource = SystemSuggestionSource()

    private(set) var window: NSPanel?
    private var hosting: NSView?
    private var monitors: [Any] = []
    private var suggesting: Task<Void, Never>?
    /// The text whose card is showing, so that putting it in the field does not count as typing.
    private var submitted: String?

    var isVisible: Bool { window?.isVisible ?? false }

    /// The shortcut opens the window, brings the keyboard back to it, or closes it when it already has it.
    func toggle() {
        if isVisible, window?.isKeyWindow == true { close() } else { show() }
    }

    /// `takesKeyboard` is false only for the demo card, which must not interrupt typing elsewhere.
    func show(takesKeyboard: Bool = true) {
        let window = panelInstance()
        if !isVisible { place(window) }
        window.orderFrontRegardless()
        guard takesKeyboard else { return }
        window.makeKey()
        model.focusRequest &+= 1
        if model.text.isEmpty { model.show(recents()) }
        installMonitors()
        // The previous query stays, selected, so it can be read again or typed over. The field editor
        // exists only after SwiftUI has applied the focus change.
        DispatchQueue.main.async { [weak self] in self?.editor?.selectAll(nil) }
    }

    func close() {
        guard isVisible else { return }
        removeMonitors()
        suggesting?.cancel()
        model.show([])
        submitted = nil
        window?.orderOut(nil)
        onClose?()
    }

    func submit() {
        guard !isComposing else { return }
        lookUp(model.selectedText ?? model.text)
    }

    /// Puts `text` in the field and looks it up.
    func lookUp(_ text: String) {
        guard let query = LookUpPolicy.query(text) else { return }
        suggesting?.cancel()
        submitted = text
        model.text = text
        model.show([])
        onSubmit?(query)
        DispatchQueue.main.async { [weak self] in self?.editor?.moveToEndOfDocument(nil) }
    }

    private func textChanged() {
        guard model.text != submitted else { return }
        submitted = nil
        onEdit?()
        suggesting?.cancel()
        guard isVisible else { return }
        guard !model.text.isEmpty else { return model.show(recents()) }
        // A short pause, so that fast typing does not ask for every letter.
        suggesting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self, self.isVisible else { return }
            self.model.show(self.isComposing ? [] : LookUpSuggestions.suggestions(
                for: self.model.text, languages: self.languages(), source: self.suggestionSource
            ))
        }
    }

    /// Returns whether the arrow was used; otherwise it moves the insertion point as usual.
    private func handleArrow(down: Bool) -> Bool {
        if !model.suggestions.isEmpty {
            model.moveSelection(by: down ? 1 : -1)
            return true
        }
        // Down from the end of the text opens the recent look-ups.
        guard down, let editor, NSMaxRange(editor.selectedRange()) == editor.string.utf16.count else { return false }
        model.show(recents().filter { $0.text != model.text })
        return !model.suggestions.isEmpty
    }

    private var editor: NSTextView? { window?.firstResponder as? NSTextView }

    /// An input method is composing: Esc and clicks on its candidate list belong to it.
    private var isComposing: Bool { editor?.hasMarkedText() ?? false }

    private func panelInstance() -> NSPanel {
        if let window { return window }
        let panel = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 48),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: LookUpBar(
            model: model,
            onSubmit: { [weak self] in self?.submit() },
            onChoose: { [weak self] in self?.lookUp($0) },
            onEdit: { [weak self] in self?.textChanged() },
            // Resizing inside the layout pass that reported the height would re-enter layout.
            onHeightChange: { [weak self] in DispatchQueue.main.async { self?.fitHeight() } }
        ))
        PanelChrome.configure(panel, hosting: host)
        panel.title = String(localized: "Look Up")   // spoken by VoiceOver; a borderless panel shows no title
        hosting = host
        window = panel
        return panel
    }

    /// Centred, a little below the top of the screen with the pointer, which leaves room for the card.
    private func place(_ window: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let height = fittingHeight
        guard let visible = screen?.visibleFrame else { return }
        let top = visible.maxY - (visible.height * 0.15).rounded()
        window.setFrame(
            NSRect(x: (visible.midX - 180).rounded(), y: top - height, width: 360, height: height), display: true
        )
    }

    private var fittingHeight: CGFloat {
        hosting?.layoutSubtreeIfNeeded()
        return max(hosting?.fittingSize.height ?? 0, 44)
    }

    /// Keeps the top edge fixed while the text wraps onto more lines.
    private func fitHeight() {
        guard let window, isVisible else { return }
        let height = fittingHeight
        guard abs(height - window.frame.height) > 0.5 else { return }
        window.setFrame(
            NSRect(x: window.frame.minX, y: window.frame.maxY - height, width: 360, height: height), display: true
        )
        onMove?()
    }

    private func installMonitors() {
        removeMonitors()
        // Global monitors see only other apps' events, so clicks in the field and the card do not close it.
        let outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            guard let self, !self.isComposing else { return }
            self.close()
        }
        let keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            return self.handlesKey(event) ? nil : event
        }
        monitors = [outsideClick, keys].compactMap { $0 }
    }

    /// Whether the window acts on a key press itself instead of leaving it to the text field.
    func handlesKey(_ event: NSEvent) -> Bool {
        guard !isComposing,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        switch event.keyCode {
        case 53:
            close()
            return true
        case 125, 126:
            return handleArrow(down: event.keyCode == 125)
        default:
            return false
        }
    }

    private func removeMonitors() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors = []
    }
}
