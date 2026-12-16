import CoreGraphics
import Foundation
import Vision

/// Reads the text in an image with Vision, on this Mac.
enum ScreenTextRecogniser {
    struct Line: Equatable {
        let text: String
        /// Normalised to the image, with the origin at its top left.
        let frame: CGRect
    }

    static func text(in image: CGImage, languages: [String]) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = recognitionLanguages(
            for: languages, supported: request.supportedRecognitionLanguages
        )
        let lines = try await request.perform(on: image).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox.cgRect   // origin at the bottom left
            return Line(text: text, frame: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
        return joined(lines)
    }

    /// The reader's languages first, then English, which signs and labels mix with everything.
    static func recognitionLanguages(for codes: [String], supported: [Locale.Language]) -> [Locale.Language] {
        var chosen: [Locale.Language] = []
        for code in codes + ["en"] {
            let wanted = Locale.Language(identifier: code)
            guard let match = supported.first(where: { TargetLanguage.sameLanguage($0, wanted) }),
                  !chosen.contains(match) else { continue }
            chosen.append(match)
        }
        return chosen
    }

    /// Joins the lines a paragraph was wrapped into, and keeps the breaks its author made: after a gap, after
    /// a line that stops well short of the widest one, before a list item, and between blocks that are not above each other.
    static func joined(_ lines: [Line]) -> String {
        let right = lines.map(\.frame.maxX).max() ?? 0
        let left = lines.map(\.frame.minX).min() ?? 0
        var result = ""
        var previous: Line?
        for line in lines {
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            defer { previous = line }
            guard let last = previous else { result = text; continue }
            let gap = line.frame.minY - last.frame.maxY
            let height = min(line.frame.height, last.frame.height)
            let overlaps = line.frame.minX < last.frame.maxX && last.frame.minX < line.frame.maxX
            let endsEarly = right - last.frame.maxX > (right - left) * 0.2
            if gap > height * 0.9 || gap < -height || !overlaps || endsEarly || startsItem(text) {
                result += "\n" + text
            } else if result.hasSuffix("-"), result.dropLast().last?.isLetter == true, text.first?.isLowercase == true {
                result.removeLast()   // a word hyphenated across the break
                result += text
            } else {
                result += (joinsWithoutSpace(result.last) || joinsWithoutSpace(text.first) ? "" : " ") + text
            }
        }
        return result
    }

    /// A bullet, a circled number, or a number with its own punctuation ("2. ", "3)", "4、").
    private static func startsItem(_ text: String) -> Bool {
        text.range(of: #"^(?:[•·‣▸▪◦●○■□*①-⑳]|[-–—]\s|\d{1,2}(?:[.)]\s|[）、]))"#, options: .regularExpression) != nil
    }

    /// Chinese and Japanese characters and full-width punctuation; Korean separates words with spaces.
    private static func joinsWithoutSpace(_ character: Character?) -> Bool {
        guard let value = character?.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value)
            || (0x4E00...0x9FFF).contains(value) || (0xF900...0xFAFF).contains(value) || (0xFF00...0xFFEF).contains(value)
    }
}
