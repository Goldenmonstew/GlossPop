import Foundation

/// Numeric dates in English text, written out in the reader's own order before a translation model sees them: the
/// models take "03/04/2026" for the fourth of March, whatever the reader's region.
enum NumericDates {
    /// `text` with "03/04/2026" as "3 April 2026" for a reader who writes the day first; unchanged for one who writes the
    /// month first, for other languages, for what is not a date ("1/2", "31/02/2026"), and altogether when one of its
    /// dates can only be read month first ("from 03/04/2026 to 03/25/2026").
    static func spelledOut(in text: String, language: String?, locale: Locale = .current) -> String {
        guard language == "en", text.contains("/"), writesDayFirst(locale),
              let pattern = try? NSRegularExpression(pattern: #"(?<![0-9/.])([0-3]?[0-9])/([0-3]?[0-9])/((?:19|20)[0-9]{2})(?![0-9/])"#) else { return text }
        let source = text as NSString
        let dates = pattern.matches(in: text, range: NSRange(location: 0, length: source.length)).map { match in
            (range: match.range, day: Int(source.substring(with: match.range(at: 1))) ?? 0, month: Int(source.substring(with: match.range(at: 2))) ?? 0,
             year: Int(source.substring(with: match.range(at: 3))) ?? 0)
        }
        guard !dates.contains(where: { $0.month > 12 && (1...12).contains($0.day) }) else { return text }
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        var result = "", end = 0
        for date in dates where isDay(date.day, of: date.month, in: date.year) {
            result += source.substring(with: NSRange(location: end, length: date.range.location - end)) + "\(date.day) \(months[date.month - 1]) \(date.year)"
            end = NSMaxRange(date.range)
        }
        return result + source.substring(from: end)
    }

    private static func isDay(_ day: Int, of month: Int, in year: Int) -> Bool {
        let parts = DateComponents(calendar: Calendar(identifier: .gregorian), year: year, month: month, day: day)
        return (1...12).contains(month) && parts.isValidDate
    }

    static func writesDayFirst(_ locale: Locale) -> Bool {
        guard let order = DateFormatter.dateFormat(fromTemplate: "yMd", options: 0, locale: locale),
              let day = order.firstIndex(of: "d"), let month = order.firstIndex(of: "M") else { return false }
        return day < month
    }
}
