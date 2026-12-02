import Foundation

/// The Settings API-key field, bound to the one endpoint its text was entered for. The text is never
/// stored under, shown for, or sent to a different endpoint: when the form's endpoint changes, the text is
/// first saved under the endpoint it belongs to and then replaced by the new endpoint's stored key.
///
/// The field writes only what the user changed. It remembers the text it loaded for its endpoint, and an
/// unedited field never writes: a Keychain read that failed (and so showed an empty field) must not turn
/// into a deletion of the stored key on the next commit.
struct BYOKKeyField: Equatable {
    /// `BYOKConfig.endpointIdentity` of the endpoint `text` belongs to; nil while the endpoint is invalid.
    private(set) var endpoint: String?
    var text: String
    /// The trimmed text last loaded from, or saved to, the store for `endpoint`.
    private(set) var baseline: String

    /// A field for `base` showing `loaded`, the value read from the store for that endpoint.
    init(endpoint base: String, loaded: String) {
        self.endpoint = BYOKConfig.endpointIdentity(base)
        self.text = loaded
        self.baseline = loaded.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Loads the stored key of `base` into a new field.
    init(loadingFor base: String, store: any BYOKSecretStore = KeychainSecretStore()) {
        self.init(endpoint: base, loaded: BYOKConfig.apiKey(forEndpoint: base, store: store))
    }

    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// True when the user changed the text relative to what was loaded or last saved.
    var isEdited: Bool { trimmedText != baseline }

    /// Rebinds the field to `base` if its endpoint identity differs. Returns false if saving the text under
    /// the previous endpoint failed; the field is rebound either way, so the text never moves across.
    @discardableResult
    mutating func rescope(to base: String, store: any BYOKSecretStore = KeychainSecretStore()) -> Bool {
        let identity = BYOKConfig.endpointIdentity(base)
        guard identity != endpoint else { return true }
        let saved = persist(store: store)
        endpoint = identity
        text = identity.map { BYOKConfig.apiKey(forIdentity: $0, store: store) } ?? ""
        baseline = trimmedText
        return saved
    }

    /// Saves an edited text under its own endpoint; an edited-to-empty field deletes that endpoint's key.
    /// Returns false if the write failed. Nothing is written while the text is unedited or the endpoint
    /// is invalid.
    @discardableResult
    mutating func persist(store: any BYOKSecretStore = KeychainSecretStore()) -> Bool {
        guard let endpoint, isEdited else { return true }
        let key = trimmedText
        guard BYOKConfig.setAPIKey(key, forIdentity: endpoint, store: store) else { return false }
        baseline = key
        return true
    }

    /// The key to send to `base`: the field's text only when it belongs to that exact endpoint, otherwise
    /// the key stored for `base`.
    func key(for base: String, store: any BYOKSecretStore = KeychainSecretStore()) -> String {
        guard let identity = BYOKConfig.endpointIdentity(base) else { return "" }
        return identity == endpoint ? trimmedText : BYOKConfig.apiKey(forIdentity: identity, store: store)
    }
}
