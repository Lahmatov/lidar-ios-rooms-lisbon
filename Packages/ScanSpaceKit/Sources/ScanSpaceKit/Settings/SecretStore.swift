import Foundation

/// Keys of secrets the app stores. Raw values are the Keychain account names.
public enum SecretKey: String, CaseIterable, Sendable {
    case claudeAPIKey = "claude.api-key"
}

public enum SecretStoreError: Error, Equatable, Sendable, LocalizedError {
    /// A Security framework (`OSStatus`) failure.
    case unexpectedStatus(Int32)
    case invalidData

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status): "Keychain error (status \(status))."
        case .invalidData: "The stored secret could not be decoded."
        }
    }
}

/// Storage for secrets such as the Claude API key.
///
/// Production uses the Keychain (`KeychainSecretStore` in the app target). Secrets
/// must never go to UserDefaults, files, logs or source control.
public protocol SecretStore: Sendable {
    func string(for key: SecretKey) throws -> String?
    func setString(_ value: String, for key: SecretKey) throws
    func removeValue(for key: SecretKey) throws
}
