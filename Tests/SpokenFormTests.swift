import XCTest
@testable import GlossPop

final class SpokenFormTests: XCTestCase {
    private func english(_ text: String) -> String { SpokenForm(of: text, language: "en").text }
    private func chinese(_ text: String) -> String { SpokenForm(of: text, language: "zh-Hans").text }

    func testUnitsWithAMicroOrOhmSignAreWrittenOutInEnglish() {
        let examples = [
            ("Add 2 µg of dye.", "Add 2 micrograms of dye."), ("Wait 3 μs.", "Wait 3 microseconds."),
            ("gaps of 100μm", "gaps of 100 micro metres"), ("5 µg/mL", "5 micrograms per millilitre"), ("20 µL each", "20 micro litres each"),
            ("5 μM", "5 micro molar"), ("10 kΩ", "10 kilo ohms"), ("4.7 MΩ·cm", "4.7 mega ohms·cm"), ("10 Ω", "10 ohms"),
            ("5 μm²", "5 square micro metres"), ("3 μm3", "3 cubic micro metres"),
        ]
        for (text, expected) in examples { XCTAssertEqual(english(text), expected, text) }
    }

    func testAUnitIsSingularAfterOneWithoutANumberAndInACompound() {
        XCTAssertEqual(english("1 μm"), "1 micro metre")
        XCTAssertEqual(english("0.1 μm and 11 μm"), "0.1 micro metres and 11 micro metres")
        XCTAssertEqual(english("cells per μL"), "cells per micro litre")
        XCTAssertEqual(english("a 200 μm-thick layer"), "a 200 micro metre-thick layer")
        XCTAssertEqual(english("A 4.7 kΩ resistor and a 100μm gap"), "A 4.7 kilo ohm resistor and a 100 micro metre gap")
    }

    func testGreekLettersAreReadByNameApartFromTheirNeighbours() {
        let examples = [
            ("a μ below 0.5", "a mu below 0.5"), ("an α-helix", "an alpha-helix"), ("The ΔT was 4 K.", "The delta T was 4 K."),
            ("the ∆T value", "the delta T value"), ("β1 blockers", "beta 1 blockers"), ("σ² is small", "sigma squared is small"),
            ("μ-opioid", "mu-opioid"), ("the Ω sign", "the ohm sign"), ("Bohr magneton μB", "Bohr magneton mu B"),
        ]
        for (text, expected) in examples { XCTAssertEqual(english(text), expected, text) }
    }

    func testAChineseVoiceIsGivenChineseNames() {
        XCTAssertEqual(chinese("我们需要一个小于0.5的μ值。"), "我们需要一个小于0.5的缪值。")
        XCTAssertEqual(chinese("厚度5 μm，剂量2 μg"), "厚度5 微米，剂量2 微克")
        XCTAssertEqual(chinese("ΔT变化，σ²很小，100 kΩ，10 Ω"), "德尔塔T变化，西格玛平方很小，100 千欧，10 欧姆")
        XCTAssertEqual(chinese("直径为5 μm的颗粒"), "直径为5 微米的颗粒")
        XCTAssertEqual(chinese("2µg样品，每µL，单位是µm。"), "2微克样品，每微升，单位是微米。")
        XCTAssertEqual(chinese("一个10 kΩ电阻，10Ω的"), "一个10 千欧电阻，10欧姆的")
    }

    func testGreekWordsPlainUnitsAndOtherLanguagesStayAsTheyAre() {
        assertLeaves(["The Greek word λόγος", "“Ἐν ἀρχῇ ἦν ὁ λόγος”", "5 mm, 3 cm and 2 g", "Tom's", ""])
        for language in ["el", "fr", "ja", "auto"] {
            XCTAssertEqual(SpokenForm(of: "μ = 5 μm", language: language).text, "μ = 5 μm", language)
        }
    }

    // MARK: Signs voices drop or misread

    private func assertReads(_ examples: [(String, String)], as language: String = "en", line: UInt = #line) {
        for (text, expected) in examples {
            XCTAssertEqual(SpokenForm(of: text, language: language).text, expected, text, line: line)
        }
    }

    private func assertLeaves(_ texts: [String], in language: String = "en", line: UInt = #line) {
        for text in texts { XCTAssertEqual(SpokenForm(of: text, language: language).text, text, line: line) }
    }

    /// "x ≠ 5" was read as "x equals 5", and most other signs were not read at all.
    func testMathsSignsAreReadByName() {
        assertReads([
            ("We need x ≠ 5 here.", "We need x not equal to 5 here."), ("3≠5", "3 not equal to 5"),
            ("if x != 5 then", "if x not equal to 5 then"), ("a != b", "a not equal to b"),
            ("We need x ≤ 5 here.", "We need x less than or equal to 5 here."), ("x <= 5", "x less than or equal to 5"),
            ("aged ≥ 18", "aged greater than or equal to 18"), ("n>=30", "n greater than or equal to 30"),
            ("It is ≈ 5 here.", "It is approximately 5 here."), ("x ≈ 5", "x approximately equal to 5"),
            ("π≈3.14", "pi approximately equal to 3.14"),
            ("Take √2 as given.", "Take the square root of 2 as given."), ("the √2 rule", "the square root of 2 rule"),
            ("2√3", "2 root 3"), ("√(x + 1)", "the square root of (x + 1)"),
            ("For x ∈ A it holds.", "For x in A it holds."), ("x ∉ A", "x not in A"),
            ("For ∀x it holds.", "For all x it holds."), ("∀ x", "for all x"), ("∃ x", "there exists x"),
            ("∑ x", "the sum of x"), ("∫ x dx", "the integral of x dx"), ("y ∝ x", "y proportional to x"),
            ("12 ÷ 4", "12 divided by 4"), ("x ÷ y", "x divided by y"),
            ("7 − 5", "7 minus 5"), ("x−5", "x minus 5"), ("n² − 1", "n squared minus 1"), ("10 − 20 cups", "10 minus 20 cups"),
            ("3 × 4", "3 times 4"), ("x × y", "x times y"), ("(x + 1) × 2", "(x + 1) times 2"), ("2x × 3", "2x times 3"),
            ("5× faster", "5 times faster"), ("seen at 40×.", "seen at 40 times."),
            ("It is 3 cm × 5 cm.", "It is 3 cm by 5 cm."), ("a 3m × 4m rug", "a 3m by 4m rug"),
        ])
        assertLeaves([
            "5 ± 1", "it tends to ∞", "It fell to −5 overnight.", "The √ shows it is done.", "Rosa × alba", "2× rubber gaskets",
            "x + 1 = 2", "C++", "Really != ",
        ])
    }

    /// The angle brackets of tags, arrows, quoted mail and menu paths are not comparisons.
    func testAngleBracketsAreComparisonsOnlyBetweenValues() {
        assertReads([
            ("We found p < 0.05 here.", "We found p less than 0.05 here."), ("p<0.05", "p less than 0.05"),
            ("P <0.05", "P less than 0.05"), ("p<.05", "p less than .05"), ("2x<5", "2x less than 5"),
            ("(n > 30)", "(n greater than 30)"), ("n>30", "n greater than 30"),
            ("x < y", "x less than y"), ("x₁ > x₂", "x₁ greater than x₂"), ("0<x<1", "0 less than x less than 1"),
            ("a value of <0.05 counts", "a value of less than 0.05 counts"), ("a gap of >5 mm", "a gap of greater than 5 mm"),
            ("only a few (<5%) agreed", "only a few (less than 5%) agreed"),
            ("a BMI > 30", "a BMI greater than 30"), ("aged < 5 years", "aged less than 5 years"),
            ("3 < 5", "3 is less than 5"), ("2 < 3 < 4", "2 is less than 3 is less than 4"), ("10% > 5%", "10% is greater than 5%"),
        ])
        assertLeaves([
            "a <div> tag", "<b>5</b>", "<h1>5 facts</h1>", "<br> 5", "List<Int>", "array<5>", "a<b",
            "a -> b", "x->5", "x -> 5", "a => b", "x <- 5", "x<-5", "1 << 5", "5 >> 2", "0..<10", "main:001> 5",
            "> 5 people came", "Hi,\n> 5 people came", "from <49+name@example.com>", "note 1<1>",
            "Home > 2024 > March", "Settings > General", "I <3 you", "<3",
        ])
    }

    func testAnArrowBetweenTwoThingsIsReadAsTo() {
        assertReads([
            ("Go from A → B now.", "Go from A to B now."), ("A→B→C", "A to B to C"), ("London → Paris", "London to Paris"),
            ("5 → 10%", "5 to 10%"),
        ])
        assertLeaves(["→ Next", "Next →", "a -> b", "one\n→ two"])
        assertReads([("从A → B是对的。", "从A 到 B是对的。"), ("北京→上海", "北京到上海")], as: "zh-Hans")
        assertLeaves(["→ 下一步", "下一步 →"], in: "zh-Hans")
    }

    /// "1.2e-6" lost its minus sign, "10⁻³" too, and "10⁶" was read as "106".
    func testPowersAndScientificNotation() {
        assertReads([
            ("The rate is 1.2e-6 here.", "The rate is 1.2 times 10 to the minus 6 here."), ("5E-08", "5 times 10 to the minus 8"),
            ("10⁻³", "10 to the minus 3"), ("10²³", "10 to the power of 23"), ("5³", "5 cubed"),
            ("2 × 10⁻⁶", "2 times 10 to the minus 6"), ("2×10⁶ cells", "2 times 10 to the power of 6 cells"),
            ("Here f(x) = x² holds.", "Here f(x) = x squared holds."), ("a²b³", "a squared b cubed"),
            ("2x² + 3x", "2 x squared + 3x"), ("(x + 1)²", "(x + 1) squared"), ("x₁²", "x₁ squared"),
            ("πr²", "pi r squared"), ("E = mc²", "E = mc squared"), ("λ⁻²", "lambda to the minus 2"),
            ("x⁻¹", "x to the minus 1"), ("x⁴", "x to the power of 4"), ("eˣ", "e to the power of x"),
            ("2ⁿ", "2 to the power of n"), ("2ⁿ⁺¹", "2 to the power of n plus 1"),
            ("10^-3", "10 to the minus 3"), ("2 × 10^6", "2 times 10 to the power of 6"), ("x^2", "x squared"),
            ("x^n", "x to the power of n"), ("2^39-256 bits", "2 to the power of 39-256 bits"),
            ("an A⁺", "an A plus"), ("CD4⁺ cells", "CD4 plus cells"),
        ])
        assertLeaves([
            "1.2e6", "1.2e+6", "e-6", "pre-6 e-books", "Room 12e-3b", "x₁ + x₂", "^_^", "the 2ⁿᵈ day",
            "See the note² here.", "of² it", "In 2019³ it fell.", "(see below)²", "(✓)²", "x¹",
        ])
    }

    /// "5 m²" was read as "5 metres raised to the power of two".
    func testUnitsWithAPowerOrADivision() {
        assertReads([
            ("It covers 5 m² of floor.", "It covers 5 square metres of floor."),
            ("It holds 3 km³ of water.", "It holds 3 cubic kilometres of water."),
            ("1 m²", "1 square metre"), ("0.5m²", "0.5 square metres"), ("4½ m²", "4½ square metres"),
            ("a 5 m² room", "a 5 square metre room"), ("2 mm²", "2 square millimetres"), ("5 cm³", "5 cubic centimetres"),
            ("9 ft²", "9 square feet"), ("6 in²", "6 square inches"),
            ("the cost per m²", "the cost per square metre"), ("measured in cm²", "measured in square centimetres"), ("m²", "square metre"),
            ("9.8 m/s²", "9.8 metres per second squared"), ("9.8 m s⁻²", "9.8 metres per second squared"),
            ("5 m·s⁻¹", "5 metres per second"), ("5 kg·m/s²", "5 kilogram metres per second squared"),
            ("9×10¹⁶ m²/s²", "9 times 10 to the power of 16 square metres per second squared"),
            ("5 kg/m³", "5 kilograms per cubic metre"), ("5 W/m²", "5 watts per square metre"), ("1700 cm⁻¹", "1700 per centimetre"),
            ("It copies 1 MB/s at best.", "It copies 1 megabyte per second at best."), ("a 5 MB/s link", "a 5 megabyte per second link"),
            ("30 km/h", "30 kilometres per hour"), ("5 km / h", "5 kilometres per hour"),
            ("5 mg/kg/day", "5 milligrams per kilogram per day"), ("5 mmol/L", "5 millimoles per litre"), ("5 g/dL", "5 grams per decilitre"),
            ("5 µg/m³", "5 micrograms per cubic metre"), ("5.2 l/100 km", "5.2 l per 100 km"),
            ("It pays £10/wk now.", "It pays £10 per week now."), ("$1,200/month", "$1,200 per month"), ("£30k/yr", "£30k per year"),
            ("€5/kg", "€5 per kilogram"), ("£5/m²", "£5 per square metre"), ("£20/person", "£20 per person"), ("$5 / box", "$5 per box"),
            ("30p/kWh", "30p per kilowatt hour"), ("5%/year", "5% per year"),
            ("60 beats/min", "60 beats per minute"), ("5 cells/mm²", "5 cells per square millimetre"),
        ])
        assertLeaves([
            "5 A/B tests", "5 N/A", "5 I/O ports", "and/or", "5 and/or 6", "he/she", "km/h", "TCP/IP", "GB/T 7714", "4 gio/g-test",
            "24/7/365", "a 7 day/night service", "1/2/2026", "£10/£8", "£10/free", "£10/m",
        ])
    }

    /// "1h 30m" was read as "one age, 30 metres".
    func testDurations() {
        assertReads([
            ("The film lasts 1h 30m in all.", "The film lasts 1 hour 30 minutes in all."), ("1h30m", "1 hour 30 minutes"),
            ("1 h 30 min", "1 hour 30 min"), ("1 h and 30 m", "1 hour and 30 minutes"), ("1 hour 1m", "1 hour 1 minute"),
            ("2h", "2 hours"), ("open 24 h", "open 24 hours"), ("a 24h clock", "a 24 hour clock"), ("48 hrs", "48 hours"),
            ("1.5h", "1.5 hours"), ("2h 15m 30s", "2 hours 15 minutes 30 seconds"), ("45m 30s", "45 minutes 30 seconds"),
        ])
        assertLeaves([
            "a 30m pool", "3m high", "30 min", "run 100 m 10 s behind", "2h = 6", "at 14h30", "5 h.p.", "24h/7", "the 1980s",
            "B2h", "x86_64h", "code ab-64h-cd",
        ])
    }

    /// Feet and inches were read as minutes and seconds, and stones as streets.
    func testHeightsAndWeights() {
        assertReads([
            ("He is 5'11\" tall.", "He is 5 foot 11 tall."), ("He is 5’11” tall.", "He is 5 foot 11 tall."),
            ("5′9″", "5 foot 9"), ("At 6' 2\", he", "At 6 foot 2, he"), ("5'10''", "5 foot 10"),
            ("He weighs 8 st 4 lb now.", "He weighs 8 stone 4 lb now."), ("11st 4lb", "11 stone 4lb"),
            ("21 st 3 lb", "21 stone 3 lb"), ("She lost 2 st.", "She lost 2 stone."),
            ("It weighs 4 1/2 lbs now.", "It weighs 4 and a half pounds now."), ("4½ lbs", "4½ pounds"),
            ("1/2 lb of butter", "one half pound of butter"),
        ])
        assertLeaves([
            "It lies at 51°30'26\" north.", "at 51° 5' 11\" north", "It took 5'11\" to run.", "He ran it in 5'11\".",
            "a time of 3'45\"", "a 27\" screen", "6'0\" tall", "It is 5'5 there", "4 lbs",
            "the 1st", "her 21st birthday", "the 21 st century", "10 Downing St", "12 st andrews road", "W 34 st",
        ])
    }

    func testTemperaturesAngstromsAndMillionsOfPeople() {
        assertReads([
            ("It is 25 ℃ outside.", "It is 25 degrees Celsius outside."), ("25℃", "25 degrees Celsius"), ("1 ℃", "1 degree Celsius"),
            ("in ℃", "in degrees Celsius"), ("per ℃", "per degree Celsius"), ("77℉", "77 degrees Fahrenheit"),
            ("The gap is 5 Å wide.", "The gap is 5 angstroms wide."), ("1 Å", "1 angstrom"),
            ("About 3m people came.", "About 3 million people came."), ("3.5m users", "3.5 million users"),
            ("66m years ago", "66 million years ago"),
        ])
        assertLeaves([
            "25 °C", "Åland", "5 Ångström", "£3m", "3M employees", "3mm people", "The wall is 3m long.", "3m cables",
            "a 100m runner", "800m runners", "the 100m men's final", "the 400m women finalists",
        ])
    }

    /// Cleaned text has the composed letter where a page or a translation may have the angstrom or ohm sign, or a
    /// letter and its mark apart.
    func testASignIsReadUnderEachOfItsCodePoints() {
        for angstrom in ["\u{C5}", "\u{212B}", "A\u{30A}"] {
            assertReads([
                ("The gap is 5 \(angstrom) wide.", "The gap is 5 angstroms wide."), ("5\(angstrom)", "5 angstroms"),
                ("1 \(angstrom)", "1 angstrom"),
            ])
            assertReads([("宽度5 \(angstrom)没错。", "宽度5 埃没错。")], as: "zh-Hans")
            assertLeaves(["\(angstrom)land", "5 \(angstrom)rhus"])
            let source = "It is 5 \(angstrom) now" as NSString
            let form = SpokenForm(of: source as String, language: "en")
            let back = form.sourceRange(ofSpoken: (form.text as NSString).range(of: "angstroms"))
            XCTAssertEqual(source.substring(with: back).unicodeScalars.map(\.value), angstrom.unicodeScalars.map(\.value))
        }
        for ohm in ["\u{3A9}", "\u{2126}"] {
            assertReads([
                ("The coil has 10 \(ohm).", "The coil has 10 ohms."), ("1\(ohm)", "1 ohm"), ("4.7 k\(ohm)", "4.7 kilo ohms"),
                ("the \(ohm) sign", "the ohm sign"),
            ])
            assertReads([("电阻10 \(ohm)，10 k\(ohm)", "电阻10 欧姆，10 千欧")], as: "zh-Hans")
        }
        for micro in ["\u{B5}", "\u{3BC}"] { assertReads([("2 \(micro)g", "2 micrograms"), ("5 \(micro)m", "5 micro metres")]) }
        assertReads([("x =\u{338} 5", "x not equal to 5"), ("x ∈\u{338} A", "x not in A")])
    }

    /// "10 000 000" was read as three numbers; groups of a telephone number, or two numbers side by side, are not one.
    func testNumbersGroupedWithSpaces() {
        assertReads([
            ("It has 10 000 000 users.", "It has 10,000,000 users."), ("10 000 users", "10,000 users"), ("250 000 000", "250,000,000"),
            ("1 234 567 users", "1,234,567 users"), ("It is 1 234 567.", "It is 1,234,567."), ("£12 000", "£12,000"),
            ("She paid 10 000 pounds.", "She paid 10,000 pounds."), ("during 10 000 years", "during 10,000 years"),
        ])
        for space in ["\u{2009}", "\u{202F}", "\u{A0}"] {
            assertReads([
                ("It has 10\(space)000\(space)000 users.", "It has 10,000,000 users."), ("12\(space)500", "12,500"),
                ("384\(space)400 km", "384,400 km"),
            ])
            assertLeaves(["Call 020\(space)7946\(space)0123 now.", "Call 07700\(space)900123 now.", "5\(space)km"])
        }
        assertLeaves([
            "Call 020 7946 0123 now.", "Call 07700 900123 now.", "Call 07700 900 123 now.", "Call 0800 123 456 now.",
            "Call +44 20 7946 0123 now.", "555 123 4567", "Ring 999 000 now.", "4000 1234 5678 9010",
            "Take 2 500 mg tablets.", "In 2019 300 people came.", "in 2019 300 000 left", "Pick 100 200 300.", "30 144 255 Blue",
            "12 345 517 579 580", "10,000 000", "0 000",
        ])
    }

    /// "1/2 a cup" was read as "one stroke two a cup"; "on 1/2" is a date.
    func testFractionsAndRoundTheClock() {
        assertReads([
            ("Add 1/2 a cup.", "Add half a cup."), ("1/2 an hour", "half an hour"), ("1/2 of it", "half of it"),
            ("1/2 my time", "half my time"), ("1/2 price", "half price"),
            ("Add 3/4 of a cup.", "Add three quarters of a cup."), ("1/3 of them", "a third of them"),
            ("2/3 of voters", "two thirds of voters"), ("7/8 of it", "seven eighths of it"), ("1/3 the size", "a third the size"),
            ("1/2 to 2/3 of them", "half to two thirds of them"),
            ("Go 3/4 mile.", "Go three quarters mile."), ("a 1/2-inch bolt", "a one half-inch bolt"),
            ("a 2/3 majority", "a two thirds majority"), ("It is 1/4 full.", "It is one quarter full."),
            ("Add 2 1/2 cups.", "Add 2 and a half cups."), ("3 3/4 inches", "3 and three quarters inches"),
            ("5 1/8 wide", "5 and an eighth wide"),
            ("It is open 24/7 now.", "It is open twenty-four seven now."), ("our 24/7 service", "our twenty-four seven service"),
        ])
        assertLeaves([
            "We met on 1/2 last year.", "We met on 1/2.", "On 1/2 a man called.", "By 3/4 the work was done.", "due 3/4 at noon",
            "1/2/2026", "on 24/7", "9/11", "the 2024/25 season", "3/2 of it", "50/50", "a 20/20 vision",
            "Row 3/4 is full.", "Part 1/2 of it", "Page 3/4 of it", "It takes 2/3 days.", "3/4 hours",
        ])
    }

    /// The dash of a range was read as "dash", as "minus" or not at all. Scores, dates, names and telephone numbers
    /// keep theirs.
    func testTheDashOfARangeIsReadAsTo() {
        assertReads([
            ("Go to Unit 5–7 now.", "Go to Unit 5 to 7 now."), ("Read pages 10-20 first.", "Read pages 10 to 20 first."),
            ("pp. 10–20", "pp. 10 to 20"), ("pages 234–7", "pages 234 to 7"), ("Chapters 3 – 5", "Chapters 3 to 5"),
            ("Figures 3-5", "Figures 3 to 5"), ("children aged 5–7", "children aged 5 to 7"),
            ("pages 10-12, 15-20 and 22-25", "pages 10 to 12, 15 to 20 and 22 to 25"),
            ("5–10 km", "5 to 10 km"), ("5-10% off", "5 to 10% off"), ("20–25 °C", "20 to 25 °C"), ("60-70 mph", "60 to 70 mph"),
            ("1.5-2.5 kg", "1.5 to 2.5 kg"), ("£5–10", "£5 to 10"), ("a 5–10-minute walk", "a 5 to 10-minute walk"),
            ("2-3 times", "2 to 3 times"), ("5–7 people", "5 to 7 people"), ("Write 150-200 words.", "Write 150 to 200 words."),
            ("7-11 minutes", "7 to 11 minutes"), ("7-9 pm", "7 to 9 pm"), ("9-11 a.m.", "9 to 11 a.m."),
            ("50–100 m²", "50 to 100 square metres"), ("5–10 cm³", "5 to 10 cubic centimetres"), ("n > 2000", "n greater than 2000"),
            ("5%–10% a year", "5% to 10% a year"), ("5%-10%", "5% to 10%"), ("Open Mon–Fri.", "Open Monday to Friday."),
            ("Monday - Friday", "Monday to Friday"), ("Tues-Thurs", "Tuesday to Thursday"), ("from Jan–Mar", "from January to March"),
            ("in 2019–20", "in 2019 to 20"), ("the 1914-18 war", "the 1914 to 18 war"), ("in 2010–12", "in 2010 to 12"),
            ("open 10:00-12:00", "open 10:00 to 12:00"), ("5\u{2011}10 km", "5 to 10 km"), ("pages 5\u{2012}7", "pages 5 to 7"),
        ])
        assertLeaves([
            "Arsenal won 2-0.", "They won 2–0.", "They lost 1–2 on Sunday.", "They lost 1–2 as usual.", "6–4, 3–6, 7–6",
            "covid-19", "on 2026-12-21", "2026-12-21T11:07:04-04:00", "2019−2020", "Call 555-0199 now.", "1-800 numbers",
            "a Boeing 737-800", "737-800 planes", "the 9-11 attacks", "7-11 stores", "ISO 8601-1", "a 9-5 job", "the A4-5 km",
            "in 2010-12", "2019-11", "sat-nav", "the Sun-Times", "Mar-a-Lago", "a may-be", "Figure 3-5", "Table 2–4", "Unit 7-5", "Room 101", "pages 20-10-5", "10-20-30 km", "10 - 5 cups",
        ])
    }

    func testDaysOnSignsAreReadInFull() {
        assertReads([
            ("Mon 9am-5pm", "Monday 9am-5pm"), ("Sat 10:00, Sun closed", "Saturday 10:00, Sun closed"), ("Mon, Wed and Fri", "Monday, Wednesday and Friday"),
            ("Mon: 9 to 5", "Monday: 9 to 5"), ("Sun 3 May", "Sunday 3 May"), ("Sat & Sun", "Saturday & Sunday"), ("Mon to Fri", "Monday to Friday"),
            ("on 3 Sept 2026", "on 3 September 2026"), ("Open May–Sept", "Open May to September"), ("Apr–June", "April to June"), ("Mon–Weds", "Monday to Wednesday"),
            ("Open Mon.–Fri.", "Open Monday to Friday."), ("Mon. 9:00–17:00", "Monday 9:00 to 17:00"), ("on 3 Sept. 2026", "on 3 September 2026"),
            ("Mon., Wed. and Fri.", "Monday, Wednesday and Friday."),
        ])
        assertLeaves(["The Sun rose.", "They sat 10 of us there.", "Sat nav", "Sun 10 minutes a day", "Wed in May", "Sept is near", "Mon Dieu", "the Mar Menor", "Dec the halls"])
    }

    /// "5 mV" was "5 metres V" and "5 kPa" "5 K-par".
    func testElectricalAndOtherUnitsVoicesMisread() {
        assertReads([
            ("5 mV", "5 millivolts"), ("1 mA", "1 milliamp"), ("a 5 mA fuse", "a 5 milliamp fuse"), ("3000 mAh", "3000 milliamp hours"),
            ("3 ms", "3 milliseconds"), ("11 kV", "11 kilovolts"), ("2.4 kW", "2.4 kilowatts"), ("30 kWh", "30 kilowatt hours"),
            ("100 kPa", "100 kilopascals"), ("5 mmol", "5 millimoles"), ("2 mol", "2 moles"), ("60 dB", "60 decibels"),
            ("44.1 kHz", "44.1 kilohertz"), ("100 yds", "100 yards"), ("12 fl oz", "12 fluid ounces"), ("250mg/5ml", "250mg per 5ml"),
            ("500 mg/2 ml", "500 mg per 2 ml"),
        ])
        assertLeaves(["Ms Smith", "10 Ms", "5 A", "MA thesis", "a mol", "5 GB"])
        assertReads([
            ("5 mV", "5 毫伏"), ("3000mAh电池", "3000毫安时电池"), ("30kWh", "30千瓦时"), ("2.4GHz", "2.4吉赫"), ("120 kPa", "120 千帕"),
            ("250mg/5ml", "250mg每5ml"),
        ], as: "zh-Hans")
        assertLeaves(["5A级景区", "5V充电", "5kg"], in: "zh-Hans")
    }

    // MARK: Text that only looks like one of these

    func testAlgebraStaysAlgebra() {
        assertReads([
            ("x^2.5", "x to the power of 2.5"), ("10^-3.5", "10 to the minus 3.5"), ("√-1", "the square root of -1"), ("x≤-5", "x less than or equal to -5"),
            ("3×-2", "3 times -2"), ("5 m²-10 m²", "5 square metres-10 square metres"), ("the value of m²", "the value of m squared"),
            ("2h − 1", "2h minus 1"), ("y = 1 − 2t", "y = 1 minus 2t"), ("2h < 5", "2h less than 5"), ("2t⁻²", "2t to the minus 2"),
        ])
        assertLeaves([
            "f(x + 2h) - f(x)", "V = 2h", "2h - 1", "y = 1 - 2t", "1 - 2 equals -1", "3 - 5 gives -2", "runs 2x¹ faster",
            "x ≤\u{338} 5", "x ≥\u{338} 5", "x ≈\u{338} 5", "∃\u{338} x",
        ])
        assertReads([
            ("m² + n²", "m平方 + n平方"), ("设m² = 4", "设m平方 = 4"), ("a² + m²", "a平方 + m平方"), ("求m³的值", "求m立方的值"), ("元/m²", "元/平方米"),
            ("面积（m²）", "面积（平方米）"), ("5 − 10 米", "5 减 10 米"), ("2⁻ⁿ⁻¹", "2的负n减1次方"), ("10^+3", "10的正3次方"),
            ("2ⁿ⁺¹", "2的n加1次方"), ("x^2.5", "x的2.5次方"),
        ], as: "zh-Hans")
    }

    func testNamesPathsAndScoresStay() {
        assertLeaves([
            "Boeing 737-800s", "local 7-11s", "They lost 1-2 A.E.T.", "Losing 1-2 means elimination.", "They lost 1-2 whereas we won.",
            "Call 555-1234 weekdays", "Home > 2024 > 12", "Mac > 2024", "file.ext.1", "rgb(30 144 255)", "1080p/hdr", "1080p/h", "3 day/s", "2 hour/s",
            "https://cdn.example.com/v2assets/min/app.js", "src/v1util/h/main.h", "3 book/s",
            "12 st. andrews road", "5 st. paul's", "W 14 st", "on 23 st in Manhattan", "14 st, NY",
            "At Stanford Dr. van der Waals spoke.", "On Monday Dr. von Neumann lectured.", "In Seoul Dr. An presented the findings.",
            "In Beijing Dr. He published a paper.", "On Monday Dr von Neumann lectured.", "100m men freestyle", "200m women butterfly",
        ])
        assertReads([
            ("60 beats/s", "60 beats per second"), ("50p/min", "50p per minute"), ("He lost 5-10 pounds.", "He lost 5 to 10 pounds."),
            ("He's 14 st, and tall.", "He's 14 stone, and tall."), ("She weighs 9 st.", "She weighs 9 stone."),
            ("1428 Elm Dr. It was quiet.", "1428 Elm Drive. It was quiet."), ("He lives on Elm Dr.", "He lives on Elm Drive."),
            ("£12 000.50", "£12,000.50"), ("10 000.5", "10,000.5"), ("5 μmol/L", "5 micro moles per litre"), ("5 µmol", "5 micro moles"),
            ("a frequency of 10 in s⁻¹", "a frequency of 10 in s to the minus 1"), ("1700 cm⁻¹", "1700 per centimetre"),
        ])
        assertLeaves(["首页 > 2024 > 三月", "文档 > 2024", "9-11周年", "波音737-800公司", "纽约14 st附近", "backup.ext.2"], in: "zh-Hans")
        assertReads([
            ("比分1-2点球大战", "比分1比2点球大战"), ("年龄 > 18岁", "年龄 大于 18岁"), ("9-11月", "9至11月"), ("7-11岁", "7至11岁"), ("5 μmol/L", "5 微摩尔每升"),
        ], as: "zh-Hans")
    }

    /// The single characters for Roman numerals were not read at all.
    func testRomanNumeralCharacters() {
        assertReads([
            ("See Chapter Ⅻ now.", "See Chapter 12 now."), ("Type Ⅱ errors", "Type 2 errors"), ("type Ⅱa", "type 2 a"),
            ("(ⅳ)", "(4)"), ("ⅩⅩⅠ", "21"), ("Henry Ⅷ had six wives.", "Henry VIII had six wives."), ("Elizabeth Ⅱ", "Elizabeth II"),
        ])
        assertLeaves(["Chapter XII", "Henry VIII", "I am"])
    }

    /// "St." before the next sentence was read as "Saint", and "Elm Dr" as letters or "Doctor".
    func testStreetsAndExtensions() {
        assertReads([
            ("It is at 1428 Elm St. It was quiet.", "It is at 1428 Elm Street. It was quiet."),
            ("We met on 34th St. The door was open.", "We met on 34th Street. The door was open."),
            ("on Elm St.\nIt rained", "on Elm Street.\nIt rained"),
            ("10 Downing St\nLondon", "10 Downing Street\nLondon"), ("10 Downing St.\nLondon", "10 Downing Street.\nLondon"),
            ("Dr Patel lives on Elm Dr.", "Dr Patel lives on Elm Drive."), ("5 Elm Dr. It was quiet.", "5 Elm Drive. It was quiet."),
            ("on Elm Dr, near here", "on Elm Drive, near here"), ("on Elm Dr. near here", "on Elm Drive near here"),
            ("5 Old Mill Dr\nLeeds", "5 Old Mill Drive\nLeeds"), ("on Park Ave now", "on Park Avenue now"),
            ("Dial ext. 42 now.", "Dial extension 42 now."), ("Ext 42", "extension 42"),
        ])
        assertLeaves([
            "She lives in St Albans.", "St. Mary", "Port St. Lucie", "In 1980 Mount St. Helens erupted.", "Mount St.\nHelens",
            "visit St\nAlbans", "Church St. Paul's is near.", "at 10 Downing St",
            "Dr Patel lives here.", "See Dr. Patel.", "to Dr. Smith", "Thanks Dr.", "Ask Dr. Lee. It is late.",
            "On Monday Dr. A. Lee came.", "Ave Maria", "text 42", "the ext file", "on ext4",
        ])
    }

    /// "Fe³⁺" was read as "fur raised to the power of three", "SO₄" as "so".
    func testChemicalFormulaeAreSpelt() {
        assertReads([
            ("The Fe³⁺ ion is here.", "The F E 3 plus ion is here."), ("The SO₄²⁻ ion is here.", "The S O 4 2 minus ion is here."),
            ("Na⁺/K⁺", "N A plus/K plus"), ("Cl⁻", "C L minus"), ("NH₄⁺", "N H 4 plus"), ("OH⁻", "O H minus"),
            ("H₂SO₄", "H 2 S O 4"), ("Ca(OH)₂", "C A O H 2"), ("Fe₂O₃", "F E 2 O 3"),
            ("¹⁴C dating", "14 C dating"), ("²³⁵U", "235 U"), ("¹⁴CO₂", "14 C O 2"),
            ("Ca2+ channels", "C A 2 plus channels"), ("the Na+ level", "the N A plus level"),
        ])
        assertLeaves([
            "Add H₂O to it.", "It gives off CO₂ slowly.", "O₂ and N₂", "vitamin B₁₂", "x₁", "PM₂.₅", "²H",
            "an A+ grade", "HBO+", "Google+", "Ca + Na", "Hello", "¹See below", "¹²In 2019",
        ])
    }

    // MARK: Chinese

    func testAChineseVoiceIsGivenTheSignsInChinese() {
        assertReads([
            ("我们知道x ≠ 5是对的。", "我们知道x 不等于 5是对的。"), ("x ≤ 5", "x 小于等于 5"), ("x ≥ 5", "x 大于等于 5"),
            ("x ≈ 5", "x 约等于 5"), ("费用≈5元", "费用约等于5元"), ("p < 0.05", "p 小于 0.05"), ("p＜0.05", "p小于0.05"),
            ("年龄＞18岁", "年龄大于18岁"), ("3 < 5", "3 小于 5"), ("√2", "根号2"), ("x ∈ A", "x 属于 A"), ("x ∉ A", "x 不属于 A"),
            ("对于∀x", "对于任意x"), ("∃x", "存在x"), ("∑x", "求和x"), ("∫x", "积分x"), ("y ∝ x", "y 正比于 x"), ("趋于∞", "趋于无穷大"),
            ("5 ± 1", "5 正负 1"), ("误差±5%", "误差正负5%"), ("12 ÷ 4", "12 除以 4"), ("x × y", "x 乘以 y"), ("7−5", "7减5"),
        ], as: "zh-Hans")
        assertLeaves(["<div>标签", "a -> b", "> 5个人", "它降到−5度", "我<3你"], in: "zh-Hans")
    }

    func testAChineseVoiceIsGivenPowersAndUnitsInChinese() {
        assertReads([
            ("1.2e-6", "1.2乘以10的负6次方"), ("2×10⁻⁶", "2乘以10的负6次方"), ("10⁶", "10的6次方"), ("x²", "x平方"), ("5²", "5的平方"),
            ("2ⁿ", "2的n次方"), ("面积是5 m²没错。", "面积是5 平方米没错。"), ("3km³", "3立方公里"), ("每m²", "每平方米"),
            ("5 kg/m³", "5 千克每立方米"), ("9.8 m/s²", "9.8 米每二次方秒"), ("1 MB/s", "1 兆字节每秒"), ("5 mg/kg", "5 毫克每千克"),
            ("£10/wk", "£10每周"), ("60次/min", "60次每分钟"), ("时长1h 30m没错。", "时长1小时 30分钟没错。"), ("24 h", "24 小时"),
            ("30 min", "30 分钟"), ("他身高5'11\"没错。", "他身高5英尺11英寸没错。"), ("8 st 4 lb", "8 英石 4 磅"),
            ("4 1/2 lbs", "4又二分之一 磅"), ("5 Å", "5 埃"),
        ], as: "zh-Hans")
        assertLeaves(["51°30'26\"", "25 ℃", "77℉", "30m泳池", "5 kg", "5 cm"], in: "zh-Hans")
    }

    func testAChineseVoiceIsGivenNumbersAndNumeralsInChinese() {
        assertReads([
            ("加1/2杯没错。", "加二分之一杯没错。"), ("3/4的人", "四分之三的人"), ("2/3以上", "三分之二以上"),
            ("营业24/7没错。", "营业7天24小时没错。"), ("第5–7单元", "第5至7单元"), ("第10-20页", "第10至20页"), ("5–10公里", "5至10公里"),
            ("每次1–2片，每日3次", "每次1至2片，每日3次"), ("一次3—5滴", "一次3至5滴"), ("10,000–20,000人", "10,000至20,000人"),
            ("增长了5%-10%", "增长了5%至10%"), ("4月3日–5日", "4月3日至5日"), ("12月–2月", "12月至2月"), ("第3章–第5章", "第3章至第5章"),
            ("周一–周五9:00–18:00营业", "周一至周五9:00至18:00营业"), ("星期六-日休息", "星期六至日休息"),
            ("阿森纳 1–2 利物浦", "阿森纳 1比2 利物浦"), ("阿森纳1–2输给了利物浦", "阿森纳1比2输给了利物浦"), ("每天 2–3 杯", "每天 2至3 杯"),
            ("50-100 m²", "50至100 平方米"), ("样本量 > 2000", "样本量 大于 2000"), ("热量 > 2000 kcal", "热量 大于 2000 kcal"),
            ("比分2-0没错", "比分2比0没错"), ("比分是1–2", "比分是1比2"), ("以3–1战胜对手", "以3比1战胜对手"),
            ("20~25℃", "20至25℃"), ("2019-2020年", "2019至2020年"), ("一共10 000 000人", "一共10,000,000人"), ("第Ⅻ章", "第12章"),
            ("Ⅱ型糖尿病", "2型糖尿病"), ("Fe³⁺离子", "F E 3正离子"), ("SO₄²⁻离子", "S O 4 2负离子"), ("ext. 42", "分机 42"),
        ], as: "zh-Hans")
        assertLeaves([
            "图3–5", "表2-4", "2026–12–21", "电话010–12345678", "电话：01223–337733", "客服 010–95588", "需要2/3小时", "3/4的会议改到周五了", "5/12的机票", "400–820–8820", "他那年5岁——8年后才回来", "5–3", "2026-12-21", "日期是1/2", "covid-19", "CO₂", "电话010-12345678", "电话020 7946 0123", "电话：800 820 000",
            "電話 800 820 000",
        ], in: "zh-Hans")
    }

    func testOtherLanguagesKeepEverySign() {
        for language in ["fr", "de", "ja", "ru", "auto"] {
            assertLeaves(["x ≠ 5", "5 m²", "10 000 000", "1h 30m", "A → B", "Fe³⁺", "Ⅻ", "1.2e-6", "25 ℃"], in: language)
        }
    }

    // MARK: The way back to the source

    /// Language, text, words of the spoken text, and the characters they stand for. Every rule of the table has to
    /// replace something in one of these.
    private static let traced: [(language: String, text: String, words: String, source: String)] = [
        ("en", "If x ≠ 5 stop", "not equal to", "≠"), ("en", "If x != 5 stop", "equal", "!="), ("en", "If x ≤ 5 stop", "less than", "≤"),
        ("en", "If x <= 5 stop", "less than", "<="), ("en", "If x ≥ 5 stop", "greater", "≥"), ("en", "If x >= 5 stop", "greater", ">="),
        ("en", "It is ≈ 5 now", "approximately", "≈"), ("en", "If x ≈ 5 stop", "equal to", "≈"), ("en", "Take √2 now", "square root", "√"),
        ("en", "the √2 rule", "root", "√"), ("en", "Take 2√3 now", "root", "√"), ("en", "For x ∈ A now", "in", "∈"),
        ("en", "For x ∉ A now", "not in", "∉"), ("en", "For ∀x now", "all", "∀"), ("en", "Say ∀x now", "for all", "∀"),
        ("en", "So ∃x now", "there exists", "∃"), ("en", "Take ∑x now", "sum of", "∑"), ("en", "Take ∫x now", "integral", "∫"),
        ("en", "If y ∝ x now", "proportional", "∝"), ("en", "Take 12 ÷ 4 now", "divided by", "÷"), ("en", "Take x × y now", "times", "×"),
        ("en", "It is 5× faster now", "times", "×"), ("en", "Is 3 cm × 5 cm big", "by", "×"), ("en", "Take 7 − 5 now", "minus", "−"),
        ("en", "If p < 0.05 stop", "less than", "<"), ("en", "If n > 5 stop", "greater than", ">"),
        ("en", "If x < y stop", "less than", "<"), ("en", "If x > y stop", "greater than", ">"), ("en", "Go from A → B now", "to", "→"),
        ("en", "It is 1.2e-6 now", "times 10 to the minus 6", "e-6"), ("en", "It is 10⁻³ now", "to the minus 3", "⁻³"),
        ("en", "It is x² now", "squared", "²"), ("en", "It is 2x² now", "x squared", "x²"), ("en", "The CD4⁺ cells", "plus", "⁺"),
        ("en", "If 0<x<1 stop", "less than", "<"), ("en", "It is 5 m² now", "square metres", "m²"),
        ("en", "Pay per m² now", "square metre", "m²"), ("en", "m²", "square metre", "m²"),
        ("en", "Use cm² now", "square centimetres", "cm²"), ("en", "It is 5 m/s² now", "per second squared", "m/s²"),
        ("en", "It is 5 m s⁻¹ now", "metres per second", "m s⁻¹"), ("en", "It is 5 l/100 km now", "per", "/"),
        ("en", "It is £10/wk now", "per week", "/wk"), ("en", "It is 60 beats/min now", "per minute", "/min"),
        ("en", "It is 5 mV now", "millivolts", "mV"), ("en", "Open Mon–Fri now", "to", "–"), ("en", "From Jan–Mar now", "to", "–"),
        ("en", "Open Mon–Fri now", "Monday", "Mon"), ("en", "Open Mon–Fri now", "Friday", "Fri"), ("en", "From Jan–Mar now", "January", "Jan"),
        ("en", "From Jan–Mar now", "March", "Mar"), ("en", "On 3 Sept we", "September", "Sept"),
        ("en", "In 2019–20 we", "to", "–"), ("en", "It is 5 kΩ now", "kilo ohms", "kΩ"), ("en", "It is 5 Ω now", "ohms", "Ω"), ("en", "It is σ now", "sigma", "σ"),
        ("en", "It is 2h now", "hours", "h"), ("en", "It is 1h 30m now", "minutes", "m"), ("en", "It is 45m 30s now", "minutes", "m"),
        ("en", "It is 45m 30s now", "seconds", "s"), ("en", "He is 5'11\" tall", "foot", "'"), ("en", "He is 5'11\" tall", "11", "11"),
        ("en", "He is 5'11\" tall", "tall", "tall"), ("en", "It is 8 st now", "stone", "st"), ("en", "It is 21 st 4 lb now", "stone", "st"),
        ("en", "It is 4½ lbs now", "pounds", "lbs"), ("en", "It is 5 Å now", "angstroms", "Å"),
        ("en", "It is 25 ℃ now", "degrees Celsius", "℃"), ("en", "It is 77 ℉ now", "Fahrenheit", "℉"),
        ("en", "The 3m people came", "million", "m"), ("en", "It is 10 000 000 now", "10,000,000", "10 000 000"),
        ("en", "Add 2 1/2 cups", "and a half", " 1/2"), ("en", "Add 1/2 a cup", "half", "1/2"),
        ("en", "Add 3/4 of it", "three quarters", "3/4"), ("en", "It is 1/3 the size", "a third", "1/3"),
        ("en", "Go 3/4 mile now", "quarters", "3/4"), ("en", "Open 24/7 now", "twenty-four seven", "24/7"),
        ("en", "Read pages 10-20 now", "to", "-"), ("en", "Go 5–10 km now", "to", "–"), ("en", "Pay £5-10 now", "to", "-"),
        ("en", "Eat 2-3 eggs", "to", "-"), ("en", "Open 9:00-11:30 now", "to", "-"), ("en", "See Part Ⅻ now", "12", "Ⅻ"),
        ("en", "See Henry Ⅷ now", "VIII", "Ⅷ"), ("en", "At 5 Elm St. It is", "Street", "St"), ("en", "At 5 Elm St\nLeeds", "Street", "St"),
        ("en", "He is on Elm Dr now", "Drive", "Dr"), ("en", "At 5 Elm Dr. It is", "Drive", "Dr"), ("en", "Dial ext. 42 now", "extension", "ext."),
        ("en", "The Fe³⁺ ion", "F E 3 plus", "Fe³⁺"), ("en", "The Ca2+ ion", "C A 2 plus", "Ca2+"),
        ("en", "👍 The cafe\u{301} has x ≠ 5 𠮷", "not equal", "≠"), ("en", "👍 The cafe\u{301} has x ≠ 5 𠮷", "𠮷", "𠮷"),
        ("en", "👍 The cafe\u{301} has 5 m² 🙂", "cafe\u{301}", "cafe\u{301}"),

        ("zh", "若x ≠ 5则停", "不等于", "≠"), ("zh", "若x!=5则停", "不等于", "!="), ("zh", "若x≤5则停", "小于等于", "≤"),
        ("zh", "若x<=5则停", "小于等于", "<="), ("zh", "若x≥5则停", "大于等于", "≥"), ("zh", "若x>=5则停", "大于等于", ">="),
        ("zh", "共≈5元", "约等于", "≈"), ("zh", "若x<5则停", "小于", "<"), ("zh", "若x < y则停", "小于", "<"),
        ("zh", "若0<x<1则停", "小于", "<"), ("zh", "若x>5则停", "大于", ">"), ("zh", "若x > y则停", "大于", ">"),
        ("zh", "求√2吧", "根号", "√"), ("zh", "若x∈A则停", "属于", "∈"), ("zh", "若x∉A则停", "不属于", "∉"),
        ("zh", "对∀x成立", "任意", "∀"), ("zh", "有∃x成立", "存在", "∃"), ("zh", "求∑x吧", "求和", "∑"), ("zh", "求∫x吧", "积分", "∫"),
        ("zh", "若y∝x则停", "正比于", "∝"), ("zh", "约5 ± 1个", "正负", "±"), ("zh", "趋于∞了", "无穷大", "∞"),
        ("zh", "共3 cm × 5 cm大", "乘以", "×"), ("zh", "求x×y吧", "乘以", "×"), ("zh", "求12÷4吧", "除以", "÷"),
        ("zh", "求7−5吧", "减", "−"), ("zh", "从A→B走", "到", "→"), ("zh", "求x²吧", "平方", "²"), ("zh", "CD4⁺细胞", "正", "⁺"),
        ("zh", "共1.2e-6吧", "乘以10的负6次方", "e-6"), ("zh", "共10 000 000人", "10,000,000", "10 000 000"),
        ("zh", "加4 1/2杯水", "又二分之一", " 1/2"), ("zh", "加1/2杯水", "二分之一", "1/2"), ("zh", "营业24/7了", "7天24小时", "24/7"),
        ("zh", "共5 mV了", "毫伏", "mV"), ("zh", "共1–2片", "至", "–"), ("zh", "共5%-10%了", "至", "-"), ("zh", "周一–周五", "至", "–"),
        ("zh", "开9:00-18:00了", "至", "-"), ("zh", "比分3–1了", "比1", "–1"), ("zh", "以3-1战胜他", "比", "-"), ("zh", "阿森纳 1–2 利物浦", "比", "–"), ("zh", "第5–7单元", "至", "–"), ("zh", "共5–7公里", "至", "–"), ("zh", "共5~7公里", "至", "~"), ("zh", "共5 m²了", "平方米", "m²"),
        ("zh", "每m²地", "平方米", "m²"), ("zh", "共5 m/s了", "米每秒", "m/s"), ("zh", "共5 m s⁻¹了", "每秒", "m s⁻¹"),
        ("zh", "共5 l/100 km了", "每", "/"), ("zh", "共£10/wk了", "每周", "/wk"), ("zh", "共60次/min了", "每分钟", "/min"),
        ("zh", "共5 µg了", "微克", "µg"), ("zh", "共5 Ω了", "欧姆", "Ω"), ("zh", "共2h了", "小时", "h"), ("zh", "共1h 30m了", "分钟", "m"),
        ("zh", "共5m30s了", "秒", "s"), ("zh", "共30 min了", "分钟", "min"), ("zh", "高5'11\"了", "英尺", "'"),
        ("zh", "高5'11\"了", "英寸", "\""), ("zh", "重8 st了", "英石", "st"), ("zh", "约21 st 4 lb了", "英石", "st"),
        ("zh", "重4½ lbs了", "磅", "lbs"), ("zh", "重8 lb了", "磅", "lb"), ("zh", "宽5 Å了", "埃", "Å"),
        ("zh", "拨ext. 42吧", "分机", "ext."), ("zh", "第Ⅻ章", "12", "Ⅻ"), ("zh", "这个σ值", "西格玛", "σ"),
        ("zh", "这个Fe³⁺离子", "F E 3正", "Fe³⁺"), ("zh", "这个Ca2+离子", "C A 2正", "Ca2+"),
    ]

    func testEveryReplacementLeadsBackToTheCharactersItStandsFor() {
        for (language, text, words, expected) in Self.traced {
            let form = SpokenForm(of: text, language: language)
            let range = (form.text as NSString).range(of: words)
            guard range.location != NSNotFound else { XCTFail("“\(text)” is read as “\(form.text)”"); continue }
            let back = form.sourceRange(ofSpoken: range)
            XCTAssertEqual((text as NSString).substring(with: back), expected, "“\(words)” in “\(form.text)”")
        }
    }

    /// Read from start to end, the spoken text leads through the whole source: nothing is skipped, repeated or out of
    /// order, and what is not replaced stands for itself. Only the inch mark has no words of its own.
    func testTheSpokenTextLeadsThroughTheWholeSource() {
        for (language, text, _, _) in Self.traced {
            let form = SpokenForm(of: text, language: language)
            let source = text as NSString, spoken = form.text as NSString
            var reached = 0
            var last = NSRange(location: 0, length: 0)
            for index in 0..<spoken.length {
                let back = form.sourceRange(ofSpoken: NSRange(location: index, length: 1))
                if back == last { continue }
                let skipped = NSRange(location: reached, length: max(0, back.location - reached))
                XCTAssertTrue(back.location >= reached && ["", "\""].contains(source.substring(with: skipped)), "“\(form.text)” at \(index)")
                last = back
                reached = NSMaxRange(back)
            }
            XCTAssertTrue(["", "\""].contains(source.substring(from: min(reached, source.length))), form.text)
        }
    }

    /// Each rule replaces something in one of the traced texts, in either language it has words for.
    func testEveryRuleIsTraced() {
        XCTAssertTrue(SpokenRule.table.allSatisfy { $0.pattern != nil }, "a pattern does not compile")
        for (code, language) in [("en", SpokenLanguage.english), ("zh", .chinese)] {
            let texts = Self.traced.filter { $0.language == code }.map(\.text)
            let used = Set(texts.flatMap { SpokenRule.replacements(in: $0, for: language).map(\.rule) })
            for (index, rule) in SpokenRule.table.enumerated() where (language == .english ? rule.english : rule.chinese) != nil {
                XCTAssertTrue(used.contains(index), "no text in “\(code)” for rule \(index): \(rule.pattern?.pattern ?? "")")
            }
        }
    }

    /// A transcription stays only on words that are read as they are written.
    func testWordsAroundAReplacementKeepTheirTranscriptions() throws {
        let source = "I read 5 m² on Elm St. It was live" as NSString
        let form = SpokenForm(of: source as String, language: "en")
        for word in ["read", "live"] {
            let moved = try XCTUnwrap(form.spokenRange(ofSource: source.range(of: word)))
            XCTAssertEqual((form.text as NSString).substring(with: moved), word)
        }
        for replaced in ["m²", "St", "5 m²"] { XCTAssertNil(form.spokenRange(ofSource: source.range(of: replaced)), replaced) }
    }

    /// The longest text that is read, full of what the rules look for.
    func testTheLongestPassageIsPreparedAtOnce() {
        let pieces = [
            "10 000 000 a ", "On Elm St Mill Dr ", "5–10 km, 1/2 a cup, x ≤ 5. ", "word ", "5 m/s² 1h 30m ", "A A A 1 2 3 ", "aaaaaaaaaa",
        ]
        for piece in pieces {
            let text = String(String(repeating: piece, count: 4000 / piece.count + 1).prefix(4000))
            let start = ContinuousClock.now
            for language in ["en", "zh"] { _ = SpokenForm(of: text, language: language) }
            XCTAssertLessThan(ContinuousClock.now - start, .seconds(1), piece)
        }
    }

    // MARK: Ranges

    func testRangesMapFromTheWordsBackToTheSymbols() {
        let source = "a 100μm gap and μ here" as NSString
        let form = SpokenForm(of: source as String, language: "en")
        let spoken = form.text as NSString
        for (word, expected) in [("gap", "gap"), ("micro metre", "μm"), ("metre", "μm"), ("mu", "μ"), ("here", "here"), ("a", "a")] {
            let back = form.sourceRange(ofSpoken: spoken.range(of: word))
            XCTAssertEqual(source.substring(with: back), expected, word)
        }
    }

    /// The highlight stays on "(" while it is read, not on the letter after it.
    func testARangeThatEndsBeforeTheWordsStopsBeforeTheSymbol() {
        for (text, word, language) in [("See (α) below", "(", "en"), ("Take 2µg daily", "2", "en"), ("Use 10Ω", "10", "en"), ("读出σ值", "读出", "zh")] {
            let form = SpokenForm(of: text, language: language)
            let back = form.sourceRange(ofSpoken: (form.text as NSString).range(of: word))
            XCTAssertEqual((text as NSString).substring(with: back), word, text)
        }
        let form = SpokenForm(of: "a μ", language: "en")
        XCTAssertEqual(form.sourceRange(ofSpoken: NSRange(location: 2, length: 0)).length, 0)
    }

    func testALettersTranscriptionMovesToItsNameAndAUnitsIsDropped() throws {
        let source = "The μ and 10 Ω of it" as NSString
        let form = SpokenForm(of: source as String, language: "en")
        let spoken = form.text as NSString
        let moved = try XCTUnwrap(form.spokenRange(ofSource: source.range(of: "μ")))
        XCTAssertEqual(spoken.substring(with: moved), "mu")
        XCTAssertNil(form.spokenRange(ofSource: source.range(of: "Ω")), "“ohms” is not the transcription's “ohm”")
        let it = try XCTUnwrap(form.spokenRange(ofSource: source.range(of: "it")))
        XCTAssertEqual(spoken.substring(with: it), "it")
        XCTAssertNil(form.spokenRange(ofSource: NSRange(location: 0, length: 5)), "a part that only overlaps a symbol")
    }

    func testAUnitOnItsOwnIsReadInEnglish() {
        for unit in ["µm", "μg", "kΩ", " μs "] { XCTAssertTrue(SpokenForm.isUnit(unit), unit) }
        for text in ["mm", "μα", "μ2", "5 μm", "music", ""] { XCTAssertFalse(SpokenForm.isUnit(text), text) }
        XCTAssertEqual(HeadwordReadings.language(sourceLanguage: "el", headword: "µm", groups: []), "en")
    }
}
