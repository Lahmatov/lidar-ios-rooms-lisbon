import Foundation
import Synchronization

/// Non-persistent `SecretStore` for unit tests, SwiftUI previews and the Simulator fallback.
public final class InMemorySecretStore: SecretStore {
    private let values: Mutex<[SecretKey: String]>
    /// When set, every operation throws this error (to test error handling).
    private let failure: Mutex<SecretStoreError?>

    public init(values: [SecretKey: String] = [:]) {
        self.values = Mutex(values)
        self.failure = Mutex(nil)
    }

    public func simulateFailure(_ error: SecretStoreError?) {
        failure.withLock { $0 = error }
    }

    public func string(for key: SecretKey) throws -> String? {
        try throwIfFailing()
        return values.withLock { $0[key] }
    }

    public func setString(_ value: String, for key: SecretKey) throws {
        try throwIfFailing()
        values.withLock { $0[key] = value }
    }

    public func removeValue(for key: SecretKey) throws {
        try throwIfFailing()
        _ = values.withLock { $0.removeValue(forKey: key) }
    }

    private func throwIfFailing() throws {
        if let error = failure.withLock({ $0 }) { throw error }
    }
}
