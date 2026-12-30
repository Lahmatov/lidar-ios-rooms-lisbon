import Foundation
import Testing
@testable import ScanSpace

/// Runs against the real Keychain of the Simulator (tests are hosted in the app).
/// Each test uses its own service name so runs never touch the real app key.
@Suite("KeychainSecretStore", .serialized)
struct KeychainSecretStoreTests {
    let store = KeychainSecretStore(service: "ScanSpaceTests.\(UUID().uuidString)")
    let account = "test-account"

    @Test func missingItemReadsAsNil() throws {
        #expect(try store.readString(account: account) == nil)
    }

    @Test func writeThenRead() throws {
        defer { try? store.deleteItem(account: account) }
        try store.writeString("sk-ant-test-123", account: account)
        #expect(try store.readString(account: account) == "sk-ant-test-123")
    }

    @Test func secondWriteOverwrites() throws {
        defer { try? store.deleteItem(account: account) }
        try store.writeString("first", account: account)
        try store.writeString("second", account: account)
        #expect(try store.readString(account: account) == "second")
    }

    @Test func deleteRemovesItemAndIsIdempotent() throws {
        try store.writeString("value", account: account)
        try store.deleteItem(account: account)
        #expect(try store.readString(account: account) == nil)
        try store.deleteItem(account: account)
    }

    @Test func unicodeRoundTrips() throws {
        defer { try? store.deleteItem(account: account) }
        try store.writeString("ключ-🔑", account: account)
        #expect(try store.readString(account: account) == "ключ-🔑")
    }

    @Test func servicesAreIsolated() throws {
        let other = KeychainSecretStore(service: "ScanSpaceTests.\(UUID().uuidString)")
        defer {
            try? store.deleteItem(account: account)
            try? other.deleteItem(account: account)
        }
        try store.writeString("mine", account: account)
        #expect(try other.readString(account: account) == nil)
    }
}
