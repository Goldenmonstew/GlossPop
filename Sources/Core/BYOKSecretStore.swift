import Foundation

/// Storage for BYOK secrets, keyed by account name. Production uses the Keychain; tests inject an
/// in-memory store so they never read or write the user's real Keychain items.
protocol BYOKSecretStore: Sendable {
    func get(account: String) -> String?
    /// Returns false if the write failed (the previous value, if any, is kept).
    func set(_ value: String, account: String) -> Bool
    /// True if the item is gone afterwards (deleted, or it never existed).
    func delete(account: String) -> Bool
}

struct KeychainSecretStore: BYOKSecretStore {
    func get(account: String) -> String? { Keychain.get(account: account) }
    func set(_ value: String, account: String) -> Bool { Keychain.set(value, account: account) }
    func delete(account: String) -> Bool { Keychain.delete(account: account) }
}
