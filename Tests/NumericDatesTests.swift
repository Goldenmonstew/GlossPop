import XCTest
@testable import GlossPop

final class NumericDatesTests: XCTestCase {
    private let british = Locale(identifier: "en_GB"), american = Locale(identifier: "en_US"), chinese = Locale(identifier: "zh_CN")

    private func written(_ text: String, _ locale: Locale, language: String? = "en") -> String {
        NumericDates.spelledOut(in: text, language: language, locale: locale)
    }

    func testADayFirstReaderMeansTheDayFirst() {
        XCTAssertEqual(written("The meeting is on 03/04/2026.", british), "The meeting is on 3 April 2026.")
        XCTAssertEqual(written("From 1/2/2025 to 28/02/2025", british), "From 1 February 2025 to 28 February 2025")
    }

    /// Selected text arrives as a bridged string, whose indices are not those of a Swift one.
    func testSeveralDatesInABridgedString() {
        let text = NSMutableString(string: "“£50 on 03/04/2026 and £60 on 05/04/2026”") as String
        XCTAssertEqual(written(text, british), "“£50 on 3 April 2026 and £60 on 5 April 2026”")
    }

    func testOtherReadersLanguagesAndNumbersStay() {
        for locale in [american, chinese] { XCTAssertEqual(written("On 03/04/2026.", locale), "On 03/04/2026.") }
        XCTAssertEqual(written("Le 03/04/2026", british, language: "fr"), "Le 03/04/2026")
        XCTAssertEqual(written("On 03/04/2026.", british, language: nil), "On 03/04/2026.")
        for text in ["Add 1/2 a cup", "12/21/2026", "https://example.com/03/04/2026/news", "10.0/3/4/2026", "31/02/2026", "from 03/04/2026 to 03/25/2026"] {
            XCTAssertEqual(written(text, british), text)
        }
    }
}
