import Foundation

/// One thing voices drop or misread: what it looks like, what has to stand around it, and the words a voice is given
/// for it. Only the sign is replaced, so its words always lead back to exactly those characters; `after` and `before`
/// are look-around, and what they find is read as it is. A language without words here is one whose voices already
/// read the sign right.
struct SpokenRule: Sendable {
    /// nil when it does not compile, which a test rules out.
    let pattern: NSRegularExpression?
    let english: SpokenWording?
    let chinese: SpokenWording?
    /// A Greek letter's name keeps the transcription a passage gives the letter.
    let isLetterName: Bool

    init(
        after: String = "", _ sign: String, before: String = "", english: SpokenWording? = nil, chinese: SpokenWording? = nil,
        isLetterName: Bool = false
    ) {
        // A sign with a stroke through it says the opposite.
        pattern = try? NSRegularExpression(pattern: "\(after)(?:\(sign))(?!\\x{338})\(before)")
        self.english = english
        self.chinese = chinese
        self.isLetterName = isLetterName
    }

    /// A sign whose words are worked out for either language.
    init(after: String = "", _ sign: String, before: String = "", both wording: SpokenWording, isLetterName: Bool = false) {
        self.init(after: after, sign, before: before, english: wording, chinese: wording, isLetterName: isLetterName)
    }

    struct Replacement {
        let range: NSRange
        let words: String
        /// The rule's place in the table.
        let rule: Int
    }

    /// What is replaced in `source`, in its order. Where two rules find the same characters, the one that comes
    /// first in the table has them.
    static func replacements(in source: String, for language: SpokenLanguage) -> [Replacement] {
        let text = source as NSString
        var taken = IndexSet()
        var found: [Replacement] = []
        for (index, rule) in table.enumerated() {
            guard let wording = language == .english ? rule.english : rule.chinese else { continue }
            for result in rule.pattern?.matches(in: source, range: NSRange(location: 0, length: text.length)) ?? [] {
                let range = result.range
                guard range.length > 0, !taken.intersects(integersIn: range.location..<NSMaxRange(range)),
                      let words = wording.words(for: SpokenMatch(result, in: text, language: language)) else { continue }
                taken.insert(integersIn: range.location..<NSMaxRange(range))
                found.append(Replacement(range: range, words: words, rule: index))
            }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }
}

/// The words for a sign.
enum SpokenWording: Sendable, ExpressibleByStringLiteral {
    case words(String)
    /// For one of it ("1 ℃", "a 24h clock") and for several.
    case counted(String, String)
    /// Made from what was found; nil leaves it as it is.
    case made(@Sendable (SpokenMatch) -> String?)

    init(stringLiteral words: String) { self = .words(words) }

    func words(for match: SpokenMatch) -> String? {
        switch self {
        case .words(let words): words
        case .counted(let one, let many): match.isSingular ? one : many
        case .made(let make): make(match)
        }
    }
}

// MARK: - The table

extension SpokenRule {
    static let table: [SpokenRule] = [formulae, numbers, ranges, units, amounts, abbreviations, greekLetters, maths].flatMap { $0 }

    // MARK: Pieces of patterns

    /// A space inside a line, the thin and no-break ones included.
    private static let space = #"[ \x{A0}\x{2009}\x{202F}]"#
    private static let greek = #"\x{B5}\x{2126}\x{2206}\x{370}-\x{3FF}\x{1F00}-\x{1FFF}"#
    /// Only Latin and Greek letters bound a sign: Chinese puts no space around one ("直径5 μm的颗粒").
    private static let letter = #"[\p{Latin}\#(greek)]"#
    private static let start = #"(?<!\#(letter)|\p{N})"#
    private static let end = #"(?!\#(letter)|\p{N})"#
    /// "½" and the like.
    private static let vulgar = #"\x{BC}-\x{BE}\x{2150}-\x{215E}"#
    private static let raised = "⁰¹²³⁴-⁹"
    /// Everything a range is written with, for a character class: hyphens, dashes and the minus sign.
    private static let dashes = "‐‑‒–—−-"
    private static let afterNumber = "(?<=[0-9\(vulgar)]\(space)?|[\(raised)]\(space))"
    /// Where a number of its own starts, not the rest of a decimal, a date or a code.
    private static let numberStart = #"(?<!\#(letter)|[\p{N}.,/:-])"#
    /// A letter that stands for a value: "x", "n₁", "λ", and the one in "2x".
    private static let variable = #"(?<!\p{Latin}|['’])\#(letter)[0-9₀-₉]{0,2}"#
    private static let variableAhead = #"\#(letter)[0-9₀-₉]{0,2}(?!\#(letter)|\p{N}|['’])"#
    /// What a sign of arithmetic stands after and before.
    private static let operand = #"(?:[0-9)\]}%°\#(raised)]|\#(variable))"#
    private static let afterOperand = "(?<=\(operand)\(space)?)"
    private static let beforeOperand = #"(?=\#(space)?(?:[-−+±]?\.?[0-9]|[(（\[√∞]|\#(variableAhead)))"#

    // MARK: Chemistry

    private static let formula = SpokenWording.made { SpokenFormula.reading(of: $0.text, in: $0.language) }
    private static let formulae: [SpokenRule] = [
        // "Fe³⁺", "SO₄²⁻", "H₂SO₄", "¹⁴C"
        SpokenRule(
            after: start,
            #"[\#(raised)]{0,3}(?:[A-Z][a-z]?[₀-₉ₓₙ]{0,3}|\((?:[A-Z][a-z]?[₀-₉]{0,3}){1,6}\)[₀-₉]{0,3}){1,12}(?:[\#(raised)]{0,2}[⁺⁻])?"#,
            before: end, both: formula
        ),
        // "Ca2+", "Na+"; not "A+" or "HBO+"
        SpokenRule(
            after: start, #"(?:Li|Na|Mg|Al|Ca|Ti|Cr|Mn|Fe|Co|Ni|Cu|Zn|Rb|Sr|Ag|Cd|Sn|Cs|Ba|Hg|Pb)[1-4]?\+"#,
            before: end + #"(?!\+)"#, both: formula
        ),
    ]

    // MARK: Numbers

    /// Not a group of a telephone number, or of another number that is told digit by digit.
    private static let notTelephone = #"(?<![0-9)]\#(space))(?<!\b(?i:call|ring|phone|tel|dial|fax|text|mobile|number|code|pin|ref|id|no)"#
        + #"[.:]?\#(space)?)(?<!(?:电话|電話|手机|手機|传真|傳真|号码|號碼|拨打|撥打)[:：]?\#(space)?)"#
    private static let fraction = "([1-9][0-9]?)/([1-9][0-9]?)"
    /// Not a day and month ("We met on 1/2") or one of so many ("Part 1/2 of it").
    private static let notNumbered = #"(?<!\b(?i:on|page|part|step|slide|chapter|episode|volume|section|question|round|row|unit|lesson|"#
        + #"level|no\.?)\#(space))"#
    private static let notDated = #"(?<!\b(?i:by|before|after|until|till|since|from|due|dated)\#(space))"#
    /// What is measured out, one of it: "3/4 mile". "2/3 days" and "3/4 hours" are two or three, three or four.
    private static let measure = "inch|foot|yard|mile|metre|meter|kilometre|kilometer|acre|hectare|second|minute|hour|day|week|month|year|"
        + "cup|tsp|tbsp|teaspoon|tablespoon|pint|quart|gallon|litre|liter|pound|lb|ounce|oz|gram|kilogram|kilo|ton|tonne"
    private static let chineseMeasure = "的(?!会|會|机票|機票|航班|课|課|票|考试|考試|活动|活動|火车|火車|酒店|预约|預約|比赛|比賽|演出|快递|快遞|订单|訂單|邮件|郵件|面试|面試)|以上|以下|左右|多数|多數|杯|勺|匙|茶匙|汤匙|个|個|块|塊|片|斤|公斤|千克|克|磅|英寸|英尺|英里|公里|米|厘米|寸|份|升|"
        + "毫升|瓶|碗|圈|天|kg|g|km|cm|mm|m|lbs?"

    private static let numbers: [SpokenRule] = [
        // "10 000 000", also with the thin or no-break spaces meant for it. With plain ones a number has to end in
        // "000", or to have three groups and go on as a sentence: "2 500 mg tablets" are two, and "(30 144 255)" may
        // be three columns.
        SpokenRule(
            after: #"(?<!\#(letter)|[\p{N}.,/:+]|[0-9][\#(dashes)])\#(notTelephone)"#,
            #"[1-9][0-9]{0,2}(?:[\x{A0}\x{2009}\x{202F}][0-9]{3})+|[1-9][0-9]{0,2}(?: [0-9]{3})* 000|"#
                + #"[1-9][0-9]?(?: [0-9]{3}){2,3}(?= \p{Ll}|[.,;:!?](?:\s|$))"#,
            before: #"(?![0-9]|,[0-9]|\.[0-9]{3}(?![0-9])|\#(space)?[-–][0-9]|\#(space)[0-9])"#,
            both: .made { $0.text.replacingOccurrences(of: space, with: ",", options: .regularExpression) }
        ),
        // "2 1/2 cups", "4 1/2 lbs"
        SpokenRule(
            after: "(?<=\(numberStart)[0-9]{1,3})", space + fraction, before: "(?![0-9/]|[.,][0-9])",
            english: .made { SpokenFraction.english($0.number(1), $0.number(2), one: "a").map { "and " + $0 } },
            chinese: .made { SpokenFraction.chinese($0.number(1), $0.number(2)).map { "又" + $0 } }
        ),
        // "1/2 a cup", "1/2 price", "3/4 of a cup", "1/3 the size"
        SpokenRule(
            after: numberStart + notNumbered, "1/2",
            before: #"(?=\#(space)(?:an?|my|your|his|her|its|our|their)\#(space)|[- ](?:price|time|way|dozen)\b)"#, english: "half"
        ),
        SpokenRule(
            after: numberStart + notNumbered, fraction, before: #"(?=\#(space)(?:(?:and|or|to)\#(space)\#(fraction)\#(space))?of\b)"#,
            english: partOf
        ),
        SpokenRule(after: numberStart + notNumbered + notDated, fraction, before: #"(?=\#(space)the\b)"#, english: partOf),
        // "3/4 mile", "a 1/2-inch bolt", "a 2/3 majority"
        SpokenRule(
            after: numberStart + notNumbered, fraction,
            before: #"(?=[- ](?:\#(measure)|majority|full|empty)\b|\#(space)?(?:kg|g|km|cm|mm|m|ft)\#(end))"#,
            english: .made { SpokenFraction.english($0.number(1), $0.number(2), one: "one") }
        ),
        SpokenRule(
            after: numberStart, fraction, before: #"(?=\#(space)?(?:\#(chineseMeasure))(?!\p{Latin}))"#,
            chinese: .made { SpokenFraction.chinese($0.number(1), $0.number(2)) }
        ),
        // "open 24/7"; "on 24/7" is a day in July
        SpokenRule(
            after: numberStart + notNumbered, "24/7", before: "(?![0-9/]|[.,][0-9])", english: "twenty-four seven", chinese: "7天24小时"
        ),
        // "1.2e-6"
        SpokenRule(
            after: #"(?=[eE][-−])(?<=(?<!\#(letter)|[\p{N}.,])[0-9]{1,3}(?:\.[0-9]{1,12})?)"#, "[eE][-−]0*([1-9][0-9]{0,2})",
            before: #"(?!\#(letter)|\p{N}|\.[0-9]|-)"#,
            english: .made { "times 10 to the minus " + $0.groups[1] }, chinese: .made { "乘以10的负" + $0.groups[1] + "次方" }
        ),
    ]

    /// "half of it", "a third of it", "three quarters of it".
    private static let partOf = SpokenWording.made {
        $0.text == "1/2" ? "half" : SpokenFraction.english($0.number(1), $0.number(2), one: "a")
    }

    // MARK: Ranges

    /// Things that are numbered. "Figure 3-5" may be the fifth of the third chapter, so only more than one of them.
    private static let numbered = #"pages?|pp?\.?|units?|chapters?|ch(?:aps?)?\.|sections?|secs?\.|lines?|verses?|vv?\.|questions?|"#
        + #"exercises|steps?|figures|figs\.?|tables|volumes?|vols?\.|parts?|lessons?|weeks?|days?|years?|ages?|aged|grades?|levels?|nos\.|"#
        + #"rows?|paragraphs?|paras?\.?|articles?|items|episodes?|seasons?|acts?|scenes?|books?|stages?"#
    /// Looked for before the long contexts, which would otherwise be tried at every character.
    private static let atDash = #"(?=\#(space)?[\#(dashes)])"#
    /// A minus sign with spaces around it takes away.
    private static let dash = "\(space)(?!−)[\(dashes)]\(space)|[\(dashes)]"
    private static let afterFirstNumber = atDash
        + #"(?<=(?<!\#(letter)|[\p{N}.,:/^=×÷*+\#(dashes)])(?<![=×÷*+]\#(space))[0-9]{1,4}(?:[.,][0-9]{1,3})?%?)"#
    private static let secondNumber = #"[0-9]{1,4}(?:[.,][0-9]{1,3})?"#
    /// The first number after "pages", or one further on in "pages 10-12, 15-20 and 22-25".
    private static let afterNumbered = atDash + #"(?<=\b(?i:\#(numbered))\#(space)?"#
        + #"(?:[0-9]{1,4}(?:[\#(dashes)][0-9]{1,4})?(?:,\#(space)?|\#(space)(?:and|or)\#(space))){0,3}(?<![0-9])[0-9]{1,4})"#
    private static let plural = #"(?!(?:this|thus|plus|minus|versus|less|unless|across|perhaps|always|towards|loss|series|whereas|besides|"#
        + #"sometimes|afterwards|equals|gives|yields|means|makes|leaves|does|goes|wins|loses|looks|seems|becomes|remains|shows|comes|"#
        + #"counts|weekdays|weekends|mornings|evenings|nights)\b)[a-z]{3,}s\b"#
    /// What Chinese numbers and counts, so that "2–0" stays a score.
    private static let chineseCounted = "单元|單元|部分|年级|年級|页|頁|章|节|節|课|課|集|期|条|條|段|行|题|題|回|卷|册|冊|届|屆|层|層|步|号|號|名|人|个|個|位|次|倍|"
        + "天|日|(?:周|週)(?!年)|年|月|岁|歲|(?:点|點)(?!球)|分(?!析)|秒|小时|小時|元|块|塊|万|萬|千|百|亿|億|米|厘米|毫米|公(?:里|斤|分|顷|頃|尺)|克|斤|吨|噸|升|度|"
        + "级|級|片|粒|颗|顆|支|滴|勺|匙|杯|碗|瓶|盒|袋|包|件|张|張|台|辆|輛|间|間|种|種|只|隻|家|晚|顿|頓|％|%|°|℃"
    /// Units voices read right by themselves, but which make "60-70 mph" no less of a range.
    private static let readUnits = "mph|kph|mpg|rpm|bpm|psi|px|dB|Hz|kHz|MHz|GHz|Mbps|Gbps"
    private static let to = SpokenWording.made { $0.isRange && !$0.isPluralName ? "to" : nil }
    private static let chineseTo = SpokenWording.made { $0.isRange && !$0.isAircraft ? "至" : nil }
    private static let days = "(?:Mon(?:day)?|Tue(?:s(?:day)?)?|Wed(?:s|nesday)?|Thu(?:r(?:s(?:day)?)?)?|Fri(?:day)?|Sat(?:urday)?|Sun(?:day)?)"
    private static let months = "(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sept?(?:ember)?|Oct(?:ober)?|"
        + "Nov(?:ember)?|Dec(?:ember)?)"
    /// Without the minus sign that takes away, as in English.
    private static let chineseDash = "\(space)(?!−)[~～—\(dashes)]\(space)|[~～—\(dashes)]"
    private static let chineseWeek = "(?:周|週|星期|礼拜|禮拜)"
    /// Not "010", the beginning of a telephone number.
    private static let chineseNumber = "(?:[1-9][0-9]{0,2}(?:,[0-9]{3}){1,3}|(?!0[0-9])[0-9]{1,6}(?:[.][0-9]{1,2})?)"
    private static let wonBy = "(?:的比分)?\(space)?(?:输给|輸給|输了|輸了|赢了|贏了|淘汰|力压|力壓|战胜|戰勝|击败|擊敗|领先|領先|落后|落後|取胜|取勝|获胜|獲勝|险胜|險勝|大胜|大勝|小胜|小勝|完胜|完勝|不敌|不敵|"
        + "负于|負於|力克|逆转|逆轉|告负|告負|惜败|惜敗|战平|戰平)"

    private static let ranges: [SpokenRule] = [
        // "Unit 5–7", "pages 10-20"
        SpokenRule(
            after: afterNumbered, "\(space)[\(dashes)]\(space)|[\(dashes)]",
            before: #"(?=[0-9]{1,4}(?!\p{N}|\#(space)?[\#(dashes)]\#(space)?[0-9]|/[0-9]))"#,
            english: .made { $0.isRange || $0.isShortenedPageRange ? "to" : nil }
        ),
        // "5–10 km", "5-10 minute walk", "7-9 pm"
        SpokenRule(
            after: afterFirstNumber, dash,
            before: #"(?=\#(secondNumber)(?:\#(space)?(?:[%°℃℉]|[ap]\.?m\b|(?:(?:\#(SpokenUnit.measured))[²³]?|\#(readUnits))\#(end)(?!\.\p{L})(?<!\bin))"#
                + #"|[- \x{A0}](?:per ?cent|people|children|men|women|feet|(?:\#(measure))(?:e?s)?)\b))"#,
            english: to
        ),
        // "150-200 words"; not "won 1–2 on Sunday"
        SpokenRule(
            after: afterFirstNumber, dash, before: #"(?=\#(secondNumber)\#(space)\#(plural))"#,
            english: .made { $0.isRange && !$0.isNumericName ? "to" : nil }
        ),
        // "£5–10"
        SpokenRule(
            after: "(?<=\(currency)\(space)?\(secondNumber))", "(?!−)[\(dashes)]", before: #"(?=\#(secondNumber)(?!\p{N}|[/\#(dashes)][0-9]))"#,
            english: to
        ),
        // "10:00-12:00"
        SpokenRule(
            after: atDash + #"(?<=(?<!\#(letter)|[\p{N}:：])[0-9]{1,2}[:：][0-5][0-9])"#, dash,
            before: #"(?=[0-9]{1,2}[:：][0-5][0-9](?!\#(letter)|\p{N}))"#, english: "to", chinese: "至"
        ),
        // "Mon–Fri", which sounded like "on Friday"; "Jan–Mar"; their names are written out under `abbreviations`
        SpokenRule(after: atDash + #"(?<=\b\#(days)\.?)"#, dash, before: #"(?=\#(days)\b)"#, english: "to"),
        SpokenRule(after: atDash + #"(?<=\b\#(months)\.?)"#, dash, before: #"(?=\#(months)\b)"#, english: "to"),
        // "2019–20"
        SpokenRule(
            after: atDash + #"(?<=(?<!\#(letter)|[\p{N}.,/\#(dashes)])(?:1[5-9]|20)[0-9]{2})"#, "[\(dashes)]",
            before: #"(?=[0-9]{2}(?!\#(letter)|[\p{N}/\#(dashes)]))"#, english: .made { $0.isYearSpan ? "to" : nil }
        ),
        // "比分3–1", "以2-0战胜"
        SpokenRule(
            after: #"(?<=比分\p{Han}{0,3}[:：]?\#(space)?[0-9]{1,3})"#, chineseDash,
            before: #"(?=[0-9]{1,3}(?!\p{N}|[.:/\#(dashes)]))"#, chinese: "比"
        ),
        SpokenRule(
            after: #"(?<=(?<!\p{N})[0-9]{1,3})"#, chineseDash, before: "(?=[0-9]{1,3}\(wonBy))", chinese: "比"
        ),
        // "阿森纳 1–2 利物浦", but "每天 2–3 杯"
        SpokenRule(
            after: #"(?<=\p{Han}\#(space)[0-9]{1,2})"#, "[–—]", before: #"(?=[0-9]{1,2}\#(space)(?!\#(chineseCounted))\p{Han})"#, chinese: "比"
        ),
        // "周一–周五"
        SpokenRule(
            after: "(?<=\(chineseWeek)[一二三四五六日天])", chineseDash, before: "(?=\(chineseWeek)?[一二三四五六日天])",
            chinese: "至"
        ),
        // "5%-10%", "4月3日–5日", "第3章–第5章"
        SpokenRule(
            after: "(?<=[0-9][%％‰℃°年月日号號点點时時周週章节節页頁课課级級层層楼樓岁歲元])", chineseDash, before: "(?=第?[0-9])", chinese: "至"
        ),
        // "1–2片": without the dash it is twelve of them. "图3–5" is one figure.
        SpokenRule(
            after: #"(?<=(?<!\#(letter)|[\p{N}.,:/~～—\#(dashes)]|[图圖表式例])\#(chineseNumber))"#, "\(space)?[–—]\(space)?",
            before: #"(?=\#(chineseNumber)(?!\p{N}|[.,:/~～—\#(dashes)][0-9]))"#, chinese: chineseTo
        ),
        // "第5–7单元", "20~25℃"
        SpokenRule(
            after: #"(?<=(?<!\#(letter)|[\p{N}.:/~～\#(dashes)])[0-9]{1,4}(?:\.[0-9]{1,2})?)"#, chineseDash,
            before: #"(?=[0-9]{1,4}(?:\.[0-9]{1,2})?\#(space)?(?:\#(chineseCounted)|(?:\#(SpokenUnit.measured))[²³]?\#(end)))"#,
            chinese: chineseTo
        ),
    ]

    // MARK: Units

    private static let measured = "(?:\(SpokenUnit.measured))"
    private static let divisor = "(?:\(SpokenUnit.divisor))[²³]?"
    private static let area = "(?:\(SpokenUnit.length))[²³]"
    private static let currency = "[£$€¥]"
    private static let unit = SpokenWording.made { SpokenUnit.reading(of: $0.text, isSingular: $0.isSingular, in: $0.language) }
    private static let oneUnit = SpokenWording.made { SpokenUnit.reading(of: $0.text, isSingular: true, in: $0.language) }
    private static let manyUnits = SpokenWording.made { SpokenUnit.reading(of: $0.text, isSingular: false, in: $0.language) }
    /// "/wk" by its unit, "/person" as it is written.
    private static let perUnit = SpokenWording.made { match in
        SpokenUnit.reading(of: match.text, isSingular: true, in: match.language)
            ?? (match.language == .english ? "per " + match.text.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) : nil)
    }

    private static let units: [SpokenRule] = [
        // "1 MB/s", "5 kg/m³", "5 mg/kg/day"; "day/s" is one or more days
        SpokenRule(
            after: afterNumber + #"(?![a-z]{3,}/s\#(end))"#, "(?:\(measured)[·⋅])?\(measured)[²³]?(?:(?:/| / )\(divisor)){1,2}",
            before: "\(end)(?!/)", both: unit
        ),
        // "9.8 m s⁻²", "1700 cm⁻¹"; not "10 in s⁻¹" or the variable in "2t⁻²"
        SpokenRule(
            after: afterNumber + "(?!in\(space)|(?<=[0-9])[tdglABJLNVW]⁻)", "(?:\(measured)[²³]?(?:\(space)|[·⋅])){0,2}\(measured)⁻[¹²³]",
            before: end, both: unit
        ),
        // "5 l/100 km", "250mg/5ml"
        SpokenRule(
            after: "(?<=[0-9]\(space)?(?:l|L|ml|mL|g|mg|mcg|[µμ]g|IU|kJ|kcal|kWh))", "/",
            before: "(?=[0-9]{1,4}(?:[.][0-9]{1,2})?\(space)?(?:km|kg|g|ml|mL|l|L)\(end))",
            english: "per", chinese: "每"
        ),
        // "£10/wk", "£5/person", "50p/min", "5%/year"; "£10/m" may be a metre or a month
        SpokenRule(
            after: #"(?<=\#(currency)\#(space)?[0-9][0-9.,]{0,12}(?:\#(space)?(?:k|K|m|bn|million|billion))?|"#
                + #"(?<![0-9])[0-9]{1,2}p|[0-9](?:[%¢]|\#(space)?(?:\#(currency)|°[CF])))"#,
            #"(?:/| / )(?!m\#(end))(?:\#(divisor)|[MGT]B|(?!(?:and|each|free|max|off|per|plus|the)\b)[a-z]{3,12}(?<!s))"#,
            before: end, both: perUnit
        ),
        // "60 beats/min", "5 cells/mm²", "60次/min"
        SpokenRule(
            after: #"(?<=(?<!\#(letter)|[\p{N}/])[0-9]{1,6}(?:[.,][0-9]{1,3})?\#(space)?(?:[a-z]{3,14}|\p{Han}{1,4}))"#,
            #"/(?!s\#(end))\#(divisor)|(?<=[s\p{Han}])/s"#, before: "\(end)(?![-/])", both: perUnit
        ),
        // "5 m²", "per m²", "in cm²", and "m²" by itself
        SpokenRule(after: afterNumber, area, before: end, both: unit),
        SpokenRule(
            after: #"(?:(?<=\b(?:per|each|every|an?)\#(space))|(?<![\s\S])(?=\S{2,3}(?![\s\S])))"#, area, before: end, english: oneUnit
        ),
        SpokenRule(after: #"(?:(?<=\bin\#(space))|\#(start)(?=[cdkm]m))"#, area, before: end, english: manyUnits),
        // Not the variable in "设m² = 4" or "a² + m²"
        SpokenRule(
            after: start + #"(?<![=+*×÷·^<>≤≥≠\#(dashes)]\#(space)?|[设設求令若当當]\#(space)?)"#, area,
            before: end + #"(?!\#(space)?[=+*×÷·^<>≤≥≠\#(dashes)])"#, chinese: oneUnit
        ),
        // "5 µg", "10 kΩ", "10 Ω"
        SpokenRule(after: "(?<!\(letter))", "(?:\(SpokenUnit.symbolic))[²³23]?", before: end, both: unit),
        SpokenRule(after: afterNumber, SpokenUnit.ohm, before: end, both: unit),
        // "5 metres V" and "5 cavy" to one voice or another
        SpokenRule(after: afterNumber, "mV|mAh?|ms|kV|kWh?|kJ|kcal|dB|kHz|kPa|mmol|mol|yds?|fl oz|mcg", before: end, english: unit),
        SpokenRule(after: afterNumber, "mV|mAh?|MW|kWh|[kMG]Hz|[kM]Pa|mmol|mol|mcg", before: end, chinese: unit),
    ]

    // MARK: Amounts

    private static let afterHours = #"(?<=[0-9]\#(space)?(?:h|hrs?|hours?),?\#(space)?(?:and\#(space))?[0-9]{1,2}\#(space)?)"#
    /// "2h = 6" and "f(x + 2h)" are algebra, "14h30" a time of day, "5 h.p." a power.
    private static let endOfHours = #"(?:\#(end)(?!['’/]|\.\p{L}|\#(space)?[=×÷*^+−<>≤≥≠]|\#(space)-\#(space))|"#
        + #"(?=[0-9]{1,2}\#(space)?m(?:ins?)?\#(end)))"#
    /// The feet of a height. "3'45"" and "51°30'26"" are minutes, and so is what a run "took" or was done "in".
    private static let feet = #"(?<![0-9.,°'’′]|°\#(space)|\b(?:in|took)\#(space))[3-8]"#
    private static let inches = "(?:[1-9]|1[01])"
    private static let inchMark = "[\"”″]|''|’’|′′"
    /// What a weight follows: nothing, or "weighs", "lost", "is about".
    private static let weighing = #"(?:(?<![\s\S])|\b(?i:weigh(?:s|ed|ing|t)?|lost|lose|loses|losing|gain|gained|gaining|shed|dropped|put on|am|is|was|"#
        + #"be|about|around|over|under|nearly|almost|just|only|than|from|to|at|a)\#(space)|['’](?:m|s|re)\#(space)|[,;:(]\#(space)?)"#
    /// What may follow a weight; "12 st. andrews road" is a street, and so is "14 st, NY".
    private static let afterWeight = #"(?!\.\#(space)?\p{Ll}|,\#(space)\p{Lu}{2}\b)(?=\#(space)?(?:$|[^\p{L}\p{N}\s]|[0-9\r\n]|\p{Han}|"#
        + "(?:in|and|or|to|by|at|over|under|when|after|before|since|now|then|last|this|is|was|as|but|for|from|more|less|heavier|lighter|"
        + "overweight)\\b))"
    /// What comes in millions and has no length: "3m people", but not "3m cables", "100m runners" or "the 100m men's
    /// final".
    private static let counted = "people|persons|men|women|children|kids|adults|users|customers|clients|visitors|viewers|readers|listeners|"
        + "subscribers|followers|fans|members|residents|inhabitants|citizens|voters|votes|workers|employees|staff|jobs|homes|households|"
        + "families|students|pupils|teachers|patients|cases|deaths|passengers|tourists|refugees|migrants|immigrants|downloads|copies|views|"
        + "streams|tickets|shares|barrels|tonnes|tons|pounds|dollars|euros|cars|vehicles|books|songs|messages|emails|accounts|units|"
        + "sales|years"
    private static let notRace = "(?!['’]| (?:final|semi|heat|champion|record|race|relay|sprint|title))"

    private static let amounts: [SpokenRule] = [
        // "1h 30m", "24 h", "2h 15m 30s", "45m 30s"
        SpokenRule(
            after: #"(?<=(?<!\#(letter)|[\p{N}.,_=×÷*+−]|\p{L}-)(?<![=×÷*+−-]\#(space))[0-9]{1,4}(?:[.,][0-9]{1,3})?\#(space)?)"#, "h|hrs",
            before: endOfHours,
            english: .counted("hour", "hours"), chinese: "小时"
        ),
        SpokenRule(
            after: #"(?:\#(afterHours)|(?<=(?<![0-9.,])[0-9]{1,2})(?=m\#(space)?[0-9]{1,2}s\#(end)))"#, "m",
            before: #"(?!\#(letter)|['’/])"#, english: .counted("minute", "minutes"), chinese: "分钟"
        ),
        SpokenRule(
            after: #"(?<=(?<![0-9.,])[0-9]{1,2}m\#(space)?[0-9]{1,2})"#, "s", before: end,
            english: .counted("second", "seconds"), chinese: "秒"
        ),
        SpokenRule(after: afterNumber, "mins?", before: end, chinese: "分钟"),
        // "5'11""
        SpokenRule(after: "(?<=\(feet))", "['’′]", before: "(?=\(space)?\(inches)(?:\(inchMark)))", english: "foot", chinese: "英尺"),
        SpokenRule(after: "(?<=\(feet)['’′]\(space)?\(inches))", inchMark, english: "", chinese: "英寸"),
        // "He weighs 8 st", "11st"; not "1st", "21st", "the 21 st century" or "on 23 st"
        SpokenRule(
            after: #"(?<=\#(weighing)(?:[2-9]|1[0-9]|2[02-9])\#(space)?)"#, "st", before: afterWeight, english: "stone"
        ),
        SpokenRule(after: #"(?<=重[约約达達了]?\#(space)?[0-9]{1,2}\#(space)?)"#, "st", before: end, chinese: "英石"),
        SpokenRule(
            after: #"(?<=(?<![0-9.,/])[0-9]{1,2}\#(space)?)"#, "st", before: #"(?=\#(space)?[0-9]{1,2}\#(space)?lbs?\#(end))"#,
            english: "stone", chinese: "英石"
        ),
        // "4 1/2 lbs", "1/2 lb"
        SpokenRule(
            after: #"(?<=(?:/[0-9]{1,2}|[\#(vulgar)])\#(space)?)"#, "lbs?", before: end,
            english: .made { SpokenMatch.first(#"[0-9]\s?(?:[0-9]+/[0-9]+|[½¼¾⅐-⅞])\s?$"#, in: $0.before) == nil ? "pound" : "pounds" },
            chinese: "磅"
        ),
        SpokenRule(after: afterNumber, "lbs?", before: end, chinese: "磅"),
        // "5 Å": the letter, the angstrom sign, or a letter and its ring
        SpokenRule(
            after: afterNumber, #"[\x{C5}\x{212B}]|A\x{30A}"#, before: end, english: .counted("angstrom", "angstroms"), chinese: "埃"
        ),
        SpokenRule("℃", english: .counted("degree Celsius", "degrees Celsius")),
        SpokenRule("℉", english: .counted("degree Fahrenheit", "degrees Fahrenheit")),
        // "3m people", "2m more users"
        SpokenRule(
            after: #"(?<=(?<!\#(letter)|[\p{N}.,£$€¥/-])[0-9]{1,3}(?:\.[0-9]{1,2})?\#(space)?)"#, "m",
            before: #"(?=\#(space)(?:(?:more|new|extra|other|active|daily|monthly)\#(space))?(?:\#(counted))\b\#(notRace))"#,
            english: .made { $0.isDistanceOfARace ? nil : "million" }
        ),
    ]

    // MARK: Abbreviations

    /// Words that open a sentence, so that what stands before them ends one: "Elm St. It was quiet.", but not "Mount
    /// St. Helens" or "Dr. A. Lee".
    private static let sentenceStart = "(?:It|The|He|She|They|We|I|You|A|An|This|That|These|Those|There|Here|In|On|At|From|For|To|As|But|And|"
        + "Or|So|If|When|While|After|Before|Then|Now|His|Her|Its|Our|My|Your|Their|No|Not|What|Where|Why|How|Everyone|Nobody|Someone|One|All|"
        + "Some|Most|Many|Turn|Take|Go|Please|Once|Until|Since|Because|Although|However|Later|Next|Soon|Today|Yesterday|Tomorrow)\\b(?!\\.)"
    /// "Elm", "Old Mill", "34th".
    private static let streetName = #"(?:(?:\p{Lu}[\p{L}'’]{1,20}|[0-9]{1,3}(?:st|nd|rd|th))\#(space)){1,3}"#
    private static let houseNumber = "[0-9]{1,5}[A-Za-z]?"
    private static let whereabouts = "[Oo]n|[Aa]t|[Aa]long|[Dd]own|[Uu]p|[Oo]ff|[Nn]ear|[Tt]o|[Ff]rom|of|in|into|and|via|past|between"
    /// Before "van der Waals" or "von Neumann" it is a doctor.
    private static let ofAName = "(?:van|von|der|den|de|da|di|du|del|della|le|la|el|al|bin|ibn|ten|ter)\\b"
    private static let afterAddress = #"(?=St\b)(?<=\b\#(houseNumber)\#(space)\#(streetName))"#
        + #"(?<!\b(?:Mount|Mt|Fort|Port|Bury|Lake|Cape)\#(space))"#
    private static let afterStreetName = #"(?=(?:Dr|Ave|Ln|Sq)\b)(?<=\b(?:\#(houseNumber)|\#(whereabouts))\#(space)\#(streetName))"#
        + #"(?<!\b(?:Prof|Mr|Mrs|Ms|The|Dear|Thanks|(?:Mon|Tues|Wednes|Thurs|Fri|Satur|Sun)day)\#(space))"#
    private static let afterHouse = #"(?=(?:Dr|Ave|Ln|Sq)\b)(?<=\b\#(houseNumber)\#(space)\#(streetName))"#
    private static let streets = ["Dr": "Drive", "Ave": "Avenue", "Ln": "Lane", "Sq": "Square"]
    private static let kings = "Henry|Elizabeth|Charles|George|Edward|William|James|Richard|Louis|Philip|Frederick|Francis|Ferdinand|"
        + "Napoleon|Nicholas|Peter|Paul|John|Mary|Leo|Pius|Gregory|Benedict|Clement|Innocent|Alexander|Catherine|Robert|Wilhelm|"
        + "Otto|Ramesses|Ptolemy"

    private static let dayNames = ["Mon": "Monday", "Tue": "Tuesday", "Wed": "Wednesday", "Thu": "Thursday", "Fri": "Friday", "Sat": "Saturday", "Sun": "Sunday"]
    private static let monthNames = ["Jan": "January", "Feb": "February", "Mar": "March", "Apr": "April", "May": "May", "Jun": "June", "Jul": "July", "Aug": "August",
                                     "Sep": "September", "Oct": "October", "Nov": "November", "Dec": "December"]
    private static let shortDay = "(?:Mon|Tues?|Weds?|Thu(?:rs?)?|Fri|Sat|Sun)"
    private static let shortMonth = "(?:Jan|Feb|Mar|Apr|May|June?|July?|Aug|Sept?|Oct|Nov|Dec)"
    /// The full stop of an abbreviation goes with it, unless it may end the sentence.
    private static let stop = #"(?:\.(?=\#(space)?[0-9\#(dashes)]|,|\#(space)(?:and|or|to|&)\b))?"#
    /// A time of day, a date or a range behind the name of a day: "Mon 9am", "Sat 10-4", "Sun 3 May".
    private static let hourOrDate = #"[0-9]{1,2}(?:[:.][0-9]{2}|\#(space)?[ap]\.?m\b|\#(space)?[\#(dashes)]|\#(space)\#(months)\b)"#
    private static let written = SpokenWording.made { dayNames[String($0.text.prefix(3))] ?? monthNames[String($0.text.prefix(3))] }

    private static let abbreviations: [SpokenRule] = [
        // "Mon 9am–5pm", "Mon–Fri", "Mon, Wed and Fri": a voice takes them for words unless a number follows. "Sun" and
        // "Sat" are words too.
        SpokenRule(
            after: #"(?<![\p{L}\p{N}'’-])"#, shortDay + stop,
            before: #"(?=(?:\#(space)?[\#(dashes)]\#(space)?\#(shortDay)|:\#(space)?[0-9]|\#(space)\#(hourOrDate)|"#
                + #"(?:,\#(space)(?:and\#(space))?|\#(space)(?:and|or|to|&)\#(space))\#(shortDay))(?!\p{L}))"#, english: written
        ),
        SpokenRule(
            after: #"(?<=\b\#(shortDay)\.?(?:\#(space)?[\#(dashes)]\#(space)?|,\#(space)(?:and\#(space))?|\#(space)(?:and|or|to|&)\#(space)))"#, shortDay + stop,
            before: #"(?![\p{L}'’-])"#, english: written
        ),
        SpokenRule(
            after: #"(?<![\p{L}\p{N}'’-])"#, shortMonth + stop, before: #"(?=\#(space)?[\#(dashes)]\#(space)?\#(shortMonth)(?!\p{L}))"#, english: written
        ),
        SpokenRule(after: #"(?<=\b\#(shortMonth)\.?\#(space)?[\#(dashes)]\#(space)?)"#, shortMonth, before: #"(?![\p{L}'’-])"#, english: written),
        SpokenRule(after: #"(?<=[0-9](?:st|nd|rd|th)?\#(space))"#, "Sept" + stop, before: #"(?!\p{L})"#, english: "September"),
        // Voices take "St." before a capital for "Saint", also over a line end.
        SpokenRule(after: #"(?=St\b)(?<=\b\#(streetName))"#, "St", before: #"(?=\.\s{1,3}\#(sentenceStart))"#, english: "Street"),
        SpokenRule(after: afterAddress, "St", before: #"(?=\.?[ \t]*[\r\n])"#, english: "Street"),
        // "Elm Dr" after a house number or a preposition; "Dr Patel" is a doctor
        SpokenRule(
            after: afterStreetName, #"(Dr|Ave|Ln|Sq)\.(?=\#(space)+\p{Ll})|(Dr|Ave|Ln|Sq)"#,
            before: #"(?=\.?(?:\s*$|[ \t]*[\r\n]|[,;:!?)”"]|\#(space)+(?!\#(ofAName))\p{Ll}))"#,
            english: .made { streets[$0.groups[1] + $0.groups[2]] }
        ),
        // "1428 Elm Dr. It was quiet."; "In Seoul Dr. An spoke" is a doctor's name
        SpokenRule(
            after: afterHouse, "Dr|Ave|Ln|Sq", before: #"(?=\.?\#(space)+\#(sentenceStart))"#, english: .made { streets[$0.text] }
        ),
        // "ext. 42"; "ext4" is a file system
        SpokenRule(after: start + "(?<![./])", #"[Ee]xt(?:\.(?=\#(space)?[0-9])|(?=\#(space)[0-9]))"#, english: "extension", chinese: "分机"),
        // "Henry Ⅷ" is read as "the eighth" when it is written with letters, "Chapter Ⅻ" as a number either way.
        SpokenRule(after: #"(?<=\b(?:\#(kings))\#(space))"#, #"[\x{2160}-\x{216F}]+"#, english: .made { SpokenNumeral.letters($0.text) }),
        SpokenRule(#"[\x{2160}-\x{217F}]+"#, both: .made { SpokenNumeral.value($0.text) }),
    ]

    // MARK: Greek letters

    private static let greekLetters: [SpokenRule] = [
        // A letter, or the increment sign, that is not part of a Greek word.
        SpokenRule(
            after: "(?<![\(greek)])", "[\(greek)]", before: "(?![\(greek)])",
            both: .made { SpokenLetter.name(of: $0.text, in: $0.language) }, isLetterName: true
        ),
    ]

    // MARK: Signs

    /// What a comparison is made with. Right after "<" a minus sign has to be the real one, since "<-" is an arrow.
    private static let beforeNumber = #"(?=[−+±]?\#(currency)?\.?[0-9]|\#(space)[-−+±]?\#(currency)?\.?[0-9])"#
    private static let beforeVariable = #"(?=\#(space)\#(variableAhead))"#
    /// Right after a value: "p<0.05". The name in a tag ("<b>5", "</h1>5") is not one.
    private static let afterValue = #"(?<=(?<![<>/=.:&–-])(?:\#(variable)|(?<!\#(letter)|\p{N})[0-9](?:[0-9.,]{0,8}[0-9])?%?)|[)\]%])"#
    private static let afterVariable = #"(?<=(?<![<>/=.&–-])(?!I\#(space))\#(variable)\#(space)|[0-9)\]%]\#(space))"#
    /// "<3" is a heart, and "<49+name@example.com>" and "<1>" are marks around something.
    private static let notHeart = "(?!<3+(?![0-9.,%]))"
    private static let notEnclosing = #"(?!<[^\s<>]{1,64}>)"#
    private static let afterAnything = #"(?<=\p{Han}|[(（]|[\p{L}\p{N})\]%:;,]\#(space))"#
    /// Not a menu path ("Home > 2024"): a small word, a short one ("BMI > 30"), or a value.
    private static let afterSmallWord = #"(?<=\p{Han}\#(space)?|[(（]|(?<![\p{L}\p{N}])(?:\p{Ll}{1,20}|\p{L}{1,3})\#(space)|[\p{N})\]%]\#(space))"#
    private static let less = SpokenWording.made { $0.isBetweenNumbers ? "is less than" : "less than" }
    private static let greater = SpokenWording.made { $0.isInAPath ? nil : $0.isBetweenNumbers ? "is greater than" : "greater than" }
    private static let chineseGreater = SpokenWording.made { $0.isInAPath ? nil : "大于" }
    /// Any sides will do for an operator that has no other use.
    private static let besideAnything = #"(?<=[\p{L}\p{N})\]%]\#(space)?)"#
    private static let beforeAnything = #"(?=\#(space)?[-−+]?[\p{L}\p{N}(£$€¥.])"#

    private static let sized = #"(?:mm|cm|m|km|in|ft|yd|["”″'’′]|inch|inches|feet|foot|metres|meters)"#
    private static let timesWhat = #"(?=\#(space)(?:more|less|faster|slower|larger|bigger|smaller|higher|lower|greater|longer|shorter|"#
        + #"cheaper|better|worse|as|its|the|their|magnification|zoom)\b|[.,;:)]|\s*$)"#
    private static let withoutSpaces = "(?<=\(operand))(?!−\(space))"
    private static let betweenSpaces = "(?<=\(operand)\(space))(?=−\(space))"
    /// What is raised to a power: "x²", "10⁻³", "5.2³", "(a + b)²", "πr²", "x₁²" and "mc²", but not a word or a year,
    /// whose raised number leads to a note.
    private static let base = #"(?<=(?<!\#(letter)|[\p{N}.,])[0-9]{1,3}|(?<!\p{N})[0-9]{1,3}\.[0-9]{1,6}|[)\]]|"#
        + #"(?<!\p{Latin}|['’])[A-Za-z\#(greek)][₀-₉]{0,2}|"#
        + #"(?<!\p{Latin})(?!(?:am|an|as|at|be|by|do|go|he|if|in|is|it|me|my|no|of|on|or|so|to|up|us|we)[²³])\p{Ll}(?=\p{Ll}[²³])\p{Ll})"#

    private static let power = SpokenWording.made { match in
        match.isNoteMark ? nil : SpokenPower.reading(of: match.text, afterNumber: match.before.last?.isNumber == true, in: match.language)
    }

    private static let maths: [SpokenRule] = [
        SpokenRule(#"≠|=\x{338}"#, english: "not equal to", chinese: "不等于"),
        SpokenRule(after: besideAnything, "!=", before: beforeAnything, english: "not equal to", chinese: "不等于"),
        SpokenRule("[≤⩽≦]", english: "less than or equal to", chinese: "小于等于"),
        SpokenRule(after: besideAnything, "<=", before: beforeAnything, english: "less than or equal to", chinese: "小于等于"),
        SpokenRule("[≥⩾≧]", english: "greater than or equal to", chinese: "大于等于"),
        SpokenRule(after: besideAnything, ">=", before: beforeAnything, english: "greater than or equal to", chinese: "大于等于"),
        SpokenRule(after: afterOperand, "≈", english: "approximately equal to"),
        SpokenRule("≈", english: "approximately", chinese: "约等于"),
        // "p<0.05", "aged < 5", "of <0.05", "x > y", "0<x<1"; not "<div>", "->" or "> quoted"
        SpokenRule(
            after: "(?:\(afterValue)|\(afterAnything)\(notHeart))\(notEnclosing)", "[<＜]", before: beforeNumber, english: less, chinese: "小于"
        ),
        SpokenRule(after: afterVariable, "[<＜]", before: beforeVariable, english: "less than", chinese: "小于"),
        SpokenRule(
            after: "(?:(?<=[0-9])(?=<\(letter)<[0-9])|(?<=[0-9]<\(letter))(?=<[0-9]))", "<", english: "less than", chinese: "小于"
        ),
        SpokenRule(after: "(?:\(afterValue)|\(afterSmallWord))", "[>＞]", before: beforeNumber, english: greater, chinese: chineseGreater),
        SpokenRule(after: afterVariable, "[>＞]", before: beforeVariable, english: "greater than", chinese: "大于"),
        // "2√3", "the √2 rule", "√2"; not "√ done"
        SpokenRule(after: "(?<=[0-9]|\(variable))", "√", before: beforeOperand, english: "root"),
        SpokenRule(after: #"(?<=\b[Tt]he\#(space))"#, "√", before: beforeOperand, english: "square root of"),
        SpokenRule("√", before: beforeOperand, english: "the square root of", chinese: "根号"),
        SpokenRule(#"∉|∈\x{338}"#, english: "not in", chinese: "不属于"),
        SpokenRule("∈", english: "in", chinese: "属于"),
        SpokenRule(after: #"(?<=\b[Ff]or\#(space))"#, "∀", english: "all"),
        SpokenRule("∀", english: "for all", chinese: "任意"),
        SpokenRule("∃", english: "there exists", chinese: "存在"),
        SpokenRule("∑", english: "the sum of", chinese: "求和"),
        SpokenRule("∫", english: "the integral of", chinese: "积分"),
        SpokenRule("∝", english: "proportional to", chinese: "正比于"),
        SpokenRule("±", chinese: "正负"),
        SpokenRule("∞", chinese: "无穷大"),
        // "3 cm × 5 cm", "3 × 4", "5× faster" and "at 40×"; "2× rubber gaskets" are only two
        SpokenRule(after: "(?<=[0-9]\(space)?\(sized)\(space)?)", "×", before: "(?=\(space)?[0-9])", english: "by", chinese: "乘以"),
        SpokenRule(after: afterOperand, "×", before: beforeOperand, english: "times", chinese: "乘以"),
        SpokenRule(after: afterOperand, "×", before: timesWhat, english: "times"),
        SpokenRule(after: afterOperand, "÷", before: beforeOperand, english: "divided by", chinese: "除以"),
        // "7 − 5", "x−5"; "2019−2020" may be a range
        SpokenRule(
            after: "(?:\(withoutSpaces)|\(betweenSpaces))", "−", before: beforeOperand,
            both: .made { $0.isRange && $0.before.last?.isNumber == true ? nil : $0.language == .english ? "minus" : "减" }
        ),
        // "A → B"; not at the start or end of a line
        SpokenRule(
            after: #"(?<=[\p{L}\p{N})\]%°"”'’⁺⁻]\#(space)?)"#, "→", before: #"(?=\#(space)?[\p{L}\p{N}(\["“√])"#,
            english: "to", chinese: "到"
        ),
        // "2x²": some voices take "2x" for "two times" once the power stands apart from it.
        SpokenRule(
            after: "(?<=[0-9])", #"x([\#(raised)⁺⁻ⁿⁱ]+)"#, before: #"(?!\p{Lm})"#,
            english: .made { $0.groups[1] == "¹" ? nil : "x " + SpokenPower.reading(of: $0.groups[1], afterNumber: false, in: .english) }
        ),
        // "x²", "2ⁿ⁺¹", "10^-3"; not "2ⁿᵈ"
        SpokenRule(
            after: base, #"[\#(raised)⁺⁻ⁿⁱˣ]+|\^[-−+]?(?:[0-9]{1,3}(?:\.[0-9]{1,3})?|\p{Ll})(?!\#(letter)|[\p{N}^]|\.[0-9])"#,
            before: #"(?!\p{Lm}|[₀-₉])"#,
            both: power
        ),
        // "CD4⁺"
        SpokenRule(after: #"(?<=[\p{L}\p{N}])"#, "[⁺⁻]", before: end, both: power),
    ]
}

// MARK: - What was found

/// What a rule found, and the text around it.
struct SpokenMatch {
    let text: String
    let language: SpokenLanguage
    /// What the groups of the pattern matched; empty for one that took no part.
    let groups: [String]
    /// The text on either side, as far as a rule may have to look.
    let before: String
    let after: String

    init(_ result: NSTextCheckingResult, in source: NSString, language: SpokenLanguage) {
        let reach = 48
        let range = result.range
        let start = max(0, range.location - reach)
        text = source.substring(with: range)
        self.language = language
        groups = (0..<result.numberOfRanges).map { index in
            let group = result.range(at: index)
            return group.location == NSNotFound ? "" : source.substring(with: group)
        }
        before = source.substring(with: NSRange(location: start, length: range.location - start))
        after = source.substring(with: NSRange(location: NSMaxRange(range), length: min(reach, source.length - NSMaxRange(range))))
    }

    func number(_ group: Int) -> Int { Int(groups[group]) ?? 0 }

    /// One of it: after "1", with no number before it ("per µL", "a µm scale"; but not "in µm"), or describing another
    /// noun ("a 200 µm-thick layer", "a 10 kΩ resistor").
    var isSingular: Bool {
        if Self.first(#"^[-‑]\p{L}"#, in: after) != nil { return true }
        guard Self.first(#"[0-9½¼¾⅐-⅞⁰¹²³⁴-⁹]\s?$"#, in: before) != nil else { return Self.first(#"\bin\s$"#, in: before) == nil }
        return Self.first(#"(?i)(^|[^0-9.,/])1\s?$|\ban? [0-9][0-9.,]*\s?$"#, in: before) != nil
    }

    var isBetweenNumbers: Bool { numberBefore != nil && numberAfter != nil }

    /// Whether the numbers on either side go up, as those of a range do and those of most scores do not.
    var isRange: Bool {
        guard let low = numberBefore.flatMap(Self.value), let high = numberAfter.flatMap(Self.value) else { return false }
        return low < high
    }

    /// "2019–20" ends in 2020. "2010-12" may be a month.
    var isYearSpan: Bool {
        guard let first = numberBefore.flatMap({ Int($0.suffix(2)) }), let last = numberAfter.flatMap({ Int($0) }) else { return false }
        return first < last && (last > 12 || !"-‐‑".contains(text))
    }

    /// "pages 234–7" is 234 to 237.
    var isShortenedPageRange: Bool {
        guard let low = numberBefore, let high = numberAfter, high.count < low.count else { return false }
        return Self.first(#"(?i)\b(?:pages?|pp?\.?|lines?)\s?[0-9]+$"#, in: before) != nil
    }

    /// "7-11 stores", "the 9-11 attacks", "1-800 numbers", "737-800 jets" and "call 555-1234 weekdays" are no ranges.
    var isNumericName: Bool {
        guard let low = numberBefore, let high = numberAfter else { return false }
        return Self.first(#"^(?:[79]-11|1-8[0-9]{2}|7[0-9]7-[0-9]{3}|[0-9]{3}-[0-9]{4})$"#, in: low + "-" + high) != nil
    }

    /// "737-800s", "7-11s".
    var isPluralName: Bool { isNumericName && Self.first("^[0-9]+['’]?s", in: after) != nil }

    var isAircraft: Bool { Self.first("(?<![0-9])7[0-9]7$", in: before) != nil && Self.first("^[0-9]{3}(?![0-9])", in: after) != nil }

    /// "200m women" run or swim that far, "200m users" do not.
    var isDistanceOfARace: Bool {
        Self.first(#"(?<![0-9.])(?:50|60|1?[1248]00|110)\s?$"#, in: before) != nil && Self.first(#"^\s(?:wo)?men\b"#, in: after) != nil
    }

    /// "Home > 2024 > 12", "Mac > 2024", "文档 > 2024"; not "n > 2000" or "样本量 > 2000".
    var isInAPath: Bool {
        let places = "首页|首頁|主页|文档|文檔|文件|下载|下載|桌面|设置|設置|归档|歸檔|存档|目录|目錄|相册|相簿"
        return Self.first(#"(?:(?:^|[^\p{L}])\p{Lu}\p{Ll}+|\#(places))\s$"#, in: before) != nil
            || Self.first(#"\p{L}{2,}\s>\s[^>]*\s$"#, in: before) != nil || Self.first(#"^\s[0-9]+\s>\s"#, in: after) != nil
    }

    /// A raised 1, or a number raised after brackets around something else than a value ("(see below)²"), leads to a
    /// note.
    var isNoteMark: Bool {
        guard text != "¹" else { return true }
        guard before.hasSuffix(")") || before.hasSuffix("]") else { return false }
        return Self.first(#"\p{L}{3,}[^(\[]*[)\]]$"#, in: before) != nil || Self.first(#"[\p{L}\p{N}][^(\[]*[)\]]$"#, in: before) == nil
    }

    /// The numbers right next to it ("5–7", "10% > 5%").
    private var numberBefore: String? { Self.first(#"(?<![\p{Latin}0-9]|[0-9][.,])[0-9][0-9.,]*(?=%?\s?$)"#, in: before) }
    private var numberAfter: String? { Self.first(#"(?<=^\s?[-−+±£$€¥]?)[0-9][0-9.,]*"#, in: after) }

    private static func value(_ number: String) -> Double? {
        Double(number.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: CharacterSet(charactersIn: ".")))
    }

    static func first(_ pattern: String, in text: String) -> String? {
        text.range(of: pattern, options: .regularExpression).map { String(text[$0]) }
    }
}
