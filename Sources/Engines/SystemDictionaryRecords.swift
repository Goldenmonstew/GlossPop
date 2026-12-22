import CoreServices
import Foundation

// DCSCopyTextDefinition returns only the first entry of the first dictionary that knows a word, so
// "lead" (metal), the verb "present" and the adjective "live" never reach it. DictionaryServices'
// record functions return every entry; they are private, so each one is resolved at run time and
// any missing symbol or unexpected value falls back to the public single-entry result.
extension SystemDictionary {
    /// Pronunciation groups for `term` across every homograph of the entry the public lookup finds
    /// (lead 1 /liːd/ and lead 2 /lɛd/). Falls back to that entry's own groups when the records
    /// are unavailable. Safe to call off the main actor.
    static func pronunciationGroups(for term: String) -> [PronunciationGroup] {
        pronunciationGroups(for: term, skippingRedirects: false)
    }

    /// Pronunciation groups for a word card's headword: empty when the public lookup redirected
    /// `term` to another entry ("ordering" → "order"), so the card's speakers read the selection
    /// itself instead of the redirected entry's IPA. Safe to call off the main actor.
    static func headwordPronunciationGroups(for term: String) -> [PronunciationGroup] {
        pronunciationGroups(for: term, skippingRedirects: true)
    }

    /// Transcriptions of `term` when the public lookup files it under its base form; nil when they cannot be
    /// worked out reliably. Safe to call off the main actor.
    static func inflectedPronunciation(of term: String) -> [PronunciationVariant]? {
        guard let base = lookup(term)?.headword, isRedirect(headword: base, from: term) else { return nil }
        return InflectedPronunciation.variants(of: term, base: base, groups: pronunciationGroups(for: base))
    }

    private static func pronunciationGroups(for term: String, skippingRedirects: Bool) -> [PronunciationGroup] {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        guard let (raw, key) = rawText(for: t), let entry = parse(raw: raw, term: key) else { return [] }
        if skippingRedirects, isRedirect(headword: entry.headword, from: key) { return [] }
        // Pipe-less layouts are pinyin entries; they carry no IPA and have no homograph records worth reading.
        guard raw.contains(" | "),
              let texts = DictionaryRecords.shared?.homographTexts(of: entry.headword, publicText: raw),
              texts.count > 1 else { return withBritishReading(sharingBritishReadings(entry.pronunciations), of: entry.headword) }
        let groups = pronunciationGroups(fromEntries: texts.map { pronunciationReadings(inEntry: $0, term: entry.headword) })
        return withBritishReading(sharingBritishReadings(groups.isEmpty ? entry.pronunciations : groups), of: entry.headword)
    }

    /// A part of speech printed with an American transcription alone takes the British one of another part of speech
    /// that sounds the same in American: the adjective "upset" has only ˌəpˈsɛt, the verb ˌʌpˈsɛt and ˌəpˈsɛt.
    static func sharingBritishReadings(_ groups: [PronunciationGroup]) -> [PronunciationGroup] {
        groups.map { group in
            guard !group.variants.isEmpty, group.variants.allSatisfy({ $0.accent == .american }) else { return group }
            let american = Set(group.variants.map(\.ipa))
            let twin = groups.first { other in
                other.variants.contains { $0.accent == .british } && !american.isDisjoint(with: other.variants.filter { $0.accent == .american }.map(\.ipa))
            }
            guard let british = twin?.variants.filter({ $0.accent == .british }) else { return group }
            return PronunciationGroup(label: group.label, variants: british + group.variants)
        }
    }

    /// `groups`, and the British monolingual dictionary's transcription when they have only American ones: the
    /// bilingual dictionary gives "Berkshire" in its American pronunciation alone.
    static func withBritishReading(
        _ groups: [PronunciationGroup], of headword: String,
        british: (String) -> String? = { DictionaryRecords.shared?.exactText(for: $0, in: "com.apple.dictionary.ODE") }
    ) -> [PronunciationGroup] {
        guard groups.count == 1, let group = groups.first, group.variants.allSatisfy({ $0.accent == .american }), !group.variants.isEmpty,
              let text = british(headword) else { return groups }
        let found = pronunciationGroups(fromEntries: [pronunciationReadings(inEntry: text, term: headword)]).first?.variants ?? []
        let variants = found.filter { $0.accent != .american }.map { PronunciationVariant(accent: .british, ipa: $0.ipa) }
        return [PronunciationGroup(label: group.label, variants: variants + group.variants)]
    }

    /// Whether `text` is an entry for `headword` itself rather than a related record that the
    /// search also returns (ODE files "lede" under "lead"; "led" brings back "LED").
    static func isEntry(_ text: String, for headword: String) -> Bool {
        guard let head = text.components(separatedBy: " | ").first, head != text else { return false }
        return splitHead(head, term: headword).headword == headword
    }
}

/// Run-time bindings to the private DictionaryServices record API. The signatures are undocumented and
/// were only measured on macOS 27; earlier systems are unverified, which is why every symbol is
/// resolved at run time and a missing one falls back to the public lookup:
///   CFArrayRef  DCSGetActiveDictionaries(void)                          (not owned)
///   CFTypeID    DCSDictionaryGetTypeID(void)
///   CFStringRef DCSDictionaryGetIdentifier(DCSDictionaryRef)            (not owned)
///   CFArrayRef  DCSCopyRecordsForSearchString(DCSDictionaryRef, CFStringRef, CFIndex, CFIndex)
///   CFTypeID    DCSRecordGetTypeID(void)
///   CFStringRef DCSRecordGetHeadword(DCSRecordRef)                      (not owned)
///   CFStringRef DCSRecordCopyData(DCSRecordRef, CFIndex version)        version 3 = plain text
struct DictionaryRecords: @unchecked Sendable {
    private typealias ActiveFn = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias GetTypeIDFn = @convention(c) () -> CFTypeID
    private typealias GetStringFn = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias RecordsFn = @convention(c) (CFTypeRef, CFString, CFIndex, CFIndex) -> Unmanaged<CFTypeRef>?
    private typealias CopyDataFn = @convention(c) (CFTypeRef, CFIndex) -> Unmanaged<CFTypeRef>?

    private let active: ActiveFn
    private let dictionaryType: CFTypeID
    private let identifier: GetStringFn
    private let records: RecordsFn
    private let recordType: CFTypeID
    private let headword: GetStringFn
    private let copyData: CopyDataFn

    /// nil when any symbol is missing, so callers take the public path.
    static let shared: DictionaryRecords? = {
        guard let handle = dlopen(nil, RTLD_NOW) else { return nil }
        func resolve<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(handle, name).map { unsafeBitCast($0, to: type) }
        }
        guard let active = resolve("DCSGetActiveDictionaries", as: ActiveFn.self),
              let dictionaryType = resolve("DCSDictionaryGetTypeID", as: GetTypeIDFn.self),
              let identifier = resolve("DCSDictionaryGetIdentifier", as: GetStringFn.self),
              let records = resolve("DCSCopyRecordsForSearchString", as: RecordsFn.self),
              let recordType = resolve("DCSRecordGetTypeID", as: GetTypeIDFn.self),
              let headword = resolve("DCSRecordGetHeadword", as: GetStringFn.self),
              let copyData = resolve("DCSRecordCopyData", as: CopyDataFn.self) else { return nil }
        return DictionaryRecords(active: active, dictionaryType: dictionaryType(), identifier: identifier,
                                 records: records, recordType: recordType(),
                                 headword: headword, copyData: copyData)
    }()

    private static let plainTextVersion: CFIndex = 3
    private static let prefixSearch: CFIndex = 1

    /// Headwords starting with `prefix` across the active dictionaries, in their order. A Chinese headword
    /// comes back with its pinyin after two spaces ("尴尬  gāngà"), which is dropped.
    func headwords(startingWith prefix: String, limit: Int) -> [String] {
        guard let list = array(active()?.takeUnretainedValue(), ofType: dictionaryType) else { return [] }
        return list.flatMap { dictionary -> [String] in
            // The Wikipedia "dictionary" queries the network; never touch it.
            guard let id = string(identifier(dictionary)?.takeUnretainedValue()),
                  !id.localizedCaseInsensitiveContains("wikipedia"),
                  let found = array(records(dictionary, prefix as CFString, Self.prefixSearch, limit)?.takeRetainedValue(),
                                    ofType: recordType) else { return [] }
            return found.compactMap { string(headword($0)?.takeUnretainedValue()).map(Self.withoutPinyin) }
        }
    }

    static func withoutPinyin(_ headword: String) -> String {
        let end = headword.range(of: "  ")?.lowerBound ?? headword.endIndex
        return headword[..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Plain-text entries for every homograph of `headword`, taken from the active dictionary whose
    /// records include `publicText` (the entry DCSCopyTextDefinition returned), so the groups come
    /// from the same dictionary the card shows. nil when no dictionary matches.
    func homographTexts(of headword: String, publicText: String) -> [String]? {
        guard let list = array(active()?.takeUnretainedValue(), ofType: dictionaryType) else { return nil }
        for dictionary in list {
            // The Wikipedia "dictionary" queries the network; never touch it.
            guard let id = string(identifier(dictionary)?.takeUnretainedValue()),
                  !id.localizedCaseInsensitiveContains("wikipedia") else { continue }
            guard let found = array(records(dictionary, headword as CFString, 0, 0)?.takeRetainedValue(),
                                    ofType: recordType) else { continue }
            let texts = found.compactMap { record -> String? in
                guard let name = string(self.headword(record)?.takeUnretainedValue()),
                      name.caseInsensitiveCompare(headword) == .orderedSame else { return nil }
                return string(copyData(record, Self.plainTextVersion)?.takeRetainedValue())
            }
            if let matching = Self.matchingTexts(texts, for: headword, publicText: publicText) { return matching }
        }
        return nil
    }

    /// Every record the dictionary of `publicText` returns for `term`: its homographs and the words it is a form of.
    /// nil when no dictionary has that text among them.
    func records(for term: String, publicText: String) -> [SystemDictionary.Record]? {
        search(term) { _, found in found.contains { $0.text == publicText } ? found : nil }
    }

    /// The first entry headed by `term`, in its own case if there is one, from any active dictionary or the one named.
    func exactText(for term: String, in dictionary: String? = nil) -> String? {
        search(term, in: dictionary) { _, found in
            (found.first { SystemDictionary.heads(of: $0, term: term).contains(term) }
                ?? found.first { SystemDictionary.heads(of: $0, term: term).contains { $0.caseInsensitiveCompare(term) == .orderedSame } })?.text
        }
    }

    /// Asks the active dictionaries for `term` in the user's order until `choose` finds what it wants in one's records.
    private func search<T>(
        _ term: String, in wanted: String? = nil, _ choose: (_ dictionary: String, _ records: [SystemDictionary.Record]) -> T?
    ) -> T? {
        for dictionary in array(active()?.takeUnretainedValue(), ofType: dictionaryType) ?? [] {
            // The Wikipedia "dictionary" queries the network; never touch it.
            guard let id = string(identifier(dictionary)?.takeUnretainedValue()), !id.localizedCaseInsensitiveContains("wikipedia"),
                  wanted == nil || id == wanted,
                  let found = array(records(dictionary, term as CFString, 0, 0)?.takeRetainedValue(), ofType: recordType) else { continue }
            var seen: Set<String> = []
            let texts = found.compactMap { record -> SystemDictionary.Record? in
                guard let name = string(headword(record)?.takeUnretainedValue()),
                      let text = string(copyData(record, Self.plainTextVersion)?.takeRetainedValue()),
                      !text.hasPrefix("<"), seen.insert(text).inserted else { return nil }
                let word = Self.withoutPinyin(name)
                return SystemDictionary.Record(
                    name: word, text: text, pinyin: name.dropFirst(word.count).trimmingCharacters(in: .whitespacesAndNewlines)
                )
            }
            if let chosen = choose(id, texts) { return chosen }
        }
        return nil
    }

    static func acceptsElement(typeID: CFTypeID, expected: CFTypeID) -> Bool {
        typeID == expected
    }

    static func matchingTexts(_ texts: [String], for headword: String, publicText: String) -> [String]? {
        var seen = Set<String>()
        let matching = texts.filter { text in
            !text.hasPrefix("<") && SystemDictionary.isEntry(text, for: headword) && seen.insert(text).inserted
        }
        return seen.contains(publicText) ? matching : nil
    }

    private func array(_ value: CFTypeRef?, ofType expected: CFTypeID) -> [CFTypeRef]? {
        guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return nil }
        return (value as! NSArray).compactMap { object -> CFTypeRef? in
            let element = object as CFTypeRef
            return Self.acceptsElement(typeID: CFGetTypeID(element), expected: expected) ? element : nil
        }
    }

    private func string(_ value: CFTypeRef?) -> String? {
        guard let value, CFGetTypeID(value) == CFStringGetTypeID() else { return nil }
        return value as! CFString as String
    }
}
