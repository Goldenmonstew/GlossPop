import Foundation

enum HyMT2Prompt {
    struct Language: Equatable {
        let english: String
        let chinese: String
        var isChinese: Bool = false
    }

    static func language(for code: String) -> Language? {
        switch code {
        case "zh", "zh-Hans": return Language(english: "Chinese", chinese: "中文", isChinese: true)
        case "zh-Hant": return Language(english: "Traditional Chinese", chinese: "繁体中文", isChinese: true)
        case "yue": return Language(english: "Cantonese", chinese: "粤语", isChinese: true)
        case "en": return Language(english: "English", chinese: "英语")
        case "fr": return Language(english: "French", chinese: "法语")
        case "pt": return Language(english: "Portuguese", chinese: "葡萄牙语")
        case "es": return Language(english: "Spanish", chinese: "西班牙语")
        case "ja": return Language(english: "Japanese", chinese: "日语")
        case "tr": return Language(english: "Turkish", chinese: "土耳其语")
        case "ru": return Language(english: "Russian", chinese: "俄语")
        case "ar": return Language(english: "Arabic", chinese: "阿拉伯语")
        case "ko": return Language(english: "Korean", chinese: "韩语")
        case "th": return Language(english: "Thai", chinese: "泰语")
        case "it": return Language(english: "Italian", chinese: "意大利语")
        case "de": return Language(english: "German", chinese: "德语")
        case "vi": return Language(english: "Vietnamese", chinese: "越南语")
        case "ms": return Language(english: "Malay", chinese: "马来语")
        case "id": return Language(english: "Indonesian", chinese: "印尼语")
        case "tl": return Language(english: "Filipino", chinese: "菲律宾语")
        case "hi": return Language(english: "Hindi", chinese: "印地语")
        case "pl": return Language(english: "Polish", chinese: "波兰语")
        case "cs": return Language(english: "Czech", chinese: "捷克语")
        case "nl": return Language(english: "Dutch", chinese: "荷兰语")
        case "km": return Language(english: "Khmer", chinese: "高棉语")
        case "my": return Language(english: "Burmese", chinese: "缅甸语")
        case "fa": return Language(english: "Persian", chinese: "波斯语")
        case "gu": return Language(english: "Gujarati", chinese: "古吉拉特语")
        case "ur": return Language(english: "Urdu", chinese: "乌尔都语")
        case "te": return Language(english: "Telugu", chinese: "泰卢固语")
        case "mr": return Language(english: "Marathi", chinese: "马拉地语")
        case "he": return Language(english: "Hebrew", chinese: "希伯来语")
        case "bn": return Language(english: "Bengali", chinese: "孟加拉语")
        case "ta": return Language(english: "Tamil", chinese: "泰米尔语")
        case "uk": return Language(english: "Ukrainian", chinese: "乌克兰语")
        case "bo": return Language(english: "Tibetan", chinese: "藏语")
        case "kk": return Language(english: "Kazakh", chinese: "哈萨克语")
        case "mn": return Language(english: "Mongolian", chinese: "蒙古语")
        case "ug": return Language(english: "Uyghur", chinese: "维吾尔语")
        default: return nil
        }
    }

    static func message(for request: InstantSentenceRequest) -> String? {
        guard let target = language(for: request.targetCode) else { return nil }
        let text = request.text.prefix(RefinePrompt.maxSourceChars)
        let source = request.sourceLanguage?.languageCode?.identifier
        let prompt: String
        if target.isChinese || source == "zh" || source == "yue" {
            prompt = "将以下文本翻译为\(target.chinese)，注意只需要输出翻译后的结果，不要额外解释：\n\n\(text)"
        } else {
            prompt = "Translate the following text into \(target.english). Note that you should only output the translated result without any additional explanation:\n\n\(text)"
        }
        return prompt
    }
}

struct LocalSentenceTranslator: InstantSentenceTranslating {
    let configuration: Result<LocalTranslationSettings.Configuration, InstantSentenceTranslationUnavailable>
    let server: any LocalTranslationServing
    let http: any LocalTranslationHTTP

    // The first tokenisation after an idle unload needs time to reload the model.
    private let tokenisationTimeout: TimeInterval

    init(
        configuration: Result<LocalTranslationSettings.Configuration, InstantSentenceTranslationUnavailable>,
        server: any LocalTranslationServing, http: any LocalTranslationHTTP, tokenisationTimeout: TimeInterval = 5
    ) {
        self.configuration = configuration
        self.server = server
        self.http = http
        self.tokenisationTimeout = tokenisationTimeout
    }

    func translate(
        _ request: InstantSentenceRequest, deadline: ContinuousClock.Instant,
        onEvent: @escaping @Sendable (InstantSentenceEvent) async -> Void
    ) async -> InstantSentenceTranslationResult {
        let source = request.sourceLanguage.map(TargetLanguage.displayCode)
        let target = request.targetCode
        func unavailable(_ reason: InstantSentenceTranslationUnavailable) -> InstantSentenceTranslationResult {
            .unavailable(reason, sourceCode: source, targetCode: target)
        }
        func translation(_ text: String, wasCutShort: Bool = false) -> InstantSentenceTranslation {
            InstantSentenceTranslation(
                text: text, sourceCode: source ?? "auto", targetCode: target, wasCutShort: wasCutShort
            )
        }
        func completed(_ text: String, wasCutShort: Bool = false) -> InstantSentenceTranslationResult {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? unavailable(.localRequestFailed)
                : .translated(translation(trimmed, wasCutShort: wasCutShort))
        }

        guard let message = HyMT2Prompt.message(for: request) else { return unavailable(.unsupportedPair) }
        let connection: LocalServerConnection
        do {
            connection = try await server.connection(for: configuration.get(), deadline: deadline)
        } catch {
            return unavailable(error as? InstantSentenceTranslationUnavailable ?? .localServerStartFailed)
        }

        await onEvent(.serverReady)
        do {
            try Task.checkCancellation()
            let promptTokens = await promptTokenCount(for: message, connection: connection, deadline: deadline)
            try Task.checkCancellation()
            guard let maxTokens = Self.outputTokenLimit(for: message, exactPromptTokens: promptTokens) else {
                return completed("", wasCutShort: true)
            }
            let request = try Self.chatRequest(connection: connection, message: message, maxTokens: maxTokens)
            var accumulated = ""
            for try await frame in http.frames(for: request) {
                try Task.checkCancellation()
                switch frame {
                case .delta(let text):
                    accumulated += text
                    if !accumulated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        await onEvent(.snapshot(translation(accumulated)))
                    }
                case .done:
                    return completed(accumulated)
                case .lengthLimit(let text):
                    return completed(accumulated + text, wasCutShort: true)
                case .error:
                    return unavailable(.localRequestFailed)
                case .ignore:
                    continue
                }
            }
        } catch {
            return unavailable(.localRequestFailed)
        }
        return unavailable(.localRequestFailed)
    }

    private func promptTokenCount(
        for message: String, connection: LocalServerConnection, deadline: ContinuousClock.Instant
    ) async -> Int? {
        struct Tokenisation: Decodable { let tokens: [Int] }
        let clock = ContinuousClock()
        let limit = min(deadline, clock.now.advanced(by: .seconds(tokenisationTimeout)))
        guard clock.now < limit else { return nil }
        var request = connection.request(path: "/tokenize", timeout: tokenisationTimeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONSerialization.data(withJSONObject: ["content": message]) else { return nil }
        request.httpBody = body

        // The HTTP timeout is an idle limit, so also bound the entire exchange.
        let (results, complete) = AsyncStream<Int?>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let timeout = Task {
            try? await clock.sleep(until: limit)
            _ = complete.yield(nil)
        }
        let probe = Task { [http, request] in
            guard !Task.isCancelled else { return }
            let data = try? await http.data(for: request)
            let count = data.flatMap { try? JSONDecoder().decode(Tokenisation.self, from: $0).tokens.count }
            _ = complete.yield(count)
        }
        defer {
            complete.finish()
            timeout.cancel()
            probe.cancel()
        }
        let count = await withTaskCancellationHandler {
            var iterator = results.makeAsyncIterator()
            return await iterator.next() ?? nil
        } onCancel: {
            complete.finish()
        }
        return clock.now < limit ? count : nil
    }

    private static func outputTokenLimit(for message: String, exactPromptTokens: Int?) -> Int? {
        let contextBudget = LocalServerCommand.contextSize - 64 // Reserve space for the chat template.
        if let exactPromptTokens {
            let remaining = contextBudget - exactPromptTokens
            guard remaining >= 64 else { return nil }
            return min(3 * exactPromptTokens + 64, remaining)
        }
        // The server enforces the context when the prompt count is estimated.
        return min(3 * estimatedTokenCount(for: message) + 64, contextBudget)
    }

    private static func estimatedTokenCount(for message: String) -> Int {
        var asciiBytes = 0
        var nonASCIICharacters = 0
        for character in message {
            if character.utf8.allSatisfy({ $0 < 0x80 }) {
                asciiBytes += character.utf8.count
            } else {
                nonASCIICharacters += 1
            }
        }
        return 2 * nonASCIICharacters + (asciiBytes + 2) / 3
    }

    static func chatRequest(connection: LocalServerConnection, message: String, maxTokens: Int) throws -> URLRequest {
        var request = connection.request(path: "/v1/chat/completions", timeout: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": connection.modelID,
            "messages": [["role": "user", "content": message]],
            "stream": true,
            "temperature": 0.7,
            "top_p": 0.6,
            "top_k": 20,
            "repeat_penalty": 1.05,
            "max_tokens": maxTokens,
        ])
        return request
    }
}
