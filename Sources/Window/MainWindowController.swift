import AppKit
import SwiftUI

/// GlossPop's window: a search field, the recent look-ups and the result as a page. It is an ordinary
/// window, so it stays open beside other apps while the card comes and goes at the pointer, and its flow is
/// its own: neither interrupts the other.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    let input = LookUpInput(alwaysListsRecents: true)
    let flow: TranslationFlow
    private(set) var window: NSWindow?
    var model: PanelModel { page.model }
    /// The card at the pointer is on screen, so Esc belongs to it.
    var isCardVisible: () -> Bool = { false }

    private let page = PageSurface()

    private let services: TranslationServices
    private let copiedText: CopiedText
    private let looksUpCopiedText: () -> Bool
    private let frameAutosaveName: String?
    private let openVocabulary: () -> Void
    private var keyMonitor: Any?

    init(
        services: TranslationServices,
        copiedText: CopiedText? = nil,
        looksUpCopiedText: @escaping () -> Bool = { CopiedTextConfig.isEnabled },
        frameAutosaveName: String? = "GlossPopMain",
        openVocabulary: @escaping () -> Void = {}
    ) {
        self.services = services
        self.copiedText = copiedText ?? services.copiedText
        self.looksUpCopiedText = looksUpCopiedText
        self.frameAutosaveName = frameAutosaveName
        self.openVocabulary = openVocabulary
        page.model.speech = services.speech
        flow = TranslationFlow(surface: page, services: services)
        super.init()
        flow.startObserving()
        flow.onLookUpSuggestion = { [weak self] in self?.input.lookUp($0) }
    }

    // MARK: - Showing

    /// `takesKeyboard` is false only for the demo window, which must not interrupt typing elsewhere.
    func show(takesKeyboard: Bool = true) {
        let window = windowInstance()
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                return self.handlesKey(event) ? nil : event
            }
        }
        input.listRecentsIfKept()
        guard takesKeyboard else {
            window.orderFrontRegardless()
            return
        }
        (NSApp.delegate as? AppDelegate)?.userWindowDidOpen(self)
        NSApp.activate(ignoringOtherApps: true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func windowInstance() -> NSWindow {
        if let window { return window }
        let host = NSHostingController(rootView: MainWindowView(
            input: input.model,
            result: model,
            onSubmit: { [weak self] in self?.input.submit() },
            onChoose: { [weak self] in self?.input.lookUp($0) },
            onEdit: { [weak self] in self?.input.textChanged() },
            onAction: { [weak self] in self?.flow.perform($0) },
            onResultEvent: { [weak self] in self?.flow.handle($0) },
            onTurnOnCopiedText: { [weak self] in self?.turnedOnCopiedText() },
            openVocabulary: openVocabulary,
            openSettings: services.openSettings
        ))
        let window = NSWindow(contentViewController: host)
        window.title = "GlossPop"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 560, height: 380)
        window.setContentSize(NSSize(width: 820, height: 580))
        let isRestored = frameAutosaveName.map { name in
            window.setFrameAutosaveName(name)
            return window.setFrameUsingName(name)
        } ?? false
        if !isRestored, let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) })
            ?? NSScreen.screens.first {
            window.setFrameOrigin(NSPoint(
                x: (screen.visibleFrame.midX - window.frame.width / 2).rounded(),
                y: (screen.visibleFrame.midY - window.frame.height / 2).rounded()
            ))
        }
        self.window = window
        input.window = window
        page.window = window
        return window
    }

    /// Whether the window acts on a key press itself instead of leaving it to the text field.
    func handlesKey(_ event: NSEvent) -> Bool {
        guard let editor = input.editor, !input.isComposing,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return false }
        switch event.keyCode {
        case 53 where !isCardVisible():   // Esc: ready for the next word, losing nothing
            input.dismissSuggestions()
            editor.selectAll(nil)
            return true
        case 125, 126:
            return input.handlesArrow(down: event.keyCode == 125)
        default:
            return false
        }
    }

    /// The window with its toolbar, for `--window-snapshot`.
    func snapshotPNG() -> Data? {
        guard let view = window?.contentView?.superview else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .png, properties: [:])
    }

    // MARK: - Copied text

    /// Looks up what was copied elsewhere, unless that would replace text the user has typed but not sent.
    private func lookUpCopiedText() {
        guard looksUpCopiedText(), !input.isComposing, !input.hasUnsentText,
              let text = copiedText.takeNew(), text != input.model.submitted else { return }
        input.lookUp(text)
    }

    /// The setting can also be turned on in Settings, with this window open behind it.
    func turnedOnCopiedText() {
        if window?.isKeyWindow == true { lookUpCopiedText() }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        input.listRecentsIfKept()   // the card may have added to them
        lookUpCopiedText()
        guard !input.isComposing else { return }
        input.focus(selectingText: !input.hasUnsentText)
    }

    /// Whatever is copied from now on comes from another app.
    func windowDidResignKey(_ notification: Notification) { copiedText.markSeen() }

    func windowWillClose(_ notification: Notification) {
        flow.cancel()
        model.beginCard(context: nil)
        input.model.text = ""
        input.reset()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        (NSApp.delegate as? AppDelegate)?.userWindowWillClose(self)
    }

    var isVisible: Bool { page.isVisible }
}

/// The page follows its model by itself, and leaving for Settings or the browser does not close it. Separate from
/// the controller, which owns the flow that holds it.
@MainActor
private final class PageSurface: ResultSurface {
    let model = PanelModel(compact: false)
    weak var window: NSWindow?
    /// Neither minimised nor hidden with the app.
    var isVisible: Bool { window?.isVisible == true && !NSApp.isHidden }
    func present() {}
    func refresh() {}
    func refreshWhileStreaming() {}
    func dismiss() {}
}
