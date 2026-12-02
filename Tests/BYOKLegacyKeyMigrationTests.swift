import Foundation
import XCTest
@testable import GlossPop

final class BYOKLegacyKeyMigrationTests: XCTestCase {
    private let endpointA = "https://api.openai.com"
    private let endpointB = "https://relay.example.com"
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "BYOKLegacyKeyMigrationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func account(_ base: String) -> String {
        BYOKConfig.apiKeyAccount(forIdentity: BYOKConfig.endpointIdentity(base)!)
    }

    private func saveEndpoint(_ base: String) {
        defaults.set(base, forKey: "byok.baseURL")
    }

    private func migrate(_ store: InMemorySecretStore) {
        BYOKConfig.migrateLegacyAPIKeyIfNeeded(store: store, defaults: defaults)
    }

    func testExpectedBehaviourLegacyKeyMigratesToTheSavedEndpointAndIsDeleted() {
        saveEndpoint(endpointA)
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"])

        migrate(store)

        XCTAssertEqual(store.snapshot, [account(endpointA): "sk-legacy"])
        XCTAssertEqual(
            defaults.string(forKey: BYOKConfig.legacyKeyOwnerKey),
            BYOKConfig.endpointIdentity(endpointA)
        )
        migrate(store)   // idempotent
        XCTAssertEqual(store.snapshot, [account(endpointA): "sk-legacy"])
    }

    func testExpectedBehaviourLegacyKeyMigrationNeverOverwritesAScopedKey() {
        saveEndpoint(endpointA)
        let store = InMemorySecretStore([
            BYOKConfig.legacyKeyAccount: "sk-legacy",
            account(endpointA): "sk-scoped",
        ])

        migrate(store)

        XCTAssertEqual(store.snapshot, [account(endpointA): "sk-scoped"])
    }

    func testExpectedBehaviourLegacyKeyWithoutAValidEndpointIsDeletedWithoutBeingScoped() {
        saveEndpoint("")
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"])

        migrate(store)

        XCTAssertEqual(store.snapshot, [:])
        XCTAssertEqual(defaults.string(forKey: BYOKConfig.legacyKeyOwnerKey), BYOKConfig.legacyKeyOwnerNone)
    }

    func testExpectedBehaviourLegacyKeyWithoutAnOwnerIsNeverScopedToALaterEndpoint() {
        saveEndpoint("")
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"], failingReads: true)
        migrate(store)
        XCTAssertEqual(store.snapshot, [BYOKConfig.legacyKeyAccount: "sk-legacy"])

        saveEndpoint(endpointB)
        store.failingReads = false
        migrate(store)

        XCTAssertEqual(store.snapshot, [:])
    }

    func testExpectedBehaviourLegacyKeyIsKeptWhenTheScopedWriteFails() {
        saveEndpoint(endpointA)
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"], failingWrites: true)

        migrate(store)

        XCTAssertEqual(store.snapshot, [BYOKConfig.legacyKeyAccount: "sk-legacy"])
    }

    func testExpectedBehaviourLegacyKeyStaysWithItsEndpointAfterAFailedWriteAndAnEndpointChange() {
        saveEndpoint(endpointA)
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"], failingWrites: true)
        migrate(store)

        saveEndpoint(endpointB)
        store.failingWrites = false
        migrate(store)

        XCTAssertNil(store.get(account: account(endpointB)))
        XCTAssertEqual(store.snapshot, [account(endpointA): "sk-legacy"])
    }

    func testExpectedBehaviourLegacyKeyStaysWithItsEndpointAfterAnUnreadableLaunchAndAnEndpointChange() {
        saveEndpoint(endpointA)
        let store = InMemorySecretStore([BYOKConfig.legacyKeyAccount: "sk-legacy"], failingReads: true)
        migrate(store)
        XCTAssertEqual(store.snapshot, [BYOKConfig.legacyKeyAccount: "sk-legacy"])

        saveEndpoint(endpointB)
        store.failingReads = false
        migrate(store)

        XCTAssertNil(store.get(account: account(endpointB)))
        XCTAssertEqual(store.snapshot, [account(endpointA): "sk-legacy"])
    }

    func testExpectedBehaviourLegacyKeyOwnerIsRecordedOnceAndNeverChanges() {
        saveEndpoint(endpointA)
        XCTAssertEqual(BYOKConfig.legacyKeyOwner(defaults: defaults), BYOKConfig.endpointIdentity(endpointA))

        saveEndpoint(endpointB)
        XCTAssertEqual(BYOKConfig.legacyKeyOwner(defaults: defaults), BYOKConfig.endpointIdentity(endpointA))
    }
}
