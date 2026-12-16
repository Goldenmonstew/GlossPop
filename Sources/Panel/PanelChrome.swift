import AppKit

/// The floating, borderless look shared by the result card and the look-up window.
@MainActor
enum PanelChrome {
    private static let cornerRadius: CGFloat = 16

    static func configure(_ panel: NSPanel, hosting host: NSView) {
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false                       // transparent window — correct compositing/shadow
        panel.animationBehavior = .utilityWindow     // system fade on show/hide, like every Apple transient surface
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // REAL chrome at the window level: SwiftUI materials can only blend within the
        // window — over a clear panel they tint without blurring, fake frost. Tahoe gets Liquid Glass;
        // macOS 15 gets the literal Look Up material (popover, behind-window).
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = host
            panel.contentView = glass
        } else {
            let vev = NSVisualEffectView()
            vev.material = .popover
            vev.blendingMode = .behindWindow
            vev.state = .active
            vev.maskImage = roundedMask(radius: cornerRadius)
            host.translatesAutoresizingMaskIntoConstraints = false
            vev.addSubview(host)
            NSLayoutConstraint.activate([
                host.leadingAnchor.constraint(equalTo: vev.leadingAnchor),
                host.trailingAnchor.constraint(equalTo: vev.trailingAnchor),
                host.topAnchor.constraint(equalTo: vev.topAnchor),
                host.bottomAnchor.constraint(equalTo: vev.bottomAnchor),
            ])
            panel.contentView = vev
        }
    }

    /// Stretchable rounded-rect mask so the visual-effect blur clips to the card shape.
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }
}
