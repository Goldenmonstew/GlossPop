import Foundation

struct OpenAITokenLimit {
    private enum Parameter: String {
        case maxTokens = "max_tokens"
        case maxCompletionTokens = "max_completion_tokens"

        var alternate: Self {
            self == .maxTokens ? .maxCompletionTokens : .maxTokens
        }

        func isRejected(in data: Data) -> Bool {
            guard data.count <= UpstreamErrorDetail.maximumBodyBytes else { return false }

            let quote = #"["'‘’“”`]*"#
            let name = #"\b\#(rawValue)\b"#
            let rejection = #"unsupported|unrecogni[sz]ed|unknown|unexpected|not\s+(?:(?:an?|the)\s+)?(?:supported|permitted|allowed|recogni[sz]ed)"#
            let argument = #"(?:\s+(?:(?:request|keyword)\s+)?(?:parameter|argument|field|property)s?(?:\s+(?:supplied|provided))?)?"#
            let patterns = [
                #"\#(name)\#(quote)(?:\s+parameter)?[\s:=]+(?:(?:is|are|was|were)\s+)?(?:(?:an?|the)\s+)?(?:\#(rejection))\b"#,
                #"\b(?:\#(rejection)|(?:does|do)\s+not\s+support)\#(argument)[\s:=]+(?:the\s+)?\#(quote)\#(name)"#,
                #"\buse\s+\#(quote)\b\#(alternate.rawValue)\b\#(quote)\s+instead\b"#,
            ]
            let pattern = patterns.joined(separator: "|")
            if let json = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                if let text = json as? String {
                    return isRejected(in: text, matching: pattern)
                }
                // Some relays wrap validation errors in a top-level validation field.
                if let validation = (json as? [String: Any])?["validation"],
                   isRejected(inErrorContainer: validation, matching: pattern) {
                    return true
                }
                return isRejected(inErrorContainer: json, matching: pattern, allowsArrayText: false)
            }
            guard let text = String(data: data, encoding: .utf8) else { return false }
            return isRejected(in: text, matching: pattern)
        }

        private func isRejected(in text: String, matching pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }

        private func isRejected(
            inErrorContainer value: Any,
            matching pattern: String,
            allowsArrayText: Bool = true
        ) -> Bool {
            if let fields = value as? [String: Any] {
                let parameter = (fields["param"] as? String)?.lowercased()
                let location = ((fields["loc"] as? [Any])?.last as? String)?.lowercased()
                if (parameter ?? location) == rawValue,
                   ["code", "type"].contains(where: { key in
                       guard let code = fields[key] as? String else { return false }
                       return Self.rejectionCodes.contains(code.lowercased())
                   }) {
                    return true
                }
                let allowsText = [parameter, location].compactMap { $0 }.allSatisfy { $0.isEmpty || $0 == rawValue }
                return fields.contains { key, field in
                    if let text = field as? String {
                        return allowsText && Self.errorTextKeys.contains(key) && isRejected(in: text, matching: pattern)
                    }
                    return Self.errorContainerKeys.contains(key)
                        && isRejected(inErrorContainer: field, matching: pattern)
                }
            }
            if let items = value as? [Any] {
                return items.contains { item in
                    if let text = item as? String {
                        return allowsArrayText && isRejected(in: text, matching: pattern)
                    }
                    return isRejected(inErrorContainer: item, matching: pattern, allowsArrayText: allowsArrayText)
                }
            }
            return false
        }

        private static let errorTextKeys: Set<String> = [
            "message", "msg", "detail", "details", "error", "error_description",
            "description", "reason", "code", "type", "param",
        ]
        private static let errorContainerKeys: Set<String> = ["error", "errors", "detail", "details"]

        private static let rejectionCodes: Set<String> = [
            "unsupported_parameter", "unrecognized_parameter", "unrecognised_parameter",
            "unknown_parameter", "unexpected_parameter", "extra_forbidden",
        ]
    }

    private struct Key: Hashable {
        let endpoint: URL
        let model: String
    }

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var acceptedParameters: [Key: Parameter] = [:]

    private let key: Key
    private var parameter: Parameter
    private var usedFallback = false

    init(endpoint: URL, model: String) {
        let host = endpoint.host?.lowercased()
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: true)
        components?.scheme = endpoint.scheme?.lowercased()
        components?.host = host
        components?.user = nil
        components?.password = nil
        components?.fragment = nil
        let key = Key(endpoint: components?.url ?? endpoint, model: model)
        self.key = key
        parameter = Self.cacheLock.withLock { Self.acceptedParameters[key] }
            ?? (host == "api.openai.com" ? .maxCompletionTokens : .maxTokens)
    }

    func encode(_ body: [String: Any]) throws -> Data {
        var body = body
        body[parameter.rawValue] = 4096
        return try JSONSerialization.data(withJSONObject: body)
    }

    mutating func switchIfRejected(statusCode: Int, errorBody: Data?) -> Bool {
        guard statusCode == 400, !usedFallback, let errorBody, parameter.isRejected(in: errorBody) else {
            return false
        }
        parameter = parameter.alternate
        usedFallback = true
        return true
    }

    func rememberAcceptedParameter() {
        guard usedFallback else { return }
        Self.cacheLock.withLock { Self.acceptedParameters[key] = parameter }
    }

    static func resetCache() {
        cacheLock.withLock { acceptedParameters.removeAll() }
    }
}
