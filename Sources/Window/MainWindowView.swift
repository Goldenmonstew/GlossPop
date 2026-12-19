import SwiftUI

struct MainWindowView: View {
    let input: LookUpModel
    let result: PanelModel
    let onSubmit: () -> Void
    let onChoose: (String) -> Void
    let onEdit: () -> Void
    let onAction: (CardAction) -> Void
    let onResultEvent: (ResultCardEvent) -> Void
    let onTurnOnCopiedText: () -> Void
    let openVocabulary: () -> Void
    let openSettings: () -> Void
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 150, ideal: 200, max: 320)
                .toolbar(removing: .sidebarToggle)   // the one below is there on every macOS
        } detail: {
            VStack(spacing: 0) {
                searchField
                if result.hasContent {
                    ResultPage(model: result, onAction: onAction, onResultEvent: onResultEvent)
                } else {
                    EmptyPage(onTurnOnCopiedText: onTurnOnCopiedText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 340, maxHeight: .infinity, alignment: .top)
        }
        .frame(minWidth: 560, minHeight: 380)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                let title = columns == .detailOnly ? String(localized: "Show Sidebar") : String(localized: "Hide Sidebar")
                Button { withAnimation { columns = columns == .detailOnly ? .all : .detailOnly } } label: {
                    Label(title, systemImage: "sidebar.leading")
                }
                .help(title)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button(action: openVocabulary) { Label("Vocabulary", systemImage: "books.vertical") }
                    .help(String(localized: "Vocabulary"))
                Button(action: openSettings) { Label("Settings…", systemImage: "gearshape") }
                    .help(String(localized: "Settings…"))
            }
        }
    }

    private var searchField: some View {
        LookUpField(model: input, maxLines: 6, onSubmit: onSubmit, onEdit: onEdit)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .frame(maxWidth: ResultPage.readingWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ResultPage.margin)
            .padding(.vertical, 12)
    }

    private var sidebar: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LookUpSuggestionList(model: input, isSidebar: true, onChoose: onChoose)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)   // an empty list keeps the column's width
            }
            .onChange(of: input.selectedText) {
                if let text = input.selectedText { proxy.scrollTo(text) }
            }
        }
        .overlay {
            if input.suggestions.isEmpty {
                Text("Your recent look-ups appear here")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
    }
}

/// A result at reading size: the headword stays in view, the rest scrolls, and the buttons sit below.
struct ResultPage: View {
    static let readingWidth: CGFloat = 680
    static let margin: CGFloat = 20

    let model: PanelModel
    let onAction: (CardAction) -> Void
    let onResultEvent: (ResultCardEvent) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let headword = model.pinnedHeadword {
                column {
                    PinnedWordCardHeadword(model: model, headword: headword, onResultEvent: onResultEvent)
                }
                .padding(.vertical, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    column { ResultCardContent(model: model, onResultEvent: onResultEvent) }
                        .lineSpacing(3)
                        .padding(.vertical, 8)
                }
                .onChange(of: model.comparisonState) {
                    guard model.comparisonState != .none else { return }
                    DispatchQueue.main.async { proxy.scrollTo("comparison", anchor: .top) }
                }
            }
            .id(model.context?.cardID)   // each result starts at its top
            Divider()
            ResultCardFooter(model: model, onAction: onAction, onResultEvent: onResultEvent)
                .padding(.horizontal, Self.margin)
                .padding(.vertical, 8)
        }
        .environment(\.cardStyle, .page)
    }

    private func column<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: Self.readingWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Self.margin)
    }
}

/// What the window shows before the first look-up, with the one setting that changes how it is used.
private struct EmptyPage: View {
    let onTurnOnCopiedText: () -> Void
    @AppStorage(CopiedTextConfig.key) private var looksUpCopiedText = false

    var body: some View {
        ContentUnavailableView {
            Label("Look Up a Word or Sentence", systemImage: "character.book.closed")
        } description: {
            if looksUpCopiedText {
                Text("Type it above, or copy it in any app and switch back here.")
            } else {
                Text("Type or paste it above, in either of your languages.")
            }
        } actions: {
            VStack(spacing: 6) {
                Toggle("Look up copied text when I switch to this window", isOn: $looksUpCopiedText)
                Text(CopiedTextConfig.explanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 420)
        }
        .onChange(of: looksUpCopiedText) { if looksUpCopiedText { onTurnOnCopiedText() } }
    }
}
