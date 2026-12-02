import Foundation

enum BYOKAPIFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case openAI
    case anthropic
}

enum BYOKAPIKeyHeader: String, Codable, CaseIterable, Hashable, Sendable {
    case automatic
    case authorizationBearer
    case xAPIKey
    case none
}

// BYOK config: an OpenAI- or Anthropic-compatible custom endpoint (cloud / 中转 relay / local).
// base URL + model in UserDefaults; API key in Keychain (PLAN §4, §3). For 国行 no-FM users this is
// the primary refine path.
enum BYOKConfig {
    private static let kEnabled = "byok.enabled"
    private static let kBaseURL = "byok.baseURL"
    private static let kModel = "byok.model"
    /// The single pre-scoping Keychain item; only the launch migration still reads it.
    static let legacyKeyAccount = "byok.apiKey"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: kEnabled) }
        set { UserDefaults.standard.set(newValue, forKey: kEnabled) }
    }
    static var baseURL: String {
        get { UserDefaults.standard.string(forKey: kBaseURL) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: kBaseURL) }
    }
    static var model: String {
        get { UserDefaults.standard.string(forKey: kModel) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: kModel) }
    }
    /// The API key entered for the saved endpoint. Keys are scoped per endpoint so a key entered for one
    /// provider can never be sent to another.
    static var apiKey: String { apiKey(forEndpoint: baseURL) }

    /// Endpoint identity used to scope API keys: the origin, i.e. lower-cased scheme + host + effective
    /// port (`https://api.example.com:443`, `http://[::1]:11434`). The scheme is part of it so a key
    /// entered for an https endpoint is never sent in cleartext to the same host and port over http.
    /// Path, scheme spelling and user info do not change which server receives the key.
    /// nil when the string is not a valid http(s) endpoint.
    static func endpointIdentity(_ base: String) -> String? {
        guard let u = url(base), let scheme = u.scheme?.lowercased(), var host = u.host?.lowercased()
        else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        let port = u.port ?? (scheme == "http" ? 80 : 443)
        return host.contains(":") ? "\(scheme)://[\(host)]:\(port)" : "\(scheme)://\(host):\(port)"
    }

    static func apiKeyAccount(forIdentity identity: String) -> String { "byok.apiKey@\(identity)" }

    static func apiKey(
        forEndpoint base: String,
        store: any BYOKSecretStore = KeychainSecretStore()
    ) -> String {
        guard let identity = endpointIdentity(base) else { return "" }
        return apiKey(forIdentity: identity, store: store)
    }

    static func apiKey(
        forIdentity identity: String,
        store: any BYOKSecretStore = KeychainSecretStore()
    ) -> String {
        store.get(account: apiKeyAccount(forIdentity: identity)) ?? ""
    }

    /// Stores (or, for an empty value, deletes) the key of one endpoint. Returns false if the write
    /// failed, so Settings never claims success for a key that was not saved or is still stored.
    @discardableResult
    static func setAPIKey(
        _ value: String,
        forIdentity identity: String,
        store: any BYOKSecretStore = KeychainSecretStore()
    ) -> Bool {
        let account = apiKeyAccount(forIdentity: identity)
        if value.isEmpty { return store.delete(account: account) }
        return store.set(value, account: account)
    }

    /// UserDefaults key recording which endpoint identity the legacy single key belongs to.
    static let legacyKeyOwnerKey = "byok.legacyKeyOwner"
    /// Recorded owner when no valid endpoint was saved: the legacy key cannot be attributed to anyone.
    /// It cannot collide with an endpoint identity, which always contains a colon.
    static let legacyKeyOwnerNone = "none"

    /// One-time launch migration: the legacy single key was always sent to whatever endpoint was saved,
    /// so it moves to that endpoint only. The owner is decided once, on the first launch that runs this,
    /// and recorded before the Keychain is touched: if this attempt cannot finish (unreadable Keychain,
    /// failed write) and the user changes the endpoint before the next launch, the key still goes only to
    /// the endpoint it was entered for. With no owner the key is deleted once it can be read. An existing
    /// scoped key is never overwritten. The legacy item is deleted afterwards, but kept when the scoped
    /// write failed so the next launch can retry.
    static func migrateLegacyAPIKeyIfNeeded(
        store: any BYOKSecretStore = KeychainSecretStore(),
        defaults: UserDefaults = .standard
    ) {
        let owner = legacyKeyOwner(defaults: defaults)
        guard let legacy = store.get(account: legacyKeyAccount) else { return }
        if !legacy.isEmpty, owner != legacyKeyOwnerNone,
           apiKey(forIdentity: owner, store: store).isEmpty {
            guard setAPIKey(legacy, forIdentity: owner, store: store) else { return }
        }
        _ = store.delete(account: legacyKeyAccount)
    }

    /// The recorded owner of the legacy key; on the first call, the identity of the endpoint saved in
    /// `defaults` at that moment (or `legacyKeyOwnerNone`), which is recorded and never changes again.
    static func legacyKeyOwner(defaults: UserDefaults) -> String {
        if let recorded = defaults.string(forKey: legacyKeyOwnerKey) { return recorded }
        let owner = endpointIdentity(defaults.string(forKey: kBaseURL) ?? "") ?? legacyKeyOwnerNone
        defaults.set(owner, forKey: legacyKeyOwnerKey)
        return owner
    }

    static var isReady: Bool { readiness == .ready }

    /// Whether the saved model configuration can translate, and if not, which step is missing.
    enum Readiness: Equatable, Sendable {
        case ready
        /// Endpoint and model are set, but the user has not yet confirmed this cloud host once with
        /// "Check compatibility"; nothing is sent to it until they do.
        case awaitingConfirmation(host: String)
        case notConfigured
    }

    /// Pure readiness rule. A loopback endpoint or a host the user confirmed is ready; `isEnabled` also
    /// counts, because it is only ever set after a confirmation (or by an earlier release's explicit
    /// switch). An unconfirmed cloud host is never treated as ready.
    static func readiness(
        baseURL: String,
        model: String,
        isEnabled: Bool,
        confirmedHosts: Set<String>
    ) -> Readiness {
        guard let host = url(baseURL)?.host, !host.isEmpty,
              !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return .notConfigured }
        if isEnabled || isLocal(baseURL) || confirmedHosts.contains(host.lowercased()) { return .ready }
        return .awaitingConfirmation(host: host)
    }

    /// Readiness of the saved configuration.
    static var readiness: Readiness {
        readiness(baseURL: baseURL, model: model, isEnabled: isEnabled, confirmedHosts: confirmedHosts)
    }

    // Per-mode (like Bob/openai-translator): word/phrase → dictionary, sentence → +syntax. Default on.
    private static func boolDefaultTrue(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? true : UserDefaults.standard.bool(forKey: key)
    }
    static var sentenceAnalysisEnabled: Bool {
        get { boolDefaultTrue("output.sentence") }
        set { UserDefaults.standard.set(newValue, forKey: "output.sentence") }
    }

    // Reasoning effort ("default" = OMIT the param). Default "default" so NON-reasoning models (e.g.
    // gpt-4o-mini) aren't rejected with HTTP 400 — reasoning-model users opt into "low" for speed.
    static var reasoningEffort: String {
        get { UserDefaults.standard.string(forKey: "model.reasoningEffort") ?? "default" }
        set { UserDefaults.standard.set(newValue, forKey: "model.reasoningEffort") }
    }

    private static let kApiFormat = "byok.apiFormat"
    static var apiFormat: BYOKAPIFormat {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: kApiFormat) else { return .openAI }
            return BYOKAPIFormat(rawValue: rawValue) ?? .openAI
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: kApiFormat) }
    }

    private static let kApiKeyHeader = "byok.apiKeyHeader"
    static var apiKeyHeader: BYOKAPIKeyHeader {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: kApiKeyHeader) else { return .automatic }
            return BYOKAPIKeyHeader(rawValue: rawValue) ?? .automatic
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: kApiKeyHeader) }
    }

    // API path appended to the host base (like the competitor's "Custom API Path"), default OpenAI's.
    private static let kApiPath = "byok.apiPath"
    static var apiPath: String {
        get {
            let defaultPath = apiFormat == .anthropic ? "/v1/messages" : "/v1/chat/completions"
            guard let stored = UserDefaults.standard.string(forKey: kApiPath),
                  !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return defaultPath }
            return stored
        }
        set { UserDefaults.standard.set(newValue, forKey: kApiPath) }
    }

    // Custom prompt (advanced): overrides the built-in plain-translation prompt. $text / $target substituted.
    static var customPromptEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: "prompt.customEnabled") }
        set { UserDefaults.standard.set(newValue, forKey: "prompt.customEnabled") }
    }
    static var customSystemPrompt: String {
        get { UserDefaults.standard.string(forKey: "prompt.system") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "prompt.system") }
    }
    static var customUserPrompt: String {
        get { UserDefaults.standard.string(forKey: "prompt.user") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "prompt.user") }
    }

    /// One-time launch migration: split a legacy full base URL into host-base + apiPath, PRESERVING the exact
    /// old request URL (old code did `base.appending(path: "chat/completions")`), then derive base via
    /// URLComponents so host/port/IPv6/userinfo survive. Also heal a stale enabled=false.
    static func migrateURLSplitIfNeeded() {
        if UserDefaults.standard.object(forKey: kApiPath) == nil, let oldBase = url(baseURL) {
            if UserDefaults.standard.object(forKey: kApiFormat) != nil {
                // A format-aware configuration belongs to the new schema. If its path is missing, use that
                // protocol's default and retain any SDK-style prefix carried by the base URL.
                let defaultPath = apiFormat == .anthropic ? "/v1/messages" : "/v1/chat/completions"
                let folded = fold(base: oldBase.absoluteString, path: defaultPath)
                baseURL = folded.base
                apiPath = folded.path
            } else {
                let oldChat = oldBase.appending(path: "chat/completions")      // EXACT pre-migration URL
                if var comp = URLComponents(url: oldChat, resolvingAgainstBaseURL: false), comp.host != nil {
                    let pathQuery = comp.path + (comp.query.map { "?\($0)" } ?? "")
                    comp.path = ""; comp.query = nil; comp.fragment = nil      // base = scheme://[user@]host[:port]
                    if let hostBase = comp.string {
                        baseURL = hostBase
                        apiPath = pathQuery.isEmpty ? "/v1/chat/completions" : pathQuery
                    }
                }
            }
        }
        // The original Anthropic preset incorrectly used OpenAI Chat Completions and predates apiFormat.
        // Heal only that impossible official combination; custom endpoints and explicit new formats stay put.
        if UserDefaults.standard.object(forKey: kApiFormat) == nil,
           host(baseURL).lowercased() == "api.anthropic.com" {
            let oldPath = sanitizedPath(apiPath)
            if oldPath.path.hasSuffix("/chat/completions") {
                apiPath = "/v1/messages" + (oldPath.query.map { "?\($0)" } ?? "")
                apiFormat = .anthropic
            }
        }
        // Configured-but-disabled (legacy enabled toggle removed) → heal so translation works — but NEVER
        // auto-enable an un-consented CLOUD endpoint (that would send text to a third party on first hotkey
        // without the consent prompt). Local is always safe; remote only if already consented.
        if !isEnabled, !model.isEmpty, let u = url(baseURL) {
            if isLocal(baseURL) || isConfirmedHost(u.host ?? "") { isEnabled = true }
        }
    }

    /// Reduce a user/path string to PATH (+query) only, dropping any scheme/host so `apiPath` can never
    /// redirect the request to another host or bypass consent. Defaults to the OpenAI route.
    static func sanitizedPath(_ raw: String) -> (path: String, query: String?) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comp = URLComponents(string: t), comp.host != nil {   // someone pasted a full URL → keep only path+query
            return (comp.path.isEmpty ? "/v1/chat/completions" : comp.path, comp.query)
        }
        var p = t.isEmpty ? "/v1/chat/completions" : t
        if !p.hasPrefix("/") { p = "/" + p }
        if let q = p.firstIndex(of: "?") { return (String(p[..<q]), String(p[p.index(after: q)...])) }
        return (p, nil)
    }

    /// Split a base URL into a host-only base + any path it carried (so a user who pastes ".../aigc" into the
    /// base field doesn't silently lose that prefix — it's folded into the path).
    static func hostOnly(_ base: String) -> (base: String, path: String?, query: String?) {
        guard let u = url(base), var comp = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return (base, nil, nil) }
        let path = comp.path, query = comp.query
        comp.path = ""; comp.query = nil; comp.fragment = nil
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return (comp.string ?? base, (trimmed.isEmpty || trimmed == "/") ? nil : trimmed, query)
    }

    /// Single source of truth for normalizing user input into (host-only base, full path[+query]). Used by
    /// save(), capability assessment and fetchModels() so the tested endpoint is ALWAYS the persisted one.
    static func fold(base rawBase: String, path rawPath: String) -> (base: String, path: String) {
        let split = hostOnly(normalized(rawBase))
        let ap = sanitizedPath(rawPath)
        let mergedQuery = ap.query ?? split.query
        let mergedPath = mergePaths(prefix: split.path, suffix: ap.path)
        return (split.base, mergedPath + (mergedQuery.map { "?\($0)" } ?? ""))
    }

    /// Join a path-bearing base URL with an API path using the longest shared segment boundary. This accepts
    /// both SDK-style bases (`.../apps/anthropic` + `/v1/messages`) and complete request URLs without
    /// producing duplicated routes such as `/v1/messages/v1/messages` or `/v1/v1/chat/completions`.
    private static func mergePaths(prefix: String?, suffix: String) -> String {
        let left = (prefix ?? "").split(separator: "/").map(String.init)
        let right = suffix.split(separator: "/").map(String.init)
        var overlap = min(left.count, right.count)
        while overlap > 0 && Array(left.suffix(overlap)) != Array(right.prefix(overlap)) {
            overlap -= 1
        }
        return "/" + (left + Array(right.dropFirst(overlap))).joined(separator: "/")
    }

    /// Full model request URL = host base + path, built via URLComponents (no string injection). The path
    /// is host-stripped, so `apiPath` stays a path on the configured host. nil if base isn't a valid host.
    static func chatURL(base: String, path: String) -> URL? {
        guard let host = url(base), var comp = URLComponents(url: host, resolvingAgainstBaseURL: false) else { return nil }
        let cleaned = sanitizedPath(path)
        comp.path = cleaned.path
        comp.query = cleaned.query
        return comp.url
    }
    /// Derive the sibling /models URL from either supported request path, preserving any provider prefix
    /// and query so it matches the configured endpoint (e.g. /relay/v1/messages → /relay/v1/models).
    static func modelsURL(base: String, path: String) -> URL? {
        let folded = fold(base: base, path: path)
        let parts = sanitizedPath(folded.path)
        let suffixes = ["/chat/completions", "/messages"]
        let matched = suffixes.first { parts.path.hasSuffix($0) }
        let modelsPath = matched.map { String(parts.path.dropLast($0.count)) + "/models" } ?? "/v1/models"
        return chatURL(base: folded.base, path: modelsPath + (parts.query.map { "?\($0)" } ?? ""))
    }

    /// Earlier releases remembered only ONE confirmed host under this key; it is still honoured and is
    /// folded into the set on the next confirmation.
    private static let kLegacyConsentedHost = "byok.consentedHost"
    private static let kConfirmedHosts = "byok.confirmedHosts"

    /// Every cloud/relay host the user confirmed (with "Check compatibility") that selected text may be
    /// sent to, lower-cased. Returning to one of them needs no new check.
    static var confirmedHosts: Set<String> {
        let defaults = UserDefaults.standard
        var hosts = Set((defaults.stringArray(forKey: kConfirmedHosts) ?? []).map { $0.lowercased() })
        if let legacy = defaults.string(forKey: kLegacyConsentedHost), !legacy.isEmpty {
            hosts.insert(legacy.lowercased())
        }
        return hosts
    }

    static func isConfirmedHost(_ host: String) -> Bool {
        !host.isEmpty && confirmedHosts.contains(host.lowercased())
    }

    /// Record the user's one-time confirmation for `host` (case-insensitive).
    static func confirmHost(_ host: String) {
        let lowered = host.lowercased()
        guard !lowered.isEmpty else { return }
        var hosts = confirmedHosts
        hosts.insert(lowered)
        UserDefaults.standard.set(hosts.sorted(), forKey: kConfirmedHosts)
        UserDefaults.standard.removeObject(forKey: kLegacyConsentedHost)
    }

    /// Normalize a user-typed base URL: trim + prefix https:// if no scheme (so "host/v1" works).
    static func normalized(_ string: String) -> String {
        let t = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return t }
        // Only prefix https:// when there's NO scheme at all (else "ftp://x" → "https://ftp://x").
        return t.contains("://") ? t : "https://" + t
    }

    /// A VALID http(s) URL with a real host, or nil. Prevents `URL(string:"localhost:11434/v1")`
    /// parsing "localhost" as a scheme (host==nil) — which inverted the privacy badge.
    static func url(_ string: String) -> URL? {
        guard let u = URL(string: normalized(string)),
              let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = u.host, !host.isEmpty else { return nil }
        return u
    }

    /// Loopback ONLY counts as on-device (LAN/relay = text leaves this Mac — PLAN §3).
    static func isLocal(_ urlString: String) -> Bool {
        guard let host = url(urlString)?.host?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    static func host(_ urlString: String) -> String { url(urlString)?.host ?? urlString }

    /// How an endpoint's traffic travels, as App Transport Security (default policy, no exceptions) will
    /// treat it.
    enum Transport: Equatable, Sendable {
        case secure
        case loopback
        /// http:// to a destination ATS refuses (public IP literals and every dotted name other than
        /// `.local`), so every request fails.
        case cleartextBlocked(host: String)
        /// http:// to a destination ATS allows: a private, link-local or loopback-range IP literal, a
        /// single-label name or a `.local` name. The API key and the selected text travel unencrypted.
        case cleartextExposed(host: String)
    }

    /// nil when the string is not a valid http(s) endpoint.
    static func transport(_ base: String) -> Transport? {
        guard let u = url(base), let scheme = u.scheme?.lowercased(), let host = u.host else { return nil }
        if scheme == "https" { return .secure }
        if isLocal(base) { return .loopback }
        var name = host.lowercased()
        if name.hasPrefix("["), name.hasSuffix("]") { name = String(name.dropFirst().dropLast()) }
        if let zone = name.firstIndex(of: "%") { name = String(name[..<zone]) }
        if isIPAddressLiteral(name) {
            return isCleartextPermittedAddress(name) ? .cleartextExposed(host: host) : .cleartextBlocked(host: host)
        }
        if name.hasSuffix(".") { name.removeLast() }
        if !name.contains(".") || name.hasSuffix(".local") { return .cleartextExposed(host: host) }
        return .cleartextBlocked(host: host)
    }

    /// Whether the default ATS policy permits plain http to this IP literal: IPv4 127.0.0.0/8, 10.0.0.0/8,
    /// 172.16.0.0/12, 192.168.0.0/16 and 169.254.0.0/16; IPv6 ::1, fc00::/7 and fe80::/10. Every other
    /// address (public ranges, 100.64.0.0/10, 0.0.0.0, documentation ranges) is refused.
    static func isCleartextPermittedAddress(_ address: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            let a = UInt32(bigEndian: v4.s_addr)
            let first = a >> 24, second = (a >> 16) & 0xFF
            return first == 127 || first == 10
                || (first == 172 && (16...31).contains(second))
                || (first == 192 && second == 168)
                || (first == 169 && second == 254)
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if bytes.dropLast().allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }   // ::1
        return (bytes[0] & 0xFE) == 0xFC                                              // fc00::/7
            || (bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80)                        // fe80::/10
    }

    /// True for an IPv4 or IPv6 address literal (an IPv6 zone suffix such as `%en0` is ignored).
    static func isIPAddressLiteral(_ host: String) -> Bool {
        var bare = host
        if bare.hasPrefix("["), bare.hasSuffix("]") { bare = String(bare.dropFirst().dropLast()) }
        if let zone = bare.firstIndex(of: "%") { bare = String(bare[..<zone]) }
        guard !bare.isEmpty else { return false }
        var v4 = in_addr()
        var v6 = in6_addr()
        return inet_pton(AF_INET, bare, &v4) == 1 || inet_pton(AF_INET6, bare, &v6) == 1
    }

    /// Immutable snapshot captured when a refine starts, so request + provenance stay consistent
    /// even if the user edits settings mid-stream (privacy promise).
    static func snapshot(store: any BYOKSecretStore = KeychainSecretStore()) -> BYOKSnapshot? {
        guard isReady else { return nil }
        return BYOKSnapshot(baseURL: normalized(baseURL), apiPath: apiPath, apiFormat: apiFormat,
                            apiKeyHeader: apiKeyHeader,
                            model: model, apiKey: apiKey(forEndpoint: baseURL, store: store),
                            reasoningEffort: reasoningEffort,
                            customSystem: customPromptEnabled ? customSystemPrompt : "",
                            customUser: customPromptEnabled ? customUserPrompt : "")
    }
}

struct BYOKSnapshot: Sendable {
    let baseURL: String
    let apiPath: String
    let apiFormat: BYOKAPIFormat
    let apiKeyHeader: BYOKAPIKeyHeader
    let model: String
    let apiKey: String
    let reasoningEffort: String      // "default" = omit the param
    let customSystem: String         // empty = use the built-in prompt
    let customUser: String

    init(
        baseURL: String,
        apiPath: String,
        apiFormat: BYOKAPIFormat = .openAI,
        apiKeyHeader: BYOKAPIKeyHeader = .automatic,
        model: String,
        apiKey: String,
        reasoningEffort: String,
        customSystem: String,
        customUser: String
    ) {
        self.baseURL = baseURL
        self.apiPath = apiPath
        self.apiFormat = apiFormat
        self.apiKeyHeader = apiKeyHeader
        self.model = model
        self.apiKey = apiKey
        self.reasoningEffort = reasoningEffort
        self.customSystem = customSystem
        self.customUser = customUser
    }

    var host: String { BYOKConfig.host(baseURL) }
    var isLocal: Bool { BYOKConfig.isLocal(baseURL) }
    var chatURL: URL? {
        let folded = BYOKConfig.fold(base: baseURL, path: apiPath)
        return BYOKConfig.chatURL(base: folded.base, path: folded.path)
    }
    // Result card shows the MODEL (like Bob/openai-translator), not the raw endpoint — but still marks the
    // DESTINATION (本机 vs 云) so the panel honors the "标注去向" promise without exposing the URL.
    var label: String { model }
    var provenance: String { isLocal ? String(localized: " · on-device") : String(localized: " · cloud") }

    /// Capability assessment measures the model with GlossPop's built-in prompts. A saved custom prompt
    /// may contain private text and can also replace `$text` entirely, so it is neither sent nor evaluated.
    var forCapabilityAssessment: BYOKSnapshot {
        BYOKSnapshot(
            baseURL: baseURL,
            apiPath: apiPath,
            apiFormat: apiFormat,
            apiKeyHeader: apiKeyHeader,
            model: model,
            apiKey: apiKey,
            reasoningEffort: reasoningEffort,
            customSystem: "",
            customUser: ""
        )
    }
}
