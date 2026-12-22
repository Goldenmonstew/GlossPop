import Foundation

/// The English names of the Greek letters, as a lone letter is read in English text and formulas.
/// Left to itself, an English voice reads "μ" as "Greek letter mu", and the dictionaries file only some
/// letters under their names (and "ω" under "ohm"), so the names and their readings are kept here.
enum GreekLetterName {
    /// The letter's name and its single reading, British and American; nil unless `text` is one Greek
    /// letter (a mathematical variant form or the micro sign included). A lone capital omega is the ohm
    /// sign in English text, and is read as "ohm".
    static func reading(of text: String) -> (name: String, group: PronunciationGroup)? {
        let scalars = text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first, let entry = names[scalar.value] else { return nil }
        let group = PronunciationGroup(label: "", variants: [
            PronunciationVariant(accent: .british, ipa: entry.british),
            PronunciationVariant(accent: .american, ipa: entry.american),
        ])
        return (entry.name, group)
    }

    private struct Entry {
        let name: String
        let british: String
        let american: String
    }

    private static let names: [UInt32: Entry] = {
        let letters: [([UInt32], Entry)] = [
            ([0x3B1, 0x391], Entry(name: "alpha", british: "ˈalfə", american: "ˈælfə")),
            ([0x3B2, 0x392, 0x3D0], Entry(name: "beta", british: "ˈbiːtə", american: "ˈbeɪdə")),
            ([0x3B3, 0x393], Entry(name: "gamma", british: "ˈɡamə", american: "ˈɡæmə")),
            ([0x3B4, 0x394], Entry(name: "delta", british: "ˈdɛltə", american: "ˈdɛltə")),
            ([0x3B5, 0x395, 0x3F5], Entry(name: "epsilon", british: "ˈɛpsɪlɒn", american: "ˈɛpsəˌlɑn")),
            ([0x3B6, 0x396], Entry(name: "zeta", british: "ˈziːtə", american: "ˈzeɪdə")),
            ([0x3B7, 0x397], Entry(name: "eta", british: "ˈiːtə", american: "ˈeɪdə")),
            ([0x3B8, 0x398, 0x3D1], Entry(name: "theta", british: "ˈθiːtə", american: "ˈθeɪdə")),
            ([0x3B9, 0x399], Entry(name: "iota", british: "ʌɪˈəʊtə", american: "aɪˈoʊdə")),
            ([0x3BA, 0x39A, 0x3F0], Entry(name: "kappa", british: "ˈkapə", american: "ˈkæpə")),
            ([0x3BB, 0x39B], Entry(name: "lambda", british: "ˈlamdə", american: "ˈlæmdə")),
            ([0x3BC, 0x39C, 0xB5], Entry(name: "mu", british: "mjuː", american: "mju")),
            ([0x3BD, 0x39D], Entry(name: "nu", british: "njuː", american: "nu")),
            ([0x3BE, 0x39E], Entry(name: "xi", british: "ksʌɪ", american: "zaɪ")),
            ([0x3BF, 0x39F], Entry(name: "omicron", british: "əʊˈmʌɪkrɒn", american: "ˈɑməˌkrɑn")),
            ([0x3C0, 0x3A0, 0x3D6], Entry(name: "pi", british: "pʌɪ", american: "paɪ")),
            ([0x3C1, 0x3A1, 0x3F1], Entry(name: "rho", british: "rəʊ", american: "roʊ")),
            ([0x3C3, 0x3C2, 0x3A3], Entry(name: "sigma", british: "ˈsɪɡmə", american: "ˈsɪɡmə")),
            ([0x3C4, 0x3A4], Entry(name: "tau", british: "taʊ", american: "taʊ")),
            ([0x3C5, 0x3A5], Entry(name: "upsilon", british: "ʌpˈsʌɪlən", american: "ˈʊpsəˌlɑn")),
            ([0x3C6, 0x3A6, 0x3D5], Entry(name: "phi", british: "fʌɪ", american: "faɪ")),
            ([0x3C7, 0x3A7], Entry(name: "chi", british: "kʌɪ", american: "kaɪ")),
            ([0x3C8, 0x3A8], Entry(name: "psi", british: "psʌɪ", american: "saɪ")),
            ([0x3C9], Entry(name: "omega", british: "ˈəʊmɪɡə", american: "oʊˈmeɪɡə")),
            ([0x3A9, 0x2126], Entry(name: "ohm", british: "əʊm", american: "oʊm")),
        ]
        var table: [UInt32: Entry] = [:]
        for (scalars, entry) in letters {
            for scalar in scalars { table[scalar] = entry }
        }
        return table
    }()
}
