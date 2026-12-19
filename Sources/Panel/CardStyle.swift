import SwiftUI

/// Type sizes and width of a result: compact on the card at the pointer, larger on the window's page.
struct CardStyle: Equatable {
    /// nil takes the width on offer.
    var width: CGFloat?
    var headword: Font
    var body: Font
    var callout: Font
    var caption: Font
    var caption2: Font

    static let card = CardStyle(
        width: 332, headword: .title3, body: .body, callout: .callout, caption: .caption, caption2: .caption2
    )
    static let page = CardStyle(
        width: nil, headword: .title, body: .system(size: 16), callout: .system(size: 14),
        caption: .system(size: 12), caption2: .system(size: 11)
    )
}

private struct CardStyleKey: EnvironmentKey {
    static let defaultValue = CardStyle.card
}

extension EnvironmentValues {
    var cardStyle: CardStyle {
        get { self[CardStyleKey.self] }
        set { self[CardStyleKey.self] = newValue }
    }
}

extension View {
    /// The result's fixed width on the card, or the whole width on the page.
    @ViewBuilder func cardWidth(_ style: CardStyle) -> some View {
        if let width = style.width {
            frame(width: width, alignment: .leading)
        } else {
            frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
