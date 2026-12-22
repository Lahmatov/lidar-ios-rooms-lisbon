import Foundation
import Security
import ScanSpaceKit

/// `SecretStore` backed by the iOS Keychain (generic passwords).
///
/// - Items use `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: they are not
///   synced to iCloud Keychain and are not included in device-to-device migration.
/// - No keychain access group / entitlement is needed, so this works with a free
///   personal Apple ID team.
final class KeychainSecretStore: SecretStore {
    static let defaultService = "ScanSpace"

    /// Keychain service; tests pass a unique value to stay isolated.
    let service: String

    init(service: String = KeychainSecretStore.defaultService) {
        self.service = service
    }

    // MARK: SecretStore

    func string(for key: SecretKey) throws -> String? {
        try readString(account: key.rawValue)
    }

    func setString(_ value: String, for key: SecretKey) throws {
        try writeString(value, account: key.rawValue)
    }

    func removeValue(for key: SecretKey) throws {
        try deleteItem(account: key.rawValue)
    }

    // MARK: Account-based API (used directly by tests)

    func readString(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
                throw SecretStoreError.invalidData
            }
            return string
        case errSecItemNotFound:
            return nil
        default:
            throw SecretStoreError.unexpectedStatus(status)
        }
    }

    func writeString(_ value: String, account: String) throws {
        let data = Data(value.utf8)
        let query = baseQuery(account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            let addQuery = query.merging(attributes) { _, new in new }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw SecretStoreError.unexpectedStatus(addStatus) }
        default:
            throw SecretStoreError.unexpectedStatus(updateStatus)
        }
    }

    func deleteItem(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.unexpectedStatus(status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}
