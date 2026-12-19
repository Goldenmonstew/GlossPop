import SwiftUI

/// Lays pieces out like running text: left to right, wrapping at the proposed width, breaking lines
/// only where `TokenFlowLayout.Role` allows and at line breaks. White space collapses at line ends;
/// a piece wider than the line wraps inside itself instead of overflowing.
///
/// With `collapse`, text running past `Collapse.threshold` lines shows only its first
/// `Collapse.visibleLines` lines, ending in the ellipsis and the toggle; expanded, the toggle follows
/// the last piece. Text that fits shows neither.
struct TokenFlowLayout: Layout {
    enum Role: Equatable {
        /// A word or inert text; `breaksBefore` false keeps it on the line of the piece before it.
        case content(breaksBefore: Bool)
        case space
        case lineBreak
        /// Ends the last visible line of collapsed text.
        case ellipsis
        /// Collapses or expands the text.
        case toggle
    }

    struct RoleKey: LayoutValueKey {
        static let defaultValue = Role.content(breaksBefore: true)
    }

    struct Collapse: Equatable {
        var threshold: Int
        var visibleLines: Int
        var isExpanded: Bool

        /// The source line above a translation: a long source would push the translation down, and
        /// the reader has the source in front of them already.
        static func source(isExpanded: Bool) -> Collapse {
            Collapse(threshold: 3, visibleLines: 2, isExpanded: isExpanded)
        }
    }

    var lineSpacing: CGFloat = 2
    var collapse: Collapse?

    /// Hidden pieces are placed this far above the text, outside any window or scroll view.
    private static let hiddenOffset: CGFloat = -100_000
    private static let toggleGap: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            let hidden = arrangement.hidden.contains(index)
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + (hidden ? Self.hiddenOffset : frame.minY)),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private struct Arrangement {
        var frames: [CGRect]
        var size: CGSize
        var hidden: Set<Int>
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        let limit = max(width, 1)
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        var lines = Array(repeating: 0, count: subviews.count)
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
        let ellipsis = subviews.indices.first { subviews[$0][RoleKey.self] == .ellipsis }
        let toggle = subviews.indices.first { subviews[$0][RoleKey.self] == .toggle }
        let accessories = Set([ellipsis, toggle].compactMap { $0 })

        // Clusters: runs of pieces the line must not break inside.
        var clusters: [[Int]] = []
        for index in subviews.indices {
            switch subviews[index][RoleKey.self] {
            case .content(let breaksBefore):
                if !breaksBefore, let last = clusters.last?.last,
                   case .content = subviews[last][RoleKey.self] {
                    clusters[clusters.count - 1].append(index)
                } else {
                    clusters.append([index])
                }
            case .space, .lineBreak:
                clusters.append([index])
            case .ellipsis, .toggle:
                continue
            }
        }

        var x: CGFloat = 0
        var y: CGFloat = 0
        var line = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        var pendingSpace: Int?

        func newLine(fallbackHeight: CGFloat) {
            y += (lineHeight > 0 ? lineHeight : fallbackHeight) + lineSpacing
            x = 0
            line += 1
            lineHeight = 0
            pendingSpace = nil
        }

        for cluster in clusters {
            let first = cluster[0]
            switch subviews[first][RoleKey.self] {
            case .lineBreak:
                frames[first] = CGRect(x: x, y: y, width: 0, height: 0)
                lines[first] = line
                newLine(fallbackHeight: ideal[first].height)
                continue
            case .space:
                frames[first] = CGRect(x: x, y: y, width: 0, height: 0)
                lines[first] = line
                if x > 0 { pendingSpace = first }
                continue
            case .content, .ellipsis, .toggle:
                break
            }

            let spaceWidth = pendingSpace.map { ideal[$0].width } ?? 0
            let clusterWidth = cluster.reduce(0) { $0 + ideal[$1].width }
            if x > 0, x + spaceWidth + clusterWidth > limit {
                newLine(fallbackHeight: 0)
            } else if let space = pendingSpace {
                frames[space] = CGRect(x: x, y: y, width: spaceWidth, height: ideal[space].height)
                lines[space] = line
                x += spaceWidth
                lineHeight = max(lineHeight, ideal[space].height)
            }
            pendingSpace = nil

            for index in cluster {
                var size = ideal[index]
                if x > 0, x + size.width > limit {
                    newLine(fallbackHeight: 0)   // a cluster wider than the line breaks inside
                }
                if size.width > limit - x {
                    size = subviews[index].sizeThatFits(ProposedViewSize(width: limit - x, height: nil))
                    size.width = min(size.width, limit - x)
                }
                frames[index] = CGRect(x: x, y: y, width: size.width, height: size.height)
                lines[index] = line
                x += size.width
                widest = max(widest, x)
                lineHeight = max(lineHeight, size.height)
            }
        }
        var height = y + lineHeight
        var hidden = accessories
        let usedWidth = width.isFinite ? width : widest

        let content = Set(subviews.indices.filter {
            if case .content = subviews[$0][RoleKey.self] { return true }
            return false
        })
        if let collapse, let toggle, let last = content.max(), lines[last] + 1 > collapse.threshold {
            if collapse.isExpanded {
                let size = ideal[toggle]
                let end = frames[last]
                var frame = CGRect(
                    x: end.maxX + Self.toggleGap, y: end.midY - size.height / 2, width: size.width, height: size.height
                )
                if frame.maxX > limit { frame.origin = CGPoint(x: 0, y: height + lineSpacing) }
                frames[toggle] = frame
                hidden.remove(toggle)
                height = max(height, frame.maxY)
            } else {
                let lastLine = max(collapse.visibleLines, 1) - 1
                for index in subviews.indices where !accessories.contains(index) && lines[index] > lastLine {
                    hidden.insert(index)
                }
                var onLine = subviews.indices.filter { !accessories.contains($0) && lines[$0] == lastLine }
                let top = onLine.map { frames[$0].minY }.min() ?? 0
                let rowHeight = onLine.map { frames[$0].height }.max() ?? 0
                let tail = (ellipsis.map { ideal[$0].width } ?? 0) + Self.toggleGap + ideal[toggle].width
                func end(_ pieces: [Int]) -> CGFloat {
                    pieces.filter { content.contains($0) }.map { frames[$0].maxX }.max() ?? 0
                }
                // Drop trailing white space, and trailing pieces until the ellipsis and toggle fit.
                while let piece = onLine.last, !content.contains(piece) || end(onLine) + tail > limit {
                    hidden.insert(piece)
                    onLine.removeLast()
                }
                var x = end(onLine)
                if let ellipsis {
                    let size = ideal[ellipsis]
                    frames[ellipsis] = CGRect(x: x, y: top, width: size.width, height: size.height)
                    hidden.remove(ellipsis)
                    x += size.width
                }
                let size = ideal[toggle]
                frames[toggle] = CGRect(
                    x: x + Self.toggleGap, y: top + max(rowHeight - size.height, 0) / 2,
                    width: size.width, height: size.height
                )
                hidden.remove(toggle)
                height = top + max(rowHeight, size.height)
            }
        }
        return Arrangement(frames: frames, size: CGSize(width: usedWidth, height: max(height, 0)), hidden: hidden)
    }
}

struct TokenHighlightRead {
    let state: SpeechState<CardSpeechID>?
    let cardID: UUID
    let side: PassageSide
    let passageText: String?
    let tokenisedText: String
    let run: Int?
}

private struct TokenHighlightReadKey: EnvironmentKey {
    static let defaultValue: (@MainActor (TokenHighlightRead) -> Void)? = nil
}

extension EnvironmentValues {
    var recordTokenHighlight: (@MainActor (TokenHighlightRead) -> Void)? {
        get { self[TokenHighlightReadKey.self] }
        set { self[TokenHighlightReadKey.self] = newValue }
    }
}

/// Text whose words are buttons: tapping one reads it, and the word being spoken is highlighted
/// without changing the layout.
struct TokenisedTextView: View {
    enum Style {
        /// The source line above the translation: a quieter control surface.
        case source
        /// The translation itself, keeping its typography.
        case translation
    }

    let side: TokenisedSide
    let cardID: UUID
    let style: Style
    let speech: SpeechController<CardSpeechID>?
    /// The text the footer passage request reads; its spoken ranges index this string.
    let passageText: String?
    let caption: String?
    let onTap: (Int) -> Void
    /// Shortens long text to its first lines behind a toggle; nil always shows all of it.
    var collapse: TokenFlowLayout.Collapse?
    var onToggleCollapse: () -> Void = {}

    @Environment(\.recordTokenHighlight) private var recordTokenHighlight
    @Environment(\.cardStyle) private var cardStyle

    private var baseStyle: HierarchicalShapeStyle { style == .source ? .secondary : .primary }

    private var highlightedRun: Int? {
        let state = speech?.state
        let run = state.flatMap {
            SentenceSpeech.highlightedRun(state: $0, cardID: cardID, side: side, passageText: passageText)
        }
        recordTokenHighlight?(TokenHighlightRead(
            state: state, cardID: cardID, side: side.side,
            passageText: passageText, tokenisedText: side.text, run: run
        ))
        return run
    }

    var body: some View {
        let pieces = SentenceSpeech.pieces(of: side.runs)
        let highlighted = highlightedRun
        VStack(alignment: .leading, spacing: 3) {
            TokenFlowLayout(collapse: collapse) {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    pieceView(piece, highlighted: highlighted)
                        .layoutValue(key: TokenFlowLayout.RoleKey.self, value: role(of: piece))
                }
                if let collapse {
                    Text("…")
                        .foregroundStyle(baseStyle)
                        .accessibilityHidden(true)
                        .layoutValue(key: TokenFlowLayout.RoleKey.self, value: .ellipsis)
                    collapseToggle(isExpanded: collapse.isExpanded)
                        .layoutValue(key: TokenFlowLayout.RoleKey.self, value: .toggle)
                }
            }
            .font(style == .source ? cardStyle.callout : cardStyle.body)
            .textSelection(.disabled)
            .recordSpeechSelfTestFrame(side.side == .source ? .sourceLine : nil)
            if let caption {
                Text(caption).font(cardStyle.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .recordSpeechSelfTestFrame(.caption)
            }
        }
    }

    private func collapseToggle(isExpanded: Bool) -> some View {
        let label = isExpanded
            ? String(localized: "Show less of the source")
            : String(localized: "Show the whole source")
        return Button(action: onToggleCollapse) {
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    private func role(of piece: TokenPiece) -> TokenFlowLayout.Role {
        switch piece.kind {
        case .space: return .space
        case .lineBreak: return .lineBreak
        case .word, .text: return .content(breaksBefore: piece.breaksBefore)
        }
    }

    @ViewBuilder private func pieceView(_ piece: TokenPiece, highlighted: Int?) -> some View {
        switch piece.kind {
        case .word(let run):
            let isOn = run == highlighted
            Button {
                onTap(run)
            } label: {
                Text(piece.text)
                    .foregroundStyle(isOn ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(baseStyle))
                    // Drawn behind the word without taking space, so highlighting never reflows.
                    .background(
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor.opacity(isOn ? 0.18 : 0))
                            .padding(.horizontal, -2)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(String(localized: "Listen"))
            .recordSpeechSelfTestFrame(.token(side: side.side, run: run))
        case .text, .space, .lineBreak:
            Text(piece.kind == .lineBreak ? " " : piece.text)
                .foregroundStyle(baseStyle)
                .accessibilityHidden(true)
        }
    }
}
