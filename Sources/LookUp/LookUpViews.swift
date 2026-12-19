import SwiftUI

/// The text field of both look-ups: Return looks the text up, and a long text wraps.
struct LookUpField: View {
    @Bindable var model: LookUpModel
    var maxLines = 4
    let onSubmit: () -> Void
    let onEdit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Look up a word or type a sentence", text: $model.text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...maxLines)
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
        .onAppear { isFocused = true }
        .onChange(of: model.focusRequest) { isFocused = true }
        .onChange(of: model.text) { onEdit() }
    }
}

/// The look-up field's window: the field with its suggestions. The result card opens directly below it.
struct LookUpBar: View {
    let model: LookUpModel
    let onSubmit: () -> Void
    let onChoose: (String) -> Void
    let onEdit: () -> Void
    let onHeightChange: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LookUpField(model: model, onSubmit: onSubmit, onEdit: onEdit).padding(14)
            if !model.suggestions.isEmpty {
                Divider().padding(.horizontal, 14)
                LookUpSuggestionList(model: model, onChoose: onChoose)
            }
        }
        .frame(width: 360, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in onHeightChange() }
    }
}

struct LookUpSuggestionList: View {
    let model: LookUpModel
    /// The window's sidebar names its list of recent look-ups and marks the one on show; below the look-up
    /// field a clock on each row does.
    var isSidebar = false
    let onChoose: (String) -> Void

    private var header: LocalizedStringKey? {
        switch model.suggestions.first?.kind {
        case .correction: "Did you mean"
        case .recent where isSidebar: "Recent"
        default: nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header {
                Text(header).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
            }
            ForEach(Array(model.suggestions.enumerated()), id: \.element.id) { index, suggestion in
                let isSelected = index == model.selection
                let isOnShow = isSidebar && suggestion.text == model.submitted
                Button { onChoose(suggestion.text) } label: {
                    HStack(spacing: 8) {
                        if suggestion.kind == .recent, !isSidebar {
                            Image(systemName: "clock").font(.caption)
                                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                                .accessibilityLabel(String(localized: "Recent"))
                        }
                        Text(suggestion.text).lineLimit(1).truncationMode(.tail)
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, isSidebar ? 5 : 4)
                    .background(
                        isSelected ? AnyShapeStyle(Color.accentColor) : isOnShow ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: 6)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected || isOnShow ? .isSelected : [])
            }
        }
        .padding(6)
    }
}
