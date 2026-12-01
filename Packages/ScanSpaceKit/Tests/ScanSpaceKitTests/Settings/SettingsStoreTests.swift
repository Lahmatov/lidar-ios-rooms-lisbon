import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("UserDefaultsSettingsStore")
struct UserDefaultsSettingsStoreTests {
    let suiteName = "ScanSpaceKitTests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    @Test func returnsDefaultsWhenNothingStored() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.load() == AppSettings(claudeModel: "claude-sonnet-5-5", lengthUnit: .cm))
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func roundTripsSettings() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(claudeModel: "claude-opus-5-5", lengthUnit: .mm))
        #expect(UserDefaultsSettingsStore(defaults: defaults).load() == AppSettings(claudeModel: "claude-opus-5-5", lengthUnit: .mm))
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func blankOrUnknownStoredValuesFallBackToDefaults() {
        defaults.set("   ", forKey: UserDefaultsSettingsStore.Keys.claudeModel)
        defaults.set("furlong", forKey: UserDefaultsSettingsStore.Keys.lengthUnit)
        #expect(UserDefaultsSettingsStore(defaults: defaults).load() == .default)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func savingTrimsModelName() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(claudeModel: "  claude-haiku-5-5\n", lengthUnit: .cm))
        #expect(defaults.string(forKey: UserDefaultsSettingsStore.Keys.claudeModel) == "claude-haiku-5-5")
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@Suite("AppSettings")
struct AppSettingsTests {
    @Test func defaultModelIsSonnet() {
        #expect(AppSettings.default.claudeModel == "claude-sonnet-5-5")
        #expect(AppSettings.default.lengthUnit == .cm)
    }

    @Test(arguments: [
        ("claude-opus-5-5", "claude-opus-5-5"),
        ("  claude-opus-5-5  ", "claude-opus-5-5"),
        ("", "claude-sonnet-5-5"),
        (" \n ", "claude-sonnet-5-5"),
    ])
    func normalizesModel(input: String, expected: String) {
        #expect(AppSettings.normalizedModel(input) == expected)
    }
}

@Suite("InMemorySecretStore")
struct InMemorySecretStoreTests {
    @Test func storesReadsAndRemoves() throws {
        let store = InMemorySecretStore()
        #expect(try store.string(for: .claudeAPIKey) == nil)
        try store.setString("secret", for: .claudeAPIKey)
        #expect(try store.string(for: .claudeAPIKey) == "secret")
        try store.setString("other", for: .claudeAPIKey)
        #expect(try store.string(for: .claudeAPIKey) == "other")
        try store.removeValue(for: .claudeAPIKey)
        #expect(try store.string(for: .claudeAPIKey) == nil)
    }

    @Test func removingMissingValueIsNotAnError() throws {
        try InMemorySecretStore().removeValue(for: .claudeAPIKey)
    }

    @Test func simulatedFailureIsThrown() {
        let store = InMemorySecretStore()
        store.simulateFailure(.unexpectedStatus(-25308))
        #expect(throws: SecretStoreError.unexpectedStatus(-25308)) {
            try store.string(for: .claudeAPIKey)
        }
    }
}
