import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A settings store that counts how often it is written.
final class PerfCountingSettingsStore: SettingsStore {
    private struct State {
        var settings: AppSettings
        var saveCount = 0
        var consent = AIDataSharingConsent.notAsked
    }

    private let state: Mutex<State>

    init(_ settings: AppSettings = .default) {
        state = Mutex(State(settings: settings))
    }

    var saveCount: Int { state.withLock { $0.saveCount } }

    func load() -> AppSettings { state.withLock { $0.settings } }

    func save(_ settings: AppSettings) {
        state.withLock { state in
            state.settings = settings
            state.saveCount += 1
        }
    }

    // The consent is stored apart from the settings (Phase 7.2) and is not a "save".
    func loadAIDataSharingConsent() -> AIDataSharingConsent { state.withLock { $0.consent } }

    func saveAIDataSharingConsent(_ consent: AIDataSharingConsent) {
        state.withLock { $0.consent = consent }
    }
}

@MainActor
@Suite("SettingsViewModel, Phase 7")
struct PerfSettingsViewModelTests {
    let secrets = InMemorySecretStore()
    let key = "sk-ant-api03-ABCDEFGHIJKLMNOPQRSTUVWXYZ-1234"

    @Test func startsWithTheStoredValues() {
        let store = PerfCountingSettingsStore(AppSettings(graphicsQuality: .nice, showsPerformanceOverlay: true))
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)
        #expect(vm.graphicsQuality == .nice)
        #expect(vm.showsPerformanceOverlay)
        #expect(store.saveCount == 0)
    }

    @Test func graphicsQualityIsSavedAtOnce() {
        let store = PerfCountingSettingsStore()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)
        #expect(vm.graphicsQuality == .fast)

        vm.graphicsQuality = .nice

        #expect(vm.graphicsQuality == .nice)
        #expect(vm.settings.graphicsQuality == .nice)
        #expect(store.load().graphicsQuality == .nice)
        #expect(store.saveCount == 1)
    }

    @Test func graphicsQualityDoesNotWriteWhenUnchanged() {
        let store = PerfCountingSettingsStore()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)
        vm.graphicsQuality = .fast
        #expect(store.saveCount == 0)
        vm.graphicsQuality = .nice
        vm.graphicsQuality = .nice
        #expect(store.saveCount == 1)
    }

    @Test func overlayIsSavedAtOnceAndNotWrittenWhenUnchanged() {
        let store = PerfCountingSettingsStore()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)
        #expect(!vm.showsPerformanceOverlay)

        vm.showsPerformanceOverlay = false
        #expect(store.saveCount == 0)

        vm.showsPerformanceOverlay = true
        vm.showsPerformanceOverlay = true
        #expect(vm.settings.showsPerformanceOverlay)
        #expect(store.load().showsPerformanceOverlay)
        #expect(store.saveCount == 1)
    }

    @Test func changingOneSettingKeepsTheOthers() {
        let store = PerfCountingSettingsStore()
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)
        vm.graphicsQuality = .nice
        vm.showsPerformanceOverlay = true
        vm.lengthUnit = .mm
        let saved = store.load()
        #expect(saved.graphicsQuality == .nice)
        #expect(saved.showsPerformanceOverlay)
        #expect(saved.lengthUnit == .mm)
    }

    @Test func skippingTheKeyStateLeavesTheMaskEmptyUntilLoaded() async throws {
        try secrets.setString(key, for: .claudeAPIKey)
        let vm = SettingsViewModel(secrets: secrets, settingsStore: PerfCountingSettingsStore(), loadsKeyState: false)
        #expect(vm.maskedAPIKey == nil)
        #expect(!vm.hasAPIKey)

        await vm.loadKeyState()

        #expect(vm.maskedAPIKey == SettingsViewModel.mask(key))
        #expect(vm.hasAPIKey)
        #expect(vm.maskedAPIKey != key)
        #expect(vm.status == .none)
    }

    @Test func loadingTheKeyStateWithoutAKeyGivesNil() async {
        let vm = SettingsViewModel(secrets: secrets, settingsStore: PerfCountingSettingsStore(), loadsKeyState: false)
        await vm.loadKeyState()
        #expect(vm.maskedAPIKey == nil)
        #expect(vm.status == .none)
    }

    @Test func aKeychainFailureShowsAnErrorAndNoMask() async throws {
        try secrets.setString(key, for: .claudeAPIKey)
        let vm = SettingsViewModel(secrets: secrets, settingsStore: PerfCountingSettingsStore(), loadsKeyState: false)
        secrets.simulateFailure(.unexpectedStatus(-25300))

        await vm.loadKeyState()

        #expect(vm.maskedAPIKey == nil)
        if case .error = vm.status {} else { Issue.record("expected an error status, got \(vm.status)") }
    }

    @Test func defaultInitStillReadsTheKeyAtOnce() throws {
        try secrets.setString(key, for: .claudeAPIKey)
        let vm = SettingsViewModel(secrets: secrets, settingsStore: PerfCountingSettingsStore())
        #expect(vm.maskedAPIKey == SettingsViewModel.mask(key))
    }

    @Test func maskIsUsableFromAnyIsolation() async {
        let masked = await Task.detached { SettingsViewModel.mask("sk-ant-api03-ABCDEFGHIJKLMNOPQRSTUVWXYZ-1234") }.value
        #expect(masked == "sk-ant-…1234")
        #expect(SettingsViewModel.mask("short") == "••••••••")
    }

    @Test func theAPIKeyNeverReachesUserDefaults() throws {
        let suiteName = "ScanSpaceKitTests.Perf.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsSettingsStore(defaults: defaults)
        let vm = SettingsViewModel(secrets: secrets, settingsStore: store)

        vm.apiKeyInput = key
        vm.saveAPIKey()
        vm.graphicsQuality = .nice
        vm.showsPerformanceOverlay = true
        vm.modelNameInput = "claude-opus-5-5"

        #expect(try secrets.string(for: .claudeAPIKey) == key)
        let stored = defaults.persistentDomain(forName: suiteName) ?? [:]
        #expect(stored[UserDefaultsSettingsStore.Keys.graphicsQuality] as? String == "nice")
        for (name, value) in stored {
            #expect(!"\(value)".contains("sk-ant"), "\(name) holds a key")
            #expect(!"\(value)".contains(key), "\(name) holds the key")
        }
        #expect(!"\(vm.settings)".contains("sk-ant"))
    }
}
