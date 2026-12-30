import AppKit
import ApplicationServices

/// Reads a selection the way assistive tools do, without a copy.
@MainActor
enum SelectionReader {
    /// What `element` says is selected; nil when it cannot tell. A web page that names no selection cannot: an editor
    /// that draws its own text, as in VS Code or Google Docs, has one that only a copy gets.
    static func selection(of element: AXUIElement) -> CaptureResult? {
        let (status, value) = element.attribute(kAXSelectedTextAttribute)
        if status == .apiDisabled { return .accessibilityDenied }
        guard element.attribute(kAXSubroleAttribute).value as? String != kAXSecureTextFieldSubrole else { return .unreadable }
        // Web pages describe their selection with text markers.
        if let range = element.attribute("AXSelectedTextMarkerRange").value, CFGetTypeID(range) == AXTextMarkerRangeGetTypeID() {
            return text(of: range as! AXTextMarkerRange, in: element).flatMap(result) ?? (value as? String).flatMap(result)
        }
        guard let text = value as? String else { return nil }
        return result(text) ?? .empty
    }

    /// The selection in `app` if it shows its text only to an assistive tool that asks for everything, as VoiceOver does;
    /// nil for any other app. Pages is one. It takes a moment, and then goes on showing its text until it quits.
    static func selectionOnRequest(in app: NSRunningApplication) -> CaptureResult? {
        guard ["com.apple.Pages", "com.apple.iWork.Pages"].contains(app.bundleIdentifier) else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier), request = "AXEnhancedUserInterface"
        guard root.attribute(request).value as? Bool != true else { return nil }   // VoiceOver is on and has asked already
        AXUIElementSetAttributeValue(root, request as CFString, kCFBooleanTrue)
        defer { AXUIElementSetAttributeValue(root, request as CFString, kCFBooleanFalse) }
        let deadline = Date().addingTimeInterval(0.5)
        var answer: CaptureResult?
        repeat {
            if let element = root.focusedElement.value { answer = selection(of: element) }
            if case .text = answer { break }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        } while Date() < deadline
        return answer
    }

    /// nil when `text` has nothing to look up. Images in a selection leave a stand-in character behind.
    private static func result(_ text: String) -> CaptureResult? {
        let words = text.replacing("\u{FFFC}", with: "")
        return words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : .text(words, synthetic: false)
    }

    private static func text(of range: AXTextMarkerRange, in element: AXUIElement) -> String? {
        func string(from start: AXTextMarker, to end: AXTextMarker) -> String? {
            element.attribute("AXStringForTextMarkerRange", for: AXTextMarkerRangeCreate(nil, start, end)) as? String
        }
        /// The text up to the end of the paragraph; nil when there is none.
        func paragraph(from start: AXTextMarker) -> (text: String, end: AXTextMarker)? {
            guard let end = element.attribute("AXNextParagraphEndTextMarkerForTextMarker", for: start),
                  CFGetTypeID(end) == AXTextMarkerGetTypeID(),
                  let text = string(from: start, to: end as! AXTextMarker), !text.isEmpty else { return nil }
            return (text, end as! AXTextMarker)
        }

        let end = AXTextMarkerRangeCopyEndMarker(range)
        var start = AXTextMarkerRangeCopyStartMarker(range), lead = 0
        guard let whole = string(from: start, to: end) else { return nil }
        // Select All and a triple click start at a block instead of in its text. Chromium finds no paragraph from
        // there, so go from where the text of that block starts, which may be before the selection.
        if paragraph(from: start) == nil, let block = element.attribute("AXUIElementForTextMarker", for: start),
           let blockRange = element.attribute("AXTextMarkerRangeForUIElement", for: block),
           CFGetTypeID(blockRange) == AXTextMarkerRangeGetTypeID() {
            let blockStart = AXTextMarkerRangeCopyStartMarker(blockRange as! AXTextMarkerRange)
            if let longer = string(from: blockStart, to: end), longer.hasSuffix(whole) {
                start = blockStart
                lead = longer.count - whole.count
            }
        }
        return separatingParagraphs(of: whole, after: lead) {
            guard let next = paragraph(from: start) else { return nil }
            start = next.end
            return next.text
        }
    }

    /// `whole` with every paragraph on a line of its own. WebKit puts them there; Chromium runs them together
    /// ("ends here.The next"). `next` gives one paragraph after another, from `lead` characters before `whole`; the last
    /// may go on beyond it.
    static func separatingParagraphs(of whole: String, after lead: Int = 0, next: () -> String?) -> String {
        var lead = lead, rest = Substring(whole), result = ""
        // Nothing beyond this is translated, and every paragraph takes the app two more answers.
        while !rest.isEmpty, result.count < RefinePrompt.maxSourceChars {
            guard let paragraph = next(), !paragraph.isEmpty else { return whole }
            let part = paragraph.dropFirst(lead)
            lead -= paragraph.count - part.count
            if part.isEmpty { continue }
            guard rest.hasPrefix(part) else { return part.hasPrefix(rest) ? result + rest : whole }
            result += part
            rest = rest.dropFirst(part.count)
            // A space here belongs to a sentence that goes on, around an image for example.
            let isApart = [result.last, rest.first].contains { $0?.isWhitespace != false }
            if !isApart { result += "\n" }
        }
        return result + rest
    }
}

extension AXUIElement {
    func attribute(_ name: String) -> (status: AXError, value: CFTypeRef?) {
        var value: CFTypeRef?
        return (AXUIElementCopyAttributeValue(self, name as CFString, &value), value)
    }

    func attribute(_ name: String, for parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyParameterizedAttributeValue(self, name as CFString, parameter, &value)
        return value
    }

    /// The element with the keyboard in an app, or in the app in front when asked of the whole system.
    var focusedElement: (status: AXError, value: AXUIElement?) {
        let (status, value) = attribute(kAXFocusedUIElementAttribute)
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return (status, nil) }
        return (status, (value as! AXUIElement))
    }
}
