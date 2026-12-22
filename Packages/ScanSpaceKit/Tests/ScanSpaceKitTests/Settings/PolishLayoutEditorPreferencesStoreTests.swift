import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A store that implements only `load` and `save`, so the protocol's default
/// implementations of the editor-preferences calls run.
final class PolishPlainSettingsStore: SettingsStore {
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

@Suite("LayoutEditorPreferences and their store")
struct PolishLayoutEditorPreferencesStoreTests {
    let suiteName = "ScanSpaceKitTests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    static func custom() -> LayoutEditorPreferences {
        LayoutEditorPreferences(
            rotationSnap: .rightAngle,
            snapSettings: LayoutSnapSettings(
                snapsToWalls: false, snapsToItems: true, thresholdMeters: 0.25, showsDimensions: false
            )
        )
    }

    static func decode(_ json: String) throws -> LayoutEditorPreferences {
        try JSONDecoder().decode(LayoutEditorPreferences.self, from: Data(json.utf8))
    }

    // MARK: Value type

    @Test func defaultsAreFineSnappingWithEverythingOn() {
        #expect(LayoutEditorPreferences.default.rotationSnap == .fine)
        #expect(LayoutEditorPreferences.default.snapSettings == .default)
        #expect(LayoutEditorPreferences() == .default)
    }

    @Test func roundTripsThroughJSON() throws {
        let preferences = Self.custom()

        let data = try JSONEncoder().encode(preferences)
        let decoded = try JSONDecoder().decode(LayoutEditorPreferences.self, from: data)

        #expect(decoded == preferences)
    }

    @Test func theSnapIsStoredAsReadableText() throws {
        let data = try JSONEncoder().encode(Self.custom())
        let text = String(decoding: data, as: UTF8.self)

        #expect(text.contains("\"rightAngle\""))
    }

    @Test func anUnknownSnapValueFallsBackToFine() throws {
        let decoded = try Self.decode(#"{"rotationSnap":"seven","snapSettings":{"snapsToWalls":false,"snapsToItems":true,"thresholdMeters":0.2,"showsDimensions":false}}"#)

        #expect(decoded.rotationSnap == .fine)
        #expect(decoded.snapSettings.snapsToWalls == false)
        #expect(decoded.snapSettings.thresholdMeters == 0.2)
    }

    @Test func missingKeysFallBackToTheDefaults() throws {
        #expect(try Self.decode("{}") == .default)

        let onlySnap = try Self.decode(#"{"rotationSnap":"off"}"#)
        #expect(onlySnap.rotationSnap == .off)
        #expect(onlySnap.snapSettings == .default)
    }

    @Test func damagedSnapSettingsFallBackToTheDefaults() throws {
        let decoded = try Self.decode(#"{"rotationSnap":"off","snapSettings":"nope"}"#)

        #expect(decoded.rotationSnap == .off)
        #expect(decoded.snapSettings == .default)
    }

    @Test func anOutOfRangeThresholdIsClampedWhenDecoding() throws {
        let template = #"{"rotationSnap":"fine","snapSettings":{"snapsToWalls":true,"snapsToItems":true,"thresholdMeters":VALUE,"showsDimensions":true}}"#
        let tooBig = try Self.decode(template.replacingOccurrences(of: "VALUE", with: "9"))
        let negative = try Self.decode(template.replacingOccurrences(of: "VALUE", with: "-3"))
        let zero = try Self.decode(template.replacingOccurrences(of: "VALUE", with: "0"))

        let range = LayoutSnapSettings.thresholdRangeMeters
        #expect(tooBig.snapSettings.thresholdMeters == range.upperBound)
        #expect(negative.snapSettings.thresholdMeters == range.lowerBound)
        #expect(zero.snapSettings.thresholdMeters == range.lowerBound)
    }

    @Test func aNonFiniteThresholdIsReplacedByTheDefault() {
        let fallback = LayoutSnapSettings.default.thresholdMeters
        let notANumber = LayoutEditorPreferences(snapSettings: LayoutSnapSettings(thresholdMeters: .nan))
        let infinite = LayoutEditorPreferences(snapSettings: LayoutSnapSettings(thresholdMeters: .infinity))

        #expect(notANumber.normalized().snapSettings.thresholdMeters == fallback)
        #expect(infinite.normalized().snapSettings.thresholdMeters == fallback)
    }

    // MARK: UserDefaultsSettingsStore

    @Test func userDefaultsStoreRoundTripsTheEditorPreferences() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.loadLayoutEditorPreferences() == .default)

        store.saveLayoutEditorPreferences(Self.custom())

        #expect(UserDefaultsSettingsStore(defaults: defaults).loadLayoutEditorPreferences() == Self.custom())
        #expect(store.load().layoutEditor == Self.custom())
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func savingTheWholeSettingsKeepsTheEditorPreferences() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        var settings = AppSettings(graphicsQuality: .nice, layoutEditor: Self.custom())

        store.save(settings)
        settings.lengthUnit = .mm
        store.save(settings)

        #expect(UserDefaultsSettingsStore(defaults: defaults).load() == settings)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func savingThePreferencesChangesOnlyItsOwnKey() {
        let store = UserDefaultsSettingsStore(defaults: defaults)
        store.save(AppSettings(
            claudeModel: "claude-opus-5-5", lengthUnit: .mm, graphicsQuality: .nice, showsPerformanceOverlay: true
        ))
        let keysBefore = Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("settings.") })
        let modelBefore = defaults.string(forKey: UserDefaultsSettingsStore.Keys.claudeModel)
        let unitBefore = defaults.string(forKey: UserDefaultsSettingsStore.Keys.lengthUnit)
        let qualityBefore = defaults.string(forKey: UserDefaultsSettingsStore.Keys.graphicsQuality)
        let overlayBefore = defaults.bool(forKey: UserDefaultsSettingsStore.Keys.showsPerformanceOverlay)
        let validatorBefore = defaults.data(forKey: UserDefaultsSettingsStore.Keys.layoutValidator)

        store.saveLayoutEditorPreferences(Self.custom())

        let keysAfter = Set(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("settings.") })
        #expect(keysAfter.subtracting(keysBefore).isSubset(of: ["settings.layoutEditor"]))
        #expect(UserDefaultsSettingsStore.Keys.layoutEditor == "settings.layoutEditor")
        #expect(defaults.string(forKey: UserDefaultsSettingsStore.Keys.claudeModel) == modelBefore)
        #expect(defaults.string(forKey: UserDefaultsSettingsStore.Keys.lengthUnit) == unitBefore)
        #expect(defaults.string(forKey: UserDefaultsSettingsStore.Keys.graphicsQuality) == qualityBefore)
        #expect(defaults.bool(forKey: UserDefaultsSettingsStore.Keys.showsPerformanceOverlay) == overlayBefore)
        #expect(defaults.data(forKey: UserDefaultsSettingsStore.Keys.layoutValidator) == validatorBefore)
        #expect(defaults.data(forKey: UserDefaultsSettingsStore.Keys.layoutEditor) != nil)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func aDamagedStoredValueGivesTheDefaults() {
        defaults.set(Data("not json".utf8), forKey: UserDefaultsSettingsStore.Keys.layoutEditor)

        #expect(UserDefaultsSettingsStore(defaults: defaults).loadLayoutEditorPreferences() == .default)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func aStoredNonFiniteLiteralGivesTheDefaults() {
        let json = #"{"rotationSnap":"off","snapSettings":{"snapsToWalls":true,"snapsToItems":true,"thresholdMeters":NaN,"showsDimensions":true}}"#
        defaults.set(Data(json.utf8), forKey: UserDefaultsSettingsStore.Keys.layoutEditor)

        let loaded = UserDefaultsSettingsStore(defaults: defaults).loadLayoutEditorPreferences()

        #expect(loaded.snapSettings.thresholdMeters.isFinite)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func aNonFiniteThresholdIsNormalisedBeforeItIsStored() {
        let store = UserDefaultsSettingsStore(defaults: defaults)

        store.saveLayoutEditorPreferences(LayoutEditorPreferences(snapSettings: LayoutSnapSettings(thresholdMeters: .nan)))

        #expect(store.loadLayoutEditorPreferences() == .default)
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Protocol defaults

    @Test func theDefaultImplementationReadsAndWritesThroughLoadAndSave() {
        let store = PolishPlainSettingsStore(AppSettings(lengthUnit: .mm, graphicsQuality: .nice))
        #expect(store.loadLayoutEditorPreferences() == .default)

        store.saveLayoutEditorPreferences(Self.custom())

        #expect(store.saveCount == 1)
        #expect(store.loadLayoutEditorPreferences() == Self.custom())
        #expect(store.load().lengthUnit == .mm)
        #expect(store.load().graphicsQuality == .nice)
    }

    @Test func theDefaultImplementationNormalises() {
        let store = PolishPlainSettingsStore()

        store.saveLayoutEditorPreferences(LayoutEditorPreferences(snapSettings: LayoutSnapSettings(thresholdMeters: 4)))

        #expect(store.loadLayoutEditorPreferences().snapSettings.thresholdMeters == LayoutSnapSettings.thresholdRangeMeters.upperBound)
    }

    @Test func inMemoryStoreKeepsThePreferencesWithTheSettings() {
        let store = InMemorySettingsStore()

        store.saveLayoutEditorPreferences(Self.custom())

        #expect(store.load().layoutEditor == Self.custom())
    }
}
