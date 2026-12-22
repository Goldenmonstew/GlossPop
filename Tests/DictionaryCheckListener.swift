import Accelerate
import AVFoundation
import Speech
@testable import GlossPop

/// Hears what a voice says: renders an utterance to memory and has this Mac's own on-device transcription
/// write it down. Nothing is played, sent or downloaded; a language without an installed model is only
/// compared by its samples.
@MainActor
final class Listener: NSObject {
    struct Sound: Sendable {
        let samples: [Float]
        /// What the transcription wrote; nil without a model for the language.
        let heard: String?
    }

    private let synthesiser = AVSpeechSynthesizer()
    private let render = Render()
    private var cache: [String: Sound] = [:]
    private var installed: Set<String>?

    override init() {
        super.init()
        synthesiser.delegate = render
    }

    func sound(of text: String, voice: String, language: String) async -> Sound? {
        await sound(of: NSAttributedString(string: text), voice: voice, language: language)
    }

    func sound(of text: NSAttributedString, voice: String, language: String) async -> Sound? {
        let key = "\(voice)|\(language)|\(Self.description(of: text))"
        if let known = cache[key] { return known }
        guard let system = AVSpeechSynthesisVoice(identifier: voice), text.length > 0 else { return nil }
        let utterance = AVSpeechUtterance(attributedString: text)
        utterance.voice = system
        let buffers = await render.run(utterance, on: synthesiser)
        let samples = buffers.flatMap(Self.samples)
        guard !samples.isEmpty else { return nil }
        let sound = Sound(samples: samples, heard: await transcript(of: buffers, language: language))
        cache[key] = sound
        return sound
    }

    /// The text with the transcriptions it carries, as one string.
    private static func description(of text: NSAttributedString) -> String {
        var parts = [text.string]
        let key = NSAttributedString.Key(rawValue: AVSpeechSynthesisIPANotationAttribute)
        text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let ipa = value as? String { parts.append("\(range.location)+\(range.length)=\(ipa)") }
        }
        return parts.joined(separator: "|")
    }

    private static func samples(of buffer: AVAudioPCMBuffer) -> [Float] {
        let count = Int(buffer.frameLength)
        if let data = buffer.floatChannelData { return Array(UnsafeBufferPointer(start: data[0], count: count)) }
        if let data = buffer.int16ChannelData { return UnsafeBufferPointer(start: data[0], count: count).map { Float($0) / 32768 } }
        return []
    }

    private func transcript(of buffers: [AVAudioPCMBuffer], language: String) async -> String? {
        guard #available(macOS 26, *), let locale = await locale(for: language), let first = buffers.first else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Self.write(buffers, format: first.format, to: file)
            return try await Self.transcribe(file, locale: locale)
        } catch {
            return nil
        }
    }

    private static func write(_ buffers: [AVAudioPCMBuffer], format: AVAudioFormat, to file: URL) throws {
        let out = try AVAudioFile(
            forWriting: file, settings: format.settings, commonFormat: format.commonFormat, interleaved: format.isInterleaved
        )
        // Silence on both sides, or the transcription may miss the first word.
        let pause = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate * 0.4))
        pause?.frameLength = pause?.frameCapacity ?? 0
        if let pause { try out.write(from: pause) }
        for buffer in buffers { try out.write(from: buffer) }
        if let pause { try out.write(from: pause) }
    }

    @available(macOS 26, *)
    private func locale(for language: String) async -> Locale? {
        let wanted = Locale.Language(identifier: language).languageCode?.identifier == "zh" ? "zh_CN" : "en_GB"
        if installed == nil { installed = Set(await SpeechTranscriber.installedLocales.map(\.identifier)) }
        return installed?.contains(wanted) == true ? Locale(identifier: wanted) : nil
    }

    @available(macOS 26, *)
    private nonisolated static func transcribe(_ file: URL, locale: Locale) async throws -> String {
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(
            modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .processLifetime)
        )
        async let text = transcriber.results.reduce(into: "") { $0 += String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: file)) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Comparing

    /// Whether two sounds say the same: the very same samples, or the same words written down.
    static func matches(_ a: Sound, _ b: Sound) -> Bool {
        if isIdentical(a, b) { return true }
        guard let first = a.heard.map(plain), let second = b.heard.map(plain), !first.isEmpty else { return false }
        return first == second
    }

    static func isIdentical(_ a: Sound, _ b: Sound) -> Bool { IPACalibration.samplesMatch(a.samples, b.samples) }

    /// Letters and digits only, in lower case: transcriptions punctuate the same words differently.
    static func plain(_ text: String) -> String {
        // The transcript of one sound has "5" in one sentence and "five" in another, "minus one" and "-one".
        let numerals = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
        let signs = text.lowercased().replacingOccurrences(of: " -", with: " minus ").replacingOccurrences(of: "+", with: " plus ")
        let words = signs.split(separator: " ").map { word in numerals.firstIndex(of: String(word)).map(String.init) ?? String(word) }
        return String(words.joined().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "%" || $0 == "°" })
    }

    /// How far apart two renders sound: the mean cost of aligning their spectra, 0 for the same.
    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        let x = spectra(of: a), y = spectra(of: b)
        guard !x.isEmpty, !y.isEmpty else { return .infinity }
        var previous = [Float](repeating: .infinity, count: y.count + 1)
        previous[0] = 0
        for row in x {
            var current = [Float](repeating: .infinity, count: y.count + 1)
            for j in 1...y.count {
                var cost: Float = 0
                vDSP_distancesq(row, 1, y[j - 1], 1, &cost, vDSP_Length(row.count))
                current[j] = cost.squareRoot() + min(previous[j], previous[j - 1], current[j - 1])
            }
            previous = current
        }
        return previous[y.count] / Float(x.count + y.count)
    }

    /// Log energies in 24 bands every 256 samples.
    private static func spectra(of samples: [Float]) -> [[Float]] {
        let size = 512, hop = 256, bands = 24
        guard samples.count >= size, let dft = try? vDSP.DiscreteFourierTransform(
            count: size, direction: .forward, transformType: .complexComplex, ofType: Float.self
        ) else { return [] }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        let zeros = [Float](repeating: 0, count: size)
        return stride(from: 0, through: samples.count - size, by: hop).map { start in
            let frame = vDSP.multiply(samples[start..<(start + size)], window)
            let (real, imaginary) = dft.transform(real: frame, imaginary: zeros)
            let power = vDSP.add(vDSP.multiply(real, real), vDSP.multiply(imaginary, imaginary))
            return (0..<bands).map { band in
                let low = Int(pow(Double(size / 2), Double(band) / Double(bands)))
                let high = max(low + 1, Int(pow(Double(size / 2), Double(band + 1) / Double(bands))))
                return log(power[low..<min(high, size / 2)].reduce(0, +) + 1e-6)
            }
        }
    }
}

/// One utterance at a time, rendered to memory.
private final class Render: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private struct Audio: @unchecked Sendable { var buffers: [AVAudioPCMBuffer] = [] }

    private let lock = NSLock()
    private var audio = Audio()
    private var waiting: CheckedContinuation<Audio, Never>?
    private var current: ObjectIdentifier?

    @MainActor
    func run(_ utterance: AVSpeechUtterance, on synthesiser: AVSpeechSynthesizer) async -> [AVAudioPCMBuffer] {
        let id = ObjectIdentifier(utterance)
        return await withCheckedContinuation { continuation in
            lock.withLock { audio = Audio(); waiting = continuation; current = id }
            synthesiser.write(utterance) { [self] buffer in
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0,
                      let copy = buffer.copy() as? AVAudioPCMBuffer else { return }
                lock.withLock { audio.buffers.append(copy) }
            }
            // A render that never ends is an empty one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [self] in end(id) }
        }.buffers
    }

    private func end(_ id: ObjectIdentifier) {
        lock.lock()
        guard current == id, let continuation = waiting else { return lock.unlock() }
        waiting = nil
        let made = audio
        lock.unlock()
        continuation.resume(returning: made)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        end(ObjectIdentifier(utterance))
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        end(ObjectIdentifier(utterance))
    }
}

/// Compares transcriptions written by different hands ("ˈprɛznt" and "ˈprɛzənt", "lʌɪt" and "laɪt").
enum IPACloseness {
    /// The sounds of `ipa` in one notation, without length, syllable and optional marks, and weak vowels folded.
    static func sounds(_ ipa: String) -> String {
        var s = ipa.decomposedStringWithCanonicalMapping
        for (from, to) in [
            ("t͡ʃ", "tʃ"), ("d͡ʒ", "dʒ"), ("ɛː", "ɛə"), ("eə", "ɛə"), ("əː", "ɜ"), ("ɝ", "ɜr"), ("ɚ", "ər"), ("ʌɪ", "ɑɪ"), ("aɪ", "ɑɪ"),
            ("aʊ", "ɑʊ"), ("əʊ", "oʊ"), ("ɒ̃", "ɒ"), ("a", "æ"), ("g", "ɡ"), ("ᵻ", "ɪ"), ("ᵿ", "ʊ"), ("e", "ɛ"), ("ɛɪ", "eɪ"), ("i", "ɪ"), ("u", "ʊ"),
        ] { s = s.replacingOccurrences(of: from, with: to) }
        s = String(s.unicodeScalars.filter { !"ˈˌ.ː() ‿-ˑ/,\u{0329}\u{032F}\u{0303}".unicodeScalars.contains($0) })
        // A syllabic consonant is written with or without its schwa.
        return s.replacingOccurrences(of: "ə(?=[nlm])", with: "", options: .regularExpression)
    }

    /// Which vowel carries the main stress, counted from 0; nil without a mark.
    static func stressedVowel(_ ipa: String) -> Int? {
        guard let mark = ipa.firstIndex(of: "ˈ") else { return nil }
        return vowels(in: String(ipa[..<mark]))
    }

    private static func vowels(in ipa: String) -> Int {
        let folded = sounds(ipa)
        return folded.replacingOccurrences(of: "[ɪɛæɑɒɔʊʌɜəoeyøœ]+", with: "V", options: .regularExpression).filter { $0 == "V" }.count
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(sounds(a)), y = Array(sounds(b))
        var row = Array(0...y.count)
        for i in 0..<x.count {
            var last = row[0]
            row[0] = i + 1
            for j in 0..<y.count {
                let cost = min(row[j + 1] + 1, row[j] + 1, last + (x[i] == y[j] ? 0 : 1))
                last = row[j + 1]
                row[j + 1] = cost
            }
        }
        return row[y.count]
    }

    /// The same reading: nearly the same sounds, with the stress on the same vowel.
    static func isSame(_ a: String, _ b: String) -> Bool {
        if let first = stressedVowel(a), let second = stressedVowel(b), first != second { return false }
        return distance(a, b) <= max(1, sounds(b).count / 5)
    }
}
