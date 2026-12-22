import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("UserDefaultsSettingsStore, Phase 7 keys")
struct PerfSettingsStoreTests {
    let suiteName = "ScanSpaceKitTests.Perf.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    @Test func defaultsAreFastAndNoOverlay() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()
        #expect(loaded.graphicsQuality == .fast)
        #expect(!loaded.showsPerformanceOverlay)
        #expect(AppSettings.default.graphicsQuality == .fast)
        #expect(!AppSettings.default.showsPerformanceOverlay)
    }

    @Test func roundTripsGraphicsQualityAndOverlay() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(graphicsQuality: .nice, showsPerformanceOverlay: true))

        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()
        #expect(loaded.graphicsQuality == .nice)
        #expect(loaded.showsPerformanceOverlay)
        #expect(defaults.string(forKey: UserDefaultsSettingsStore.Keys.graphicsQuality) == "nice")
        #expect(defaults.bool(forKey: UserDefaultsSettingsStore.Keys.showsPerformanceOverlay))
    }

    @Test func switchingBackWorks() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(graphicsQuality: .nice, showsPerformanceOverlay: true))
        store.save(AppSettings(graphicsQuality: .fast, showsPerformanceOverlay: false))
        #expect(store.load().graphicsQuality == .fast)
        #expect(!store.load().showsPerformanceOverlay)
    }

    @Test func unknownStoredQualityFallsBackToFast() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        for stored in ["ultra", "", "NICE", "Fast "] {
            defaults.set(stored, forKey: UserDefaultsSettingsStore.Keys.graphicsQuality)
            #expect(UserDefaultsSettingsStore(defaults: defaults).load().graphicsQuality == .fast, "\"\(stored)\"")
        }
        // A value of the wrong type is ignored too.
        defaults.set(42, forKey: UserDefaultsSettingsStore.Keys.graphicsQuality)
        #expect(UserDefaultsSettingsStore(defaults: defaults).load().graphicsQuality == .fast)
    }

    @Test func oldDefaultsWithoutTheNewKeysLoadAsFastAndFalse() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("claude-opus-5-5", forKey: UserDefaultsSettingsStore.Keys.claudeModel)
        defaults.set("mm", forKey: UserDefaultsSettingsStore.Keys.lengthUnit)

        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()
        #expect(loaded.claudeModel == "claude-opus-5-5")
        #expect(loaded.lengthUnit == .mm)
        #expect(loaded.graphicsQuality == .fast)
        #expect(!loaded.showsPerformanceOverlay)
    }

    @Test func newKeysDoNotDisturbTheOtherSettings() {
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(claudeModel: "claude-haiku-5-5", lengthUnit: .mm, graphicsQuality: .nice))
        let loaded = store.load()
        #expect(loaded.claudeModel == "claude-haiku-5-5")
        #expect(loaded.lengthUnit == .mm)
        #expect(loaded.layoutValidator == LayoutValidatorSettings.default.normalized())
    }

    @Test func keyNamesAreStable() {
        #expect(UserDefaultsSettingsStore.Keys.graphicsQuality == "settings.graphicsQuality")
        #expect(UserDefaultsSettingsStore.Keys.showsPerformanceOverlay == "settings.showsPerformanceOverlay")
    }
}
