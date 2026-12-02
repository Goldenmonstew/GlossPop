import XCTest
@testable import GlossPop

final class BYOKConfigTests: XCTestCase {
    // Privacy: a scheme-less loopback URL must NOT be classified as cloud.
    func testSchemeLessLocalhostIsLocal() {
        XCTAssertTrue(BYOKConfig.isLocal("localhost:11434/v1"))
        XCTAssertTrue(BYOKConfig.isLocal("http://127.0.0.1:11434/v1"))
        XCTAssertTrue(BYOKConfig.isLocal("https://localhost/v1"))
    }

    func testCloudIsNotLocal() {
        XCTAssertFalse(BYOKConfig.isLocal("api.openai.com/v1"))
        XCTAssertFalse(BYOKConfig.isLocal("https://relay.example.com/aigc/v1"))
    }

    func testURLValidation() {
        XCTAssertNotNil(BYOKConfig.url("api.openai.com/v1"))      // scheme auto-prefixed
        XCTAssertNotNil(BYOKConfig.url("https://api.openai.com/v1"))
        XCTAssertNil(BYOKConfig.url(""))                          // empty
        XCTAssertNil(BYOKConfig.url("not a url"))                 // space → invalid
        XCTAssertNil(BYOKConfig.url("ftp://example.com"))         // wrong scheme
    }

    func testNormalizePrefixesHTTPS() {
        XCTAssertEqual(BYOKConfig.normalized("api.openai.com/v1"), "https://api.openai.com/v1")
        XCTAssertEqual(BYOKConfig.normalized("http://x/v1"), "http://x/v1")   // keeps explicit scheme
        XCTAssertEqual(BYOKConfig.normalized("  https://x/v1  "), "https://x/v1") // trims
    }

    func testHostExtraction() {
        XCTAssertEqual(BYOKConfig.host("relay.example.com/aigc/v1"), "relay.example.com")
    }

    func testMissingOrInvalidAPIFormatDefaultsToOpenAI() {
        let defaults = UserDefaults.standard
        let key = "byok.apiFormat"
        let originalValue = defaults.object(forKey: key)
        defer { restore(originalValue, forKey: key, in: defaults) }

        defaults.removeObject(forKey: key)
        XCTAssertEqual(BYOKConfig.apiFormat, .openAI)

        defaults.set("unsupported", forKey: key)
        XCTAssertEqual(BYOKConfig.apiFormat, .openAI)
    }

    func testMissingOrInvalidAPIKeyHeaderDefaultsToAutomatic() {
        let defaults = UserDefaults.standard
        let key = "byok.apiKeyHeader"
        let originalValue = defaults.object(forKey: key)
        defer { restore(originalValue, forKey: key, in: defaults) }

        defaults.removeObject(forKey: key)
        XCTAssertEqual(BYOKConfig.apiKeyHeader, .automatic)

        defaults.set("unsupported", forKey: key)
        XCTAssertEqual(BYOKConfig.apiKeyHeader, .automatic)
    }

    func testMissingAPIPathUsesTheSelectedFormatsDefault() {
        let defaults = UserDefaults.standard
        let keys = ["byok.apiFormat", "byok.apiPath"]
        let originalValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys { restore(originalValues[key] ?? nil, forKey: key, in: defaults) }
        }

        defaults.removeObject(forKey: "byok.apiPath")
        BYOKConfig.apiFormat = .openAI
        XCTAssertEqual(BYOKConfig.apiPath, "/v1/chat/completions")

        BYOKConfig.apiFormat = .anthropic
        XCTAssertEqual(BYOKConfig.apiPath, "/v1/messages")

        defaults.set("  ", forKey: "byok.apiPath")
        XCTAssertEqual(BYOKConfig.apiPath, "/v1/messages")
    }

    func testMigrationUsesTheExplicitAnthropicFormatWhenPathIsMissing() {
        let defaults = UserDefaults.standard
        let keys = ["byok.enabled", "byok.baseURL", "byok.model", "byok.apiFormat", "byok.apiPath"]
        let originalValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys { restore(originalValues[key] ?? nil, forKey: key, in: defaults) }
        }

        BYOKConfig.isEnabled = true
        BYOKConfig.baseURL = "https://relay.example.com/apps/anthropic"
        BYOKConfig.model = "relay-model"
        BYOKConfig.apiFormat = .anthropic
        defaults.removeObject(forKey: "byok.apiPath")

        BYOKConfig.migrateURLSplitIfNeeded()

        XCTAssertEqual(BYOKConfig.baseURL, "https://relay.example.com")
        XCTAssertEqual(BYOKConfig.apiPath, "/apps/anthropic/v1/messages")
        XCTAssertEqual(BYOKConfig.apiFormat, .anthropic)
    }

    func testAPIFormatPersistsIntoSnapshot() {
        let defaults = UserDefaults.standard
        let keys = [
            "byok.enabled",
            "byok.baseURL",
            "byok.model",
            "byok.apiFormat",
            "byok.apiKeyHeader",
            "byok.apiPath",
        ]
        let originalValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys { restore(originalValues[key] ?? nil, forKey: key, in: defaults) }
        }

        BYOKConfig.isEnabled = true
        BYOKConfig.baseURL = "https://dashscope.aliyuncs.com"
        BYOKConfig.model = "deepseek-v4-pro"
        BYOKConfig.apiFormat = .anthropic
        BYOKConfig.apiKeyHeader = .authorizationBearer
        BYOKConfig.apiPath = "/apps/anthropic/v1/messages"

        let snapshot = BYOKConfig.snapshot(store: InMemorySecretStore())
        XCTAssertEqual(snapshot?.apiFormat, .anthropic)
        XCTAssertEqual(snapshot?.apiKeyHeader, .authorizationBearer)
        XCTAssertEqual(snapshot?.forCapabilityAssessment.apiFormat, .anthropic)
        XCTAssertEqual(snapshot?.forCapabilityAssessment.apiKeyHeader, .authorizationBearer)
        XCTAssertEqual(defaults.string(forKey: "byok.apiFormat"), BYOKAPIFormat.anthropic.rawValue)
        XCTAssertEqual(
            defaults.string(forKey: "byok.apiKeyHeader"),
            BYOKAPIKeyHeader.authorizationBearer.rawValue
        )
    }

    func testLegacyOfficialAnthropicPresetMigratesToMessagesAPI() {
        let defaults = UserDefaults.standard
        let keys = [
            "byok.enabled",
            "byok.baseURL",
            "byok.model",
            "byok.apiFormat",
            "byok.apiPath",
        ]
        let originalValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys { restore(originalValues[key] ?? nil, forKey: key, in: defaults) }
        }

        BYOKConfig.isEnabled = true
        BYOKConfig.baseURL = "https://api.anthropic.com"
        BYOKConfig.model = "claude-haiku-4-5"
        BYOKConfig.apiPath = "/v1/chat/completions?beta=test"
        defaults.removeObject(forKey: "byok.apiFormat")

        BYOKConfig.migrateURLSplitIfNeeded()

        XCTAssertEqual(BYOKConfig.baseURL, "https://api.anthropic.com")
        XCTAssertEqual(BYOKConfig.apiPath, "/v1/messages?beta=test")
        XCTAssertEqual(BYOKConfig.apiFormat, .anthropic)
    }

    func testLegacyAnthropicMigrationDoesNotOverrideAnExplicitFormat() {
        let defaults = UserDefaults.standard
        let keys = ["byok.enabled", "byok.baseURL", "byok.model", "byok.apiFormat", "byok.apiPath"]
        let originalValues = Dictionary(uniqueKeysWithValues: keys.map { ($0, defaults.object(forKey: $0)) })
        defer {
            for key in keys { restore(originalValues[key] ?? nil, forKey: key, in: defaults) }
        }

        BYOKConfig.isEnabled = true
        BYOKConfig.baseURL = "https://api.anthropic.com"
        BYOKConfig.model = "relay-model"
        BYOKConfig.apiPath = "/custom/chat/completions"
        BYOKConfig.apiFormat = .openAI

        BYOKConfig.migrateURLSplitIfNeeded()

        XCTAssertEqual(BYOKConfig.apiPath, "/custom/chat/completions")
        XCTAssertEqual(BYOKConfig.apiFormat, .openAI)
    }

    // MARK: - Readiness and confirmed hosts

    func testExpectedBehaviourReadinessIsNotConfiguredWithoutAValidEndpointOrModel() {
        XCTAssertEqual(
            BYOKConfig.readiness(baseURL: "", model: "m", isEnabled: true, confirmedHosts: []),
            .notConfigured
        )
        XCTAssertEqual(
            BYOKConfig.readiness(baseURL: "ftp://x.example.com", model: "m", isEnabled: true, confirmedHosts: []),
            .notConfigured
        )
        XCTAssertEqual(
            BYOKConfig.readiness(
                baseURL: "https://api.example.com",
                model: "  ",
                isEnabled: true,
                confirmedHosts: ["api.example.com"]
            ),
            .notConfigured
        )
    }

    func testExpectedBehaviourUnconfirmedCloudHostAwaitsConfirmation() {
        XCTAssertEqual(
            BYOKConfig.readiness(
                baseURL: "https://api.example.com",
                model: "m",
                isEnabled: false,
                confirmedHosts: ["other.example.com"]
            ),
            .awaitingConfirmation(host: "api.example.com")
        )
    }

    func testExpectedBehaviourConfirmedHostIsReadyCaseInsensitively() {
        XCTAssertEqual(
            BYOKConfig.readiness(
                baseURL: "https://API.Example.com/v1",
                model: "m",
                isEnabled: false,
                confirmedHosts: ["api.example.com"]
            ),
            .ready
        )
    }

    func testExpectedBehaviourLoopbackIsReadyWithoutConfirmation() {
        XCTAssertEqual(
            BYOKConfig.readiness(baseURL: "http://localhost:11434", model: "qwen3", isEnabled: false, confirmedHosts: []),
            .ready
        )
    }

    func testExpectedBehaviourEveryConfirmedHostIsRemembered() {
        let saved = saveKeys(["byok.confirmedHosts", "byok.consentedHost"])
        defer { restoreKeys(saved) }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "byok.confirmedHosts")
        defaults.removeObject(forKey: "byok.consentedHost")

        BYOKConfig.confirmHost("api.openai.com")
        BYOKConfig.confirmHost("API.DeepSeek.com")

        XCTAssertEqual(BYOKConfig.confirmedHosts, ["api.openai.com", "api.deepseek.com"])
        XCTAssertTrue(BYOKConfig.isConfirmedHost("api.openai.com"))
        XCTAssertTrue(BYOKConfig.isConfirmedHost("api.deepseek.com"))
        XCTAssertFalse(BYOKConfig.isConfirmedHost("relay.example.com"))
        XCTAssertFalse(BYOKConfig.isConfirmedHost(""))
    }

    func testExpectedBehaviourLegacySingleConfirmedHostIsKeptAndMigrated() {
        let saved = saveKeys(["byok.confirmedHosts", "byok.consentedHost"])
        defer { restoreKeys(saved) }
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "byok.confirmedHosts")
        defaults.set("Relay.Example.com", forKey: "byok.consentedHost")

        XCTAssertTrue(BYOKConfig.isConfirmedHost("relay.example.com"))

        BYOKConfig.confirmHost("api.openai.com")

        XCTAssertNil(defaults.object(forKey: "byok.consentedHost"))
        XCTAssertEqual(BYOKConfig.confirmedHosts, ["relay.example.com", "api.openai.com"])
    }

    func testExpectedBehaviourReturningToAConfirmedHostIsReadyAgain() {
        let saved = saveKeys(["byok.enabled", "byok.baseURL", "byok.model", "byok.confirmedHosts", "byok.consentedHost"])
        defer { restoreKeys(saved) }
        UserDefaults.standard.removeObject(forKey: "byok.consentedHost")
        UserDefaults.standard.removeObject(forKey: "byok.confirmedHosts")
        BYOKConfig.confirmHost("api.openai.com")
        BYOKConfig.model = "m"

        BYOKConfig.isEnabled = false
        BYOKConfig.baseURL = "https://relay.example.com"
        XCTAssertEqual(BYOKConfig.readiness, .awaitingConfirmation(host: "relay.example.com"))
        XCTAssertNil(BYOKConfig.snapshot(store: InMemorySecretStore()))

        BYOKConfig.baseURL = "https://api.openai.com"
        XCTAssertEqual(BYOKConfig.readiness, .ready)
        XCTAssertNotNil(BYOKConfig.snapshot(store: InMemorySecretStore()))
    }

    func testExpectedBehaviourMigrationNeverEnablesAnUnconfirmedCloudHost() {
        let saved = saveKeys([
            "byok.enabled", "byok.baseURL", "byok.model", "byok.apiFormat", "byok.apiPath",
            "byok.confirmedHosts", "byok.consentedHost",
        ])
        defer { restoreKeys(saved) }
        UserDefaults.standard.removeObject(forKey: "byok.consentedHost")
        UserDefaults.standard.set(["api.openai.com"], forKey: "byok.confirmedHosts")
        BYOKConfig.isEnabled = false
        BYOKConfig.baseURL = "https://relay.example.com"
        BYOKConfig.apiPath = "/v1/chat/completions"
        BYOKConfig.apiFormat = .openAI
        BYOKConfig.model = "m"

        BYOKConfig.migrateURLSplitIfNeeded()

        XCTAssertFalse(BYOKConfig.isEnabled)
        XCTAssertFalse(BYOKConfig.isReady)
        XCTAssertNil(BYOKConfig.snapshot(store: InMemorySecretStore()))
    }

    private func saveKeys(_ keys: [String]) -> [String: Any?] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, UserDefaults.standard.object(forKey: $0)) })
    }

    private func restoreKeys(_ values: [String: Any?]) {
        for (key, value) in values { restore(value, forKey: key, in: UserDefaults.standard) }
    }

    private func restore(_ value: Any?, forKey key: String, in defaults: UserDefaults) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
