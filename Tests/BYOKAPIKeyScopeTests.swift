import Foundation
import XCTest
@testable import GlossPop

/// In-memory secret store so tests never touch the real Keychain.
final class InMemorySecretStore: BYOKSecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String]
    private var _failingWrites: Bool
    private var _failingReads: Bool

    init(_ items: [String: String] = [:], failingWrites: Bool = false, failingReads: Bool = false) {
        self.items = items
        self._failingWrites = failingWrites
        self._failingReads = failingReads
    }

    var snapshot: [String: String] { lock.withLock { items } }

    /// While true, writes and deletes fail and leave the items unchanged.
    var failingWrites: Bool {
        get { lock.withLock { _failingWrites } }
        set { lock.withLock { _failingWrites = newValue } }
    }

    /// While true, every read returns nil, as the Keychain does when an item cannot be read.
    var failingReads: Bool {
        get { lock.withLock { _failingReads } }
        set { lock.withLock { _failingReads = newValue } }
    }

    func get(account: String) -> String? { lock.withLock { _failingReads ? nil : items[account] } }

    func set(_ value: String, account: String) -> Bool {
        lock.withLock {
            guard !_failingWrites else { return false }
            items[account] = value
            return true
        }
    }

    func delete(account: String) -> Bool {
        lock.withLock {
            guard !_failingWrites else { return false }
            items[account] = nil
            return true
        }
    }
}

final class BYOKAPIKeyScopeTests: XCTestCase {
    private let openAI = "https://api.openai.com"
    private let other = "https://api.deepseek.com"

    private func account(_ base: String) -> String {
        BYOKConfig.apiKeyAccount(forIdentity: BYOKConfig.endpointIdentity(base)!)
    }

    func testExpectedBehaviourEndpointIdentityIsLowercasedOrigin() {
        XCTAssertEqual(BYOKConfig.endpointIdentity("https://API.OpenAI.com/v1"), "https://api.openai.com:443")
        XCTAssertEqual(BYOKConfig.endpointIdentity("HTTPS://api.openai.com"), "https://api.openai.com:443")
        XCTAssertEqual(BYOKConfig.endpointIdentity("api.openai.com"), "https://api.openai.com:443")
        XCTAssertEqual(BYOKConfig.endpointIdentity("https://api.openai.com:443"), "https://api.openai.com:443")
        XCTAssertEqual(BYOKConfig.endpointIdentity("http://relay.example.com"), "http://relay.example.com:80")
        XCTAssertEqual(BYOKConfig.endpointIdentity("http://localhost:11434/v1"), "http://localhost:11434")
        XCTAssertEqual(BYOKConfig.endpointIdentity("http://[::1]:8080"), "http://[::1]:8080")
        XCTAssertNotEqual(
            BYOKConfig.endpointIdentity("http://localhost:11434"),
            BYOKConfig.endpointIdentity("http://localhost:1234")
        )
        XCTAssertNil(BYOKConfig.endpointIdentity(""))
        XCTAssertNil(BYOKConfig.endpointIdentity("ftp://example.com"))
    }

    func testExpectedBehaviourSameHostAndPortOverHTTPAndHTTPSAreSeparateEndpoints() {
        let secure = "https://relay.local:8443"
        let plain = "http://relay.local:8443"
        XCTAssertNotEqual(BYOKConfig.endpointIdentity(secure), BYOKConfig.endpointIdentity(plain))

        let store = InMemorySecretStore([account(secure): "sk-secure"])
        XCTAssertEqual(BYOKConfig.apiKey(forEndpoint: plain, store: store), "")

        // Switching the form from https to http must not carry the key across in the field either.
        var field = BYOKKeyField(loadingFor: secure, store: store)
        XCTAssertEqual(field.text, "sk-secure")
        XCTAssertEqual(field.key(for: plain, store: store), "")
        field.rescope(to: plain, store: store)
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(store.snapshot, [account(secure): "sk-secure"])
    }

    func testExpectedBehaviourAPIKeysAreStoredPerEndpoint() {
        let store = InMemorySecretStore()
        let identity = BYOKConfig.endpointIdentity(openAI)!
        XCTAssertTrue(BYOKConfig.setAPIKey("sk-openai", forIdentity: identity, store: store))

        XCTAssertEqual(store.snapshot, ["byok.apiKey@https://api.openai.com:443": "sk-openai"])
        XCTAssertEqual(BYOKConfig.apiKey(forEndpoint: "\(openAI)/v1/chat/completions", store: store), "sk-openai")
        XCTAssertEqual(BYOKConfig.apiKey(forEndpoint: other, store: store), "")
        XCTAssertEqual(BYOKConfig.apiKey(forEndpoint: "http://api.openai.com", store: store), "")
    }

    func testExpectedBehaviourClearingTheKeyDeletesOnlyThatEndpointsItem() {
        let store = InMemorySecretStore([account(openAI): "sk-openai", account(other): "sk-other"])

        XCTAssertTrue(BYOKConfig.setAPIKey("", forIdentity: BYOKConfig.endpointIdentity(openAI)!, store: store))

        XCTAssertEqual(store.snapshot, [account(other): "sk-other"])
    }

    func testExpectedBehaviourFailedKeyWriteIsReported() {
        let store = InMemorySecretStore(failingWrites: true)
        XCTAssertFalse(BYOKConfig.setAPIKey("sk", forIdentity: BYOKConfig.endpointIdentity(openAI)!, store: store))
        XCTAssertFalse(BYOKConfig.setAPIKey("", forIdentity: BYOKConfig.endpointIdentity(openAI)!, store: store))
    }

    func testExpectedBehaviourSnapshotCarriesOnlyTheSavedEndpointsKey() {
        let keys = ["byok.enabled", "byok.baseURL", "byok.model", "byok.apiFormat", "byok.apiPath"]
        let saved = saveDefaults(keys)
        defer { restoreDefaults(saved) }
        BYOKConfig.isEnabled = true
        BYOKConfig.baseURL = other
        BYOKConfig.model = "deepseek-chat"
        BYOKConfig.apiFormat = .openAI
        BYOKConfig.apiPath = "/v1/chat/completions"
        let store = InMemorySecretStore([account(openAI): "sk-openai"])

        XCTAssertEqual(BYOKConfig.snapshot(store: store)?.apiKey, "")

        _ = store.set("sk-other", account: account(other))
        XCTAssertEqual(BYOKConfig.snapshot(store: store)?.apiKey, "sk-other")
    }

    // MARK: - Settings key field

    func testExpectedBehaviourSwitchingEndpointReplacesTheFieldWithTheNewEndpointsKey() {
        let store = InMemorySecretStore([account(other): "sk-other"])
        var field = typed(openAI, "sk-openai-typed")

        XCTAssertTrue(field.rescope(to: other, store: store))

        XCTAssertEqual(field.text, "sk-other")
        XCTAssertEqual(field.endpoint, BYOKConfig.endpointIdentity(other))
        // The text typed for the previous endpoint is kept there, never under the new one.
        XCTAssertEqual(store.snapshot, [account(openAI): "sk-openai-typed", account(other): "sk-other"])
    }

    func testExpectedBehaviourSwitchingToAnEndpointWithoutAKeyEmptiesTheField() {
        let store = InMemorySecretStore()
        var field = typed(openAI, "sk-openai")

        field.rescope(to: "https://relay.example.com", store: store)

        XCTAssertEqual(field.text, "")
        XCTAssertNil(store.get(account: account("https://relay.example.com")))
        XCTAssertEqual(field.key(for: "https://relay.example.com", store: store), "")
    }

    func testExpectedBehaviourKeyForAnUncommittedEndpointIsNeverTheFieldOfAnotherEndpoint() {
        // The form's endpoint changed but the field has not been rescoped yet (e.g. a button pressed
        // before onChange ran): the request must use the contacted endpoint's own stored key.
        let store = InMemorySecretStore([account(other): "sk-other"])
        let field = typed(openAI, "sk-openai")

        XCTAssertEqual(field.key(for: other, store: store), "sk-other")
        XCTAssertEqual(field.key(for: "https://relay.example.com", store: store), "")
        XCTAssertEqual(field.key(for: "\(openAI)/v1", store: store), "sk-openai")
        XCTAssertEqual(field.key(for: "", store: store), "")
    }

    func testExpectedBehaviourUncommittedFieldTextIsUsedForItsOwnEndpoint() {
        let store = InMemorySecretStore([account(openAI): "sk-old"])
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        XCTAssertEqual(field.text, "sk-old")

        field.text = "  sk-new  "

        XCTAssertEqual(field.key(for: openAI, store: store), "sk-new")
        XCTAssertTrue(field.rescope(to: "\(openAI)/v1/chat/completions", store: store))   // same endpoint
        XCTAssertEqual(field.text, "  sk-new  ")
        XCTAssertEqual(store.get(account: account(openAI)), "sk-old")
        XCTAssertTrue(field.persist(store: store))
        XCTAssertEqual(store.get(account: account(openAI)), "sk-new")
    }

    func testExpectedBehaviourClearingTheFieldDeletesThatEndpointsKey() {
        let store = InMemorySecretStore([account(openAI): "sk-openai", account(other): "sk-other"])
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        field.text = ""

        XCTAssertTrue(field.persist(store: store))

        XCTAssertEqual(store.snapshot, [account(other): "sk-other"])
    }

    func testExpectedBehaviourFieldWithoutAValidEndpointStoresNothing() {
        let store = InMemorySecretStore()
        var field = typed("", "sk-typed")

        XCTAssertTrue(field.persist(store: store))
        XCTAssertEqual(store.snapshot, [:])

        field.rescope(to: openAI, store: store)
        XCTAssertEqual(field.text, "")
        XCTAssertEqual(store.snapshot, [:])
    }

    func testExpectedBehaviourRescopeReportsAFailedSaveButStillDropsTheText() {
        let store = InMemorySecretStore(failingWrites: true)
        var field = typed(openAI, "sk-openai")

        XCTAssertFalse(field.rescope(to: other, store: store))

        XCTAssertEqual(field.text, "")
        XCTAssertEqual(field.endpoint, BYOKConfig.endpointIdentity(other))
    }

    func testExpectedBehaviourUneditedFieldAfterAFailedReadNeverDeletesTheStoredKey() {
        let store = InMemorySecretStore([account(openAI): "sk-stored"], failingReads: true)
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        XCTAssertEqual(field.text, "")
        store.failingReads = false

        // Every later commit (focus change, window close) with the untouched field.
        XCTAssertTrue(field.persist(store: store))
        XCTAssertTrue(field.persist(store: store))

        XCTAssertEqual(store.snapshot, [account(openAI): "sk-stored"])
    }

    func testExpectedBehaviourEditAfterAFailedReadIsWritten() {
        let store = InMemorySecretStore([account(openAI): "sk-stored"], failingReads: true)
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        store.failingReads = false

        field.text = "sk-new"
        XCTAssertTrue(field.persist(store: store))

        XCTAssertEqual(store.snapshot, [account(openAI): "sk-new"])
        XCTAssertFalse(field.isEdited)
    }

    func testExpectedBehaviourFieldClearedByTheUserDeletesTheKeyEvenAfterAFailedRead() {
        let store = InMemorySecretStore([account(openAI): "sk-stored"], failingReads: true)
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        store.failingReads = false

        field.text = "sk-draft"
        field.text = ""
        XCTAssertTrue(field.persist(store: store))   // back to the loaded (empty) text: unedited
        XCTAssertEqual(store.snapshot, [account(openAI): "sk-stored"])

        field.text = "sk-new"
        XCTAssertTrue(field.persist(store: store))
        field.text = ""
        XCTAssertTrue(field.persist(store: store))   // edited to empty relative to the saved value
        XCTAssertEqual(store.snapshot, [:])
    }

    func testExpectedBehaviourSavedValueBecomesTheNewBaseline() {
        let store = InMemorySecretStore([account(openAI): "sk-old"])
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        field.text = "sk-new"
        XCTAssertTrue(field.persist(store: store))

        // A later external change is not overwritten by an unedited field.
        _ = store.set("placeholder-key-elsewhere", account: account(openAI))
        XCTAssertTrue(field.persist(store: store))
        XCTAssertEqual(store.get(account: account(openAI)), "placeholder-key-elsewhere")
    }

    func testExpectedBehaviourFailedSaveKeepsTheEditPending() {
        let store = InMemorySecretStore([account(openAI): "sk-old"])
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        field.text = "sk-new"
        store.failingWrites = true
        XCTAssertFalse(field.persist(store: store))
        XCTAssertTrue(field.isEdited)

        store.failingWrites = false
        XCTAssertTrue(field.persist(store: store))
        XCTAssertEqual(store.get(account: account(openAI)), "sk-new")
    }

    func testExpectedBehaviourRescopeLoadsAFreshBaselineAndKeepsUneditedKeys() {
        let store = InMemorySecretStore(
            [account(openAI): "sk-openai", account(other): "sk-other"],
            failingReads: true
        )
        var field = BYOKKeyField(loadingFor: openAI, store: store)
        XCTAssertEqual(field.text, "")

        // Read still failing when rescoping: neither endpoint's key is touched.
        XCTAssertTrue(field.rescope(to: other, store: store))
        XCTAssertEqual(field.text, "")
        XCTAssertTrue(field.persist(store: store))
        XCTAssertEqual(store.snapshot, [account(openAI): "sk-openai", account(other): "sk-other"])

        // Read recovered: rescoping back loads the real key as the new baseline.
        store.failingReads = false
        XCTAssertTrue(field.rescope(to: openAI, store: store))
        XCTAssertEqual(field.text, "sk-openai")
        XCTAssertFalse(field.isEdited)

        // An edit, then a rescope, writes it under its own endpoint; clearing on return deletes it.
        field.text = "sk-openai-2"
        XCTAssertTrue(field.rescope(to: other, store: store))
        XCTAssertEqual(field.text, "sk-other")
        XCTAssertTrue(field.rescope(to: openAI, store: store))
        XCTAssertEqual(field.text, "sk-openai-2")
        field.text = ""
        XCTAssertTrue(field.rescope(to: other, store: store))
        XCTAssertEqual(store.snapshot, [account(other): "sk-other"])
    }

    // MARK: - Helpers

    /// A field for `base` whose read found no key and into which the user then typed `text`.
    private func typed(_ base: String, _ text: String) -> BYOKKeyField {
        var field = BYOKKeyField(endpoint: base, loaded: "")
        field.text = text
        return field
    }

    private func saveDefaults(_ keys: [String]) -> [String: Any?] {
        Dictionary(uniqueKeysWithValues: keys.map { ($0, UserDefaults.standard.object(forKey: $0)) })
    }

    private func restoreDefaults(_ values: [String: Any?]) {
        for (key, value) in values {
            if let value { UserDefaults.standard.set(value, forKey: key) } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }
}
