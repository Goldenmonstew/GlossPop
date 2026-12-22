import Foundation

/// What units are called, on their own and in "m²", "MB/s" or "m s⁻¹".
enum SpokenUnit {
    struct Name: Sendable {
        let one: String
        let many: String
        let chinese: String
    }

    /// Units with a micro or ohm sign, which voices misread wherever they stand.
    static let symbolic = "\(micro)(?:mol|m|sec|s|g|[Ll]|A|V|W|F|H|N|J|M|Pa|T|C|Sv|Gy|rad|eV|\(ohm))|[kMGm]\(ohm)"
    static let ohm = #"[\x{3A9}\x{2126}]"#
    private static let micro = #"[\x{B5}\x{3BC}]"#
    /// The units that are measured in, and those that something is measured per. "5 A/B tests" and "5 N/A" are kept
    /// out by the second list.
    static let measured = alternatives(plain.keys.filter { $0 != "K" }) + "|" + symbolic
    static let divisor = alternatives([
        "s", "sec", "second", "min", "minute", "h", "hr", "hour", "d", "day", "wk", "week", "mo", "month", "yr", "year",
        "m", "km", "cm", "mm", "dm", "ft", "mi", "mile", "kg", "g", "mg", "lb", "oz", "t", "l", "L", "ml", "mL", "dl", "dL", "gallon",
        "ha", "mol", "kWh", "K",
    ])
    static let length = alternatives(["m", "km", "cm", "mm", "dm", "in", "ft", "yd", "mi"])

    /// Longer symbols first, so that "mm" is not read as "m" and something else.
    static func alternatives(_ symbols: some Collection<String>) -> String {
        symbols.sorted { ($0.count, $0) > ($1.count, $1) }.joined(separator: "|")
    }

    static func name(of symbol: String) -> Name? {
        if let known = plain[symbol] { return known }
        guard let first = symbol.unicodeScalars.first else { return nil }
        let rest = String(symbol.unicodeScalars.dropFirst())
        switch first.value {
        case 0xB5, 0x3BC:
            // Voices read these run together as printed; the others are safer apart ("micro metre", since
            // "micrometre" may be read as the instrument).
            let prefix = ["g", "s", "sec", "A"].contains(rest) ? "micro" : "micro "
            return name(ofBase: rest).map { Name(one: prefix + $0.one, many: prefix + $0.many, chinese: "微" + $0.chinese) }
        case 0x3A9, 0x2126:
            return rest.isEmpty ? Name(one: "ohm", many: "ohms", chinese: "欧姆") : nil
        default:
            guard let (prefix, chinese) = prefixes[Character(first)],
                  rest.range(of: "^\(ohm)$", options: .regularExpression) != nil else { return nil }
            return Name(one: prefix + " ohm", many: prefix + " ohms", chinese: chinese + "欧")
        }
    }

    /// "5 [m²]", "1 [MB/s]", "9.8 [m s⁻²]": the first unit is one or several, the ones it is measured per are one.
    static func reading(of expression: String, isSingular: Bool, in language: SpokenLanguage) -> String? {
        let text = expression as NSString
        var factors: [(name: Name, symbol: String, power: Int, isUnder: Bool)] = []
        var location = 0
        for match in factor?.matches(in: expression, range: NSRange(location: 0, length: text.length)) ?? [] {
            guard match.range.location == location else { return nil }
            location = NSMaxRange(match.range)
            func group(_ index: Int) -> String { match.range(at: index).length > 0 ? text.substring(with: match.range(at: index)) : "" }
            let symbol = group(2), exponent = group(3)
            guard let name = name(of: symbol) else { return nil }
            let power = exponent.hasSuffix("²") || exponent == "2" ? 2 : exponent.hasSuffix("³") || exponent == "3" ? 3 : 1
            factors.append((name, symbol, power, group(1).contains("/") || exponent.hasPrefix("⁻")))
        }
        guard location > 0, location == text.length else { return nil }
        let over = factors.filter { !$0.isUnder }, under = factors.filter(\.isUnder)
        switch language {
        case .english:
            let measured = over.enumerated().map { index, unit in
                powered(isSingular || index < over.count - 1 ? unit.name.one : unit.name.many, unit.symbol, unit.power, in: language)
            }
            return (measured + under.map { "per " + powered($0.name.one, $0.symbol, $0.power, in: language) }).joined(separator: " ")
        case .chinese:
            return (over.map { powered($0.name.chinese, $0.symbol, $0.power, in: language) }
                + under.map { "每" + powered($0.name.chinese, $0.symbol, $0.power, in: language) }).joined()
        }
    }

    /// "square metre", but "second squared".
    private static func powered(_ name: String, _ symbol: String, _ power: Int, in language: SpokenLanguage) -> String {
        guard power > 1 else { return name }
        let isLength = symbol.hasSuffix("m") || ["in", "ft", "yd", "mi"].contains(symbol)
        switch language {
        case .english: return isLength ? (power == 2 ? "square " : "cubic ") + name : name + (power == 2 ? " squared" : " cubed")
        case .chinese: return (isLength ? (power == 2 ? "平方" : "立方") : (power == 2 ? "二次方" : "三次方")) + name
        }
    }

    /// Whether `text` is one unit with a micro or ohm sign.
    static func isSymbolic(_ text: String) -> Bool {
        text.range(of: "^(?:(?:\(symbolic))|\(micro)(?:m[²³23]|[²³])|\(ohm))$", options: .regularExpression) != nil
    }

    private static let factor = try? NSRegularExpression(
        pattern: "( ?/ ?|[ \\x{A0}\\x{2009}\\x{202F}·⋅])?(\(measured)|K|\(ohm))([²³23]|⁻[¹²³])?"
    )

    private static func name(ofBase base: String) -> Name? {
        if base.range(of: "^\(ohm)$", options: .regularExpression) != nil { return Name(one: "ohm", many: "ohms", chinese: "欧") }
        return bases[base] ?? plain[base]
    }

    private static let prefixes: [Character: (String, String)] = [
        "k": ("kilo", "千"), "M": ("mega", "兆"), "G": ("giga", "吉"), "m": ("milli", "毫"),
    ]

    private static func named(_ one: String, _ chinese: String, many: String? = nil) -> Name {
        Name(one: one, many: many ?? one + "s", chinese: chinese)
    }

    /// Units that are only written out here with a micro sign before them.
    private static let bases: [String: Name] = [
        "F": named("farad", "法"), "H": named("henry", "亨", many: "henries"), "M": named("molar", "摩尔每升", many: "molar"),
        "T": named("tesla", "特斯拉", many: "tesla"), "C": named("coulomb", "库仑"), "Sv": named("sievert", "西弗"), "Gy": named("gray", "戈瑞"),
        "rad": named("radian", "弧度"), "eV": named("electron volt", "电子伏"),
    ]

    private static let plain: [String: Name] = [
        "m": named("metre", "米"), "km": named("kilometre", "公里"), "dm": named("decimetre", "分米"), "cm": named("centimetre", "厘米"),
        "mm": named("millimetre", "毫米"), "nm": named("nanometre", "纳米"), "in": named("inch", "英寸", many: "inches"),
        "ft": named("foot", "英尺", many: "feet"), "yd": named("yard", "码"), "yds": named("yard", "码"), "mi": named("mile", "英里"), "mile": named("mile", "英里"),
        "ha": named("hectare", "公顷"),
        "fl oz": named("fluid ounce", "液量盎司"), "mcg": named("microgram", "微克"),
        "g": named("gram", "克"), "kg": named("kilogram", "千克"), "mg": named("milligram", "毫克"), "ng": named("nanogram", "纳克"),
        "t": named("tonne", "吨"), "lb": named("pound", "磅"), "lbs": named("pound", "磅"), "oz": named("ounce", "盎司"),
        "l": named("litre", "升"), "L": named("litre", "升"), "dl": named("decilitre", "分升"), "dL": named("decilitre", "分升"),
        "cl": named("centilitre", "厘升"), "ml": named("millilitre", "毫升"), "mL": named("millilitre", "毫升"), "gallon": named("gallon", "加仑"),
        "s": named("second", "秒"), "sec": named("second", "秒"), "second": named("second", "秒"), "ms": named("millisecond", "毫秒"),
        "min": named("minute", "分钟"), "minute": named("minute", "分钟"), "h": named("hour", "小时"), "hr": named("hour", "小时"),
        "hour": named("hour", "小时"), "d": named("day", "天"), "day": named("day", "天"), "wk": named("week", "周"), "week": named("week", "周"),
        "mo": named("month", "月"), "month": named("month", "月"), "yr": named("year", "年"), "year": named("year", "年"),
        "B": named("byte", "字节"), "kB": named("kilobyte", "千字节"), "KB": named("kilobyte", "千字节"), "MB": named("megabyte", "兆字节"),
        "GB": named("gigabyte", "吉字节"), "TB": named("terabyte", "太字节"), "kb": named("kilobit", "千比特"), "Kb": named("kilobit", "千比特"),
        "Mb": named("megabit", "兆比特"), "Gb": named("gigabit", "吉比特"), "Mbit": named("megabit", "兆比特"), "Gbit": named("gigabit", "吉比特"),
        "J": named("joule", "焦"), "kJ": named("kilojoule", "千焦"), "cal": named("calorie", "卡"), "kcal": named("kilocalorie", "千卡"),
        "W": named("watt", "瓦"), "kW": named("kilowatt", "千瓦"), "MW": named("megawatt", "兆瓦"), "kWh": named("kilowatt hour", "千瓦时"),
        "mAh": named("milliamp hour", "毫安时"), "dB": named("decibel", "分贝"), "kHz": named("kilohertz", "千赫", many: "kilohertz"),
        "MHz": named("megahertz", "兆赫", many: "megahertz"), "GHz": named("gigahertz", "吉赫", many: "gigahertz"),
        "mol": named("mole", "摩尔"), "mmol": named("millimole", "毫摩尔"), "V": named("volt", "伏"), "mV": named("millivolt", "毫伏"),
        "kV": named("kilovolt", "千伏"), "A": named("amp", "安"), "mA": named("milliamp", "毫安"), "N": named("newton", "牛"),
        "kN": named("kilonewton", "千牛"), "Pa": named("pascal", "帕"), "kPa": named("kilopascal", "千帕"), "MPa": named("megapascal", "兆帕"),
        "K": named("kelvin", "开", many: "kelvin"),
    ]
}

/// "three quarters", "四分之三".
enum SpokenFraction {
    /// nil for one that is not read as a part of something ("3/2", "9/11"). `one` is the word for a single part.
    static func english(_ numerator: Int, _ denominator: Int, one: String) -> String? {
        guard numerator > 0, numerator < denominator, let part = parts[denominator] else { return nil }
        guard numerator > 1 else { return (one == "a" && part.hasPrefix("e") ? "an" : one) + " " + part }
        return (numerator <= numerals.count ? numerals[numerator - 1] : String(numerator)) + " " + part + "s"
    }

    static func chinese(_ numerator: Int, _ denominator: Int) -> String? {
        guard numerator > 0, numerator < denominator, parts[denominator] != nil else { return nil }
        return chinese(denominator) + "分之" + chinese(numerator)
    }

    private static func chinese(_ number: Int) -> String {
        let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        let tens = number / 10
        return (tens == 0 ? "" : tens == 1 ? "十" : digits[tens] + "十") + digits[number % 10]
    }

    private static let numerals = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    private static let parts = [
        2: "half", 3: "third", 4: "quarter", 5: "fifth", 6: "sixth", 7: "seventh", 8: "eighth", 9: "ninth", 10: "tenth", 12: "twelfth",
        16: "sixteenth", 20: "twentieth", 32: "thirty-second",
    ]
}

/// "squared", "to the minus 3", "to the power of n plus 1".
enum SpokenPower {
    /// `superscript` is raised ("⁻³") or written after a caret ("^-3").
    static func reading(of superscript: String, afterNumber: Bool, in language: SpokenLanguage) -> String {
        let power = superscript.decomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "^", with: "").replacingOccurrences(of: "-", with: "−")
        // A sign at the end is a charge or a mark: "A⁺", "M²⁺".
        let isMark = power.hasSuffix("+") || power.hasSuffix("−")
        switch language {
        case .english:
            let words = power.replacingOccurrences(of: "+", with: " plus ").replacingOccurrences(of: "−", with: " minus ")
                .split(separator: " ").joined(separator: " ")
            if isMark { return words }
            if power == "2" || power == "3" { return power == "2" ? "squared" : "cubed" }
            return (power.hasPrefix("−") ? "to the " : "to the power of ") + words
        case .chinese:
            // The first sign belongs to the number behind it, any other is between two.
            let hasSign = isMark || power.hasPrefix("−") || power.hasPrefix("+")
            let sign = hasSign ? power.prefix(isMark ? power.count : 1) : ""
            let words = sign.replacingOccurrences(of: "−", with: "负").replacingOccurrences(of: "+", with: "正")
                + power.dropFirst(sign.count).replacingOccurrences(of: "−", with: "减").replacingOccurrences(of: "+", with: "加")
            if isMark { return words }
            // "5平方" alone would be five square metres.
            if power == "2" || power == "3" { return (afterNumber ? "的" : "") + (power == "2" ? "平方" : "立方") }
            return "的" + words + "次方"
        }
    }
}

/// "Fe³⁺" letter by letter: "F E 3 plus".
enum SpokenFormula {
    /// nil for what is not a formula, and for one that voices spell by themselves: they take a run of letters for a
    /// word when it has a small letter or is "NO", "SO" or "OH" ("H₂O", "CO₂" and "C₆H₁₂O₆" have none), and never
    /// read a charge or the mass of an isotope.
    static func reading(of formula: String, in language: SpokenLanguage) -> String? {
        func has(_ pattern: String) -> Bool { formula.range(of: pattern, options: .regularExpression) != nil }
        guard has("[⁺⁻+]|^[⁰¹²³⁴-⁹]") || (has("[₀-ₜ]") && has(#"\p{Ll}|[NS]O|OH"#)),
              isMadeOfElements(formula) else { return nil }
        // A smaller number, or one before a word, belongs to a note: "¹See", "¹²In 2019".
        if has("^[⁰¹²³⁴-⁹]"), !has("^[⁰¹²³⁴-⁹]{2,3}(?!(?:He|In|As|At|Be|Am)$)[A-Z]") { return nil }
        var words: [String] = []
        var kind = Kind.letter
        for character in formula {
            let next = Kind(character)
            let plain = String(character).decomposedStringWithCompatibilityMapping
            switch next {
            case .bracket: break
            case .letter: words.append(plain.uppercased())
            case .charge:
                let isPlus = plain == "+"
                switch language {
                case .english: words.append(isPlus ? "plus" : "minus")
                case .chinese: words[words.count - 1] += isPlus ? "正" : "负"
                }
            case .number, .subscripted, .superscripted:
                if next == kind { words[words.count - 1] += plain } else { words.append(plain) }
            }
            kind = next
        }
        return words.joined(separator: " ")
    }

    private enum Kind {
        case letter, number, subscripted, superscripted, charge, bracket

        init(_ character: Character) {
            switch character {
            case "⁺", "⁻", "+": self = .charge
            case "(", ")": self = .bracket
            case "0"..."9": self = .number
            case "₀"..."ₜ": self = .subscripted
            case "⁰", "¹", "²", "³", "⁴"..."⁹": self = .superscripted
            default: self = .letter
            }
        }
    }

    private static func isMadeOfElements(_ formula: String) -> Bool {
        var symbol = ""
        for character in formula + "." {
            if ("a"..."z").contains(character) { symbol.append(character); continue }
            if !symbol.isEmpty, !elements.contains(symbol) { return false }
            symbol = ("A"..."Z").contains(character) ? String(character) : ""
        }
        return true
    }

    private static let elements = Set("""
        H He Li Be B C N O F Ne Na Mg Al Si P S Cl Ar K Ca Sc Ti V Cr Mn Fe Co Ni Cu Zn Ga Ge As Se Br Kr Rb Sr Y Zr Nb Mo Tc Ru Rh Pd \
        Ag Cd In Sn Sb Te I Xe Cs Ba La Ce Pr Nd Pm Sm Eu Gd Tb Dy Ho Er Tm Yb Lu Hf Ta W Re Os Ir Pt Au Hg Tl Pb Bi Po At Rn Fr Ra Ac Th \
        Pa U Np Pu Am Cm
        """.split(separator: " ").map(String.init))
}

/// "σ" as "sigma" and "西格玛".
enum SpokenLetter {
    static func name(of letter: String, in language: SpokenLanguage) -> String? {
        guard let name = GreekLetterName.reading(of: letter == "\u{2206}" ? "\u{394}" : letter)?.name else { return nil }
        return language == .english ? name : chinese[name]
    }

    private static let chinese: [String: String] = [
        "alpha": "阿尔法", "beta": "贝塔", "gamma": "伽马", "delta": "德尔塔", "epsilon": "艾普西龙", "zeta": "泽塔",
        "eta": "伊塔", "theta": "西塔", "iota": "约塔", "kappa": "卡帕", "lambda": "兰姆达", "mu": "缪", "nu": "纽",
        "xi": "克西", "omicron": "奥密克戎", "pi": "派", "rho": "柔", "sigma": "西格玛", "tau": "陶", "upsilon": "宇普西龙",
        "phi": "斐", "chi": "希", "psi": "普西", "omega": "欧米伽", "ohm": "欧姆",
    ]
}

/// The single characters for Roman numerals: "Ⅻ", "ⅳ".
enum SpokenNumeral {
    /// The letters they are written with otherwise.
    static func letters(_ numeral: String) -> String { numeral.decomposedStringWithCompatibilityMapping }

    static func value(_ numeral: String) -> String? {
        let values: [Character: Int] = ["I": 1, "V": 5, "X": 10, "L": 50, "C": 100, "D": 500, "M": 1000]
        let digits = letters(numeral).uppercased().compactMap { values[$0] }
        guard !digits.isEmpty, digits.count == letters(numeral).count else { return nil }
        let total = digits.indices.reduce(0) { sum, index in
            sum + (index + 1 < digits.count && digits[index] < digits[index + 1] ? -digits[index] : digits[index])
        }
        return String(total)
    }
}
