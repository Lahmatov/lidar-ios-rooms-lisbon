import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("AI consent in the settings stores")
struct AIConsentSettingsStoreTests {
    let suiteName = "ScanSpaceKitTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    private let grantedDate = Date(timeIntervalSinceReferenceDate: 800_000_000)

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    @Test("a fresh store has not asked")
    func fresh() {
        let store = UserDefaultsSettingsStore(defaults: defaults)

        #expect(store.loadAIDataSharingConsent() == .notAsked)
    }

    @Test("granted and declined survive a new store instance", arguments: [true, false])
    func roundTrip(granted: Bool) {
        let consent: AIDataSharingConsent = granted ? .grant(at: grantedDate) : .declined
        UserDefaultsSettingsStore(defaults: defaults).saveAIDataSharingConsent(consent)

        let loaded = UserDefaultsSettingsStore(defaults: defaults).loadAIDataSharingConsent()

        #expect(loaded == consent)
    }

    @Test("saving settings leaves a granted consent untouched")
    func settingsDoNotTouchConsent() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.saveAIDataSharingConsent(.grant(at: grantedDate))

        store.save(AppSettings(claudeModel: "claude-other", lengthUnit: .mm))

        #expect(store.loadAIDataSharingConsent() == .grant(at: grantedDate))
    }

    @Test("saving a consent leaves the settings unchanged")
    func consentDoesNotTouchSettings() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(claudeModel: "claude-other", lengthUnit: .mm))
        let before = store.load()

        store.saveAIDataSharingConsent(.declined)

        #expect(store.load() == before)
    }

    @Test("unreadable data under the key loads as notAsked")
    func garbage() {
        defaults.set(Data("not json at all".utf8), forKey: "settings.aiDataSharingConsent")
        let store = UserDefaultsSettingsStore(defaults: defaults)

        #expect(store.loadAIDataSharingConsent() == .notAsked)
    }

    @Test("the in-memory store honours its init argument and save(_:) does not change it")
    func inMemory() {
        let granted = AIDataSharingConsent.grant(at: grantedDate)
        let store = InMemorySettingsStore(aiDataSharingConsent: granted)

        store.save(AppSettings(claudeModel: "claude-other"))

        #expect(store.loadAIDataSharingConsent() == granted)
        #expect(InMemorySettingsStore().loadAIDataSharingConsent() == .notAsked)
    }

    @Test("the in-memory store keeps a saved consent")
    func inMemorySave() {
        let store = InMemorySettingsStore()

        store.saveAIDataSharingConsent(.declined)

        #expect(store.loadAIDataSharingConsent() == .declined)
    }
}
