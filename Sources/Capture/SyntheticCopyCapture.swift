import AppKit

// Tier-2 fallback (OPT-IN, off by default): have the app copy a selection it doesn't tell (SelectionReader),
// then FULLY restore the pasteboard so the user's clipboard is untouched.
// The default Tier-1 path stays zero-clipboard; this only runs when CaptureConfig.syntheticCopyEnabled.
@MainActor
enum SyntheticCopyCapture {
    private static var inProgress = false   // single-flight: reject reentrancy
    /// Told when the clipboard had to be restored a second time, with the change count the first time left.
    static var onLateRestore: ((Int) -> Void)?
    /// Waits for a copy that lands after the clipboard was restored, and undoes it.
    private static var lateRestore: (timer: Task<Void, Never>, undo: @MainActor () -> Void)?

    /// `copy` asks the app in front to copy its selection; without one nothing is copied and the clipboard is left alone.
    /// An app that has been idle for days can take a while over its first copy.
    static func capture(
        timeout: TimeInterval = 1, pasteboard pb: NSPasteboard = .general, copy: @MainActor () -> Void
    ) -> String? {
        guard !inProgress else { return nil }
        inProgress = true
        defer { inProgress = false }
        // Finish with the last capture first: what it puts back would pass for the selection of this one.
        if let lateRestore {
            lateRestore.timer.cancel()
            lateRestore.undo()
        }

        // If we can't FULLY snapshot (promised/deferred types), don't touch the clipboard at all.
        guard let saved = snapshot(pb) else { return nil }
        let before = pb.changeCount

        copy()
        let deadline = Date().addingTimeInterval(timeout)
        var copied: String?
        while copied == nil, Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            // An app clears the clipboard first and writes a moment later. Restoring it in between loses the text
            // and makes the app's own write fail, so a change alone does not end the wait.
            if pb.changeCount != before { copied = pb.string(forType: .string) }
        }

        if pb.changeCount != before { restore(saved, to: pb) }
        // The copy can land AFTER we restored (slow app) → restore once more shortly so the user's
        // clipboard isn't left mutated.
        scheduleLateRestore(saved, to: pb, afterRestoreCount: pb.changeCount)

        guard let text = copied, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }

    private static func scheduleLateRestore(
        _ saved: [[NSPasteboard.PasteboardType: Data]], to pb: NSPasteboard, afterRestoreCount: Int
    ) {
        let undo: @MainActor () -> Void = {
            lateRestore = nil
            guard pb.changeCount != afterRestoreCount else { return }
            restore(saved, to: pb)   // a late write happened → undo it
            onLateRestore?(afterRestoreCount)
        }
        let timer = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { undo() }
        }
        lateRestore = (timer, undo)
    }

    /// Full snapshot, or nil if any item has a type whose data can't be materialized (promised/file promises) —
    /// in that case the caller must NOT proceed, since we couldn't guarantee a clean restore.
    private static func snapshot(_ pb: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]]? {
        guard let items = pb.pasteboardItems else { return [] } // empty clipboard → safe, nothing to restore
        var result: [[NSPasteboard.PasteboardType: Data]] = []
        for item in items {
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { return nil } // can't capture → abort Tier-2
                dict[type] = data
            }
            result.append(dict)
        }
        return result
    }

    @discardableResult
    private static func restore(_ items: [[NSPasteboard.PasteboardType: Data]], to pb: NSPasteboard) -> Bool {
        pb.clearContents()
        guard !items.isEmpty else { return true }
        let restored = items.map { dict -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in dict { item.setData(data, forType: type) }
            return item
        }
        return pb.writeObjects(restored)
    }
}
