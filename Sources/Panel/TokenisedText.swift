import SwiftUI

/// Lays pieces out like running text: left to right, wrapping at the proposed width, breaking lines
/// only where `TokenFlowLayout.Role` allows and at line breaks. White space collapses at line ends;
/// a piece wider than the line wraps inside itself instead of overflowing.
struct TokenFlowLayout: Layout {
    enum Role: Equatable {
        /// A word or inert text; `breaksBefore` false keeps it on the line of the piece before it.
        case content(breaksBefore: Bool)
        case space
        case lineBreak
    }

    struct RoleKey: LayoutValueKey {
        static let defaultValue = Role.content(breaksBefore: true)
    }

    var lineSpacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }

    private struct Arrangement {
        var frames: [CGRect]
        var size: CGSize
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        let limit = max(width, 1)
        var frames = Array(repeating: CGRect.zero, count: subviews.count)
        let ideal = subviews.map { $0.sizeThatFits(.unspecified) }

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
            }
        }

        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        var pendingSpace: Int?

        func newLine(fallbackHeight: CGFloat) {
            y += (lineHeight > 0 ? lineHeight : fallbackHeight) + lineSpacing
            x = 0
            lineHeight = 0
            pendingSpace = nil
        }

        for cluster in clusters {
            let first = cluster[0]
            switch subviews[first][RoleKey.self] {
            case .lineBreak:
                frames[first] = CGRect(x: x, y: y, width: 0, height: 0)
                newLine(fallbackHeight: ideal[first].height)
                continue
            case .space:
                frames[first] = CGRect(x: x, y: y, width: 0, height: 0)
                if x > 0 { pendingSpace = first }
                continue
            case .content:
                break
            }

            let spaceWidth = pendingSpace.map { ideal[$0].width } ?? 0
            let clusterWidth = cluster.reduce(0) { $0 + ideal[$1].width }
            if x > 0, x + spaceWidth + clusterWidth > limit {
                newLine(fallbackHeight: 0)
            } else if let space = pendingSpace {
                frames[space] = CGRect(x: x, y: y, width: spaceWidth, height: ideal[space].height)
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
                x += size.width
                widest = max(widest, x)
                lineHeight = max(lineHeight, size.height)
            }
        }
        let height = y + lineHeight
        let usedWidth = width.isFinite ? width : widest
        return Arrangement(frames: frames, size: CGSize(width: usedWidth, height: max(height, 0)))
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

    @Environment(\.recordTokenHighlight) private var recordTokenHighlight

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
            TokenFlowLayout {
                ForEach(Array(pieces.enumerated()), id: \.offset) { _, piece in
                    pieceView(piece, highlighted: highlighted)
                        .layoutValue(key: TokenFlowLayout.RoleKey.self, value: role(of: piece))
                }
            }
            .font(style == .source ? .callout : .body)
            .textSelection(.disabled)
            .recordSpeechSelfTestFrame(side.side == .source ? .sourceLine : nil)
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .recordSpeechSelfTestFrame(.caption)
            }
        }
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
