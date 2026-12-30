import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7.1: the editor remembers `snap` and `snapSettings` in the settings store.
@MainActor
@Suite("LayoutEditorViewModel remembered snapping")
struct PolishLayoutEditorPreferencesTests {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let secrets = InMemorySecretStore()

    static func customPreferences() -> LayoutEditorPreferences {
        LayoutEditorPreferences(
            rotationSnap: .rightAngle,
            snapSettings: LayoutSnapSettings(
                snapsToWalls: false, snapsToItems: true, thresholdMeters: 0.25, showsDimensions: false
            )
        )
    }

    func makeEditor(settingsStore: (any SettingsStore)?) -> LayoutEditorViewModel {
        LayoutEditorViewModel(
            scan: scan,
            plan: LayoutUITestSupport.twoRoomPlan(),
            store: FakeScanStore(scans: [scan]),
            furniture: FurnitureTestSupport.services(),
            locale: LayoutUITestSupport.posix,
            lengthUnit: .cm,
            settingsStore: settingsStore
        )
    }

    // MARK: Reading

    @Test func startsWithTheStoredValuesAndWritesNothing() async {
        let store = PerfCountingSettingsStore(AppSettings(layoutEditor: Self.customPreferences()))

        let editor = makeEditor(settingsStore: store)
        await editor.load()

        #expect(editor.snap == .rightAngle)
        #expect(editor.snapSettings == Self.customPreferences().snapSettings)
        #expect(editor.rotationStepDegrees == 90)
        #expect(store.saveCount == 0)
    }

    @Test func storedDefaultsGiveTheDefaultsWithoutAWrite() {
        let store = PerfCountingSettingsStore()

        let editor = makeEditor(settingsStore: store)

        #expect(editor.snap == .fine)
        #expect(editor.snapSettings == .default)
        #expect(store.saveCount == 0)
    }

    @Test func anOutOfRangeStoredThresholdIsClampedWithoutAWrite() {
        let wild = LayoutEditorPreferences(snapSettings: LayoutSnapSettings(thresholdMeters: 9))
        let store = PerfCountingSettingsStore(AppSettings(layoutEditor: wild))

        let editor = makeEditor(settingsStore: store)

        #expect(editor.snapSettings.thresholdMeters == LayoutSnapSettings.thresholdRangeMeters.upperBound)
        #expect(store.saveCount == 0)
    }

    // MARK: Writing

    @Test func changingTheSnapSavesOnce() {
        let store = PerfCountingSettingsStore()
        let editor = makeEditor(settingsStore: store)

        editor.snap = .off

        #expect(store.saveCount == 1)
        #expect(store.load().layoutEditor.rotationSnap == .off)
        #expect(store.load().layoutEditor.snapSettings == .default)
    }

    @Test func anEqualSnapSavesNothing() {
        let store = PerfCountingSettingsStore()
        let editor = makeEditor(settingsStore: store)

        editor.snap = .fine
        editor.snap = .off
        editor.snap = .off

        #expect(store.saveCount == 1)
    }

    @Test func changingTheSnapSettingsSavesOnce() {
        let store = PerfCountingSettingsStore()
        let editor = makeEditor(settingsStore: store)
        var changed = editor.snapSettings
        changed.snapsToWalls = false
        changed.thresholdMeters = 0.3

        editor.snapSettings = changed
        editor.snapSettings = changed

        #expect(store.saveCount == 1)
        #expect(store.load().layoutEditor.snapSettings == changed)
        #expect(store.load().layoutEditor.rotationSnap == .fine)
    }

    @Test func anEqualSnapSettingsValueSavesNothing() {
        let store = PerfCountingSettingsStore()
        let editor = makeEditor(settingsStore: store)

        editor.snapSettings = LayoutSnapSettings.default

        #expect(store.saveCount == 0)
    }

    @Test func savingKeepsTheOtherSettings() {
        let store = PerfCountingSettingsStore(AppSettings(lengthUnit: .mm, graphicsQuality: .nice))
        let editor = makeEditor(settingsStore: store)

        editor.snap = .rightAngle

        let saved = store.load()
        #expect(saved.lengthUnit == .mm)
        #expect(saved.graphicsQuality == .nice)
        #expect(saved.layoutEditor.rotationSnap == .rightAngle)
    }

    @Test func aSecondEditorReadsTheSavedChoices() {
        let store = PerfCountingSettingsStore()
        let first = makeEditor(settingsStore: store)
        first.snap = .off
        var changed = first.snapSettings
        changed.snapsToItems = false
        first.snapSettings = changed

        let second = makeEditor(settingsStore: store)

        #expect(second.snap == .off)
        #expect(second.snapSettings == changed)
        #expect(store.saveCount == 2)
    }

    @Test func theChoicesSurviveAUserDefaultsRoundTrip() throws {
        let suiteName = "ScanSpaceKitTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let first = makeEditor(settingsStore: UserDefaultsSettingsStore(defaults: defaults))

        first.snap = .rightAngle

        let second = makeEditor(settingsStore: UserDefaultsSettingsStore(defaults: defaults))
        #expect(second.snap == .rightAngle)
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: With the Settings screen

    @Test func aSettingsChangeAfterTheEditorSavedKeepsTheEditorsChoices() {
        let store = PerfCountingSettingsStore()
        let settings = SettingsViewModel(secrets: secrets, settingsStore: store)
        let editor = makeEditor(settingsStore: store)
        editor.snap = .rightAngle
        #expect(store.saveCount == 1)

        settings.graphicsQuality = .nice

        #expect(store.saveCount == 2)
        let saved = store.load()
        #expect(saved.graphicsQuality == .nice)
        #expect(saved.layoutEditor.rotationSnap == .rightAngle)
        #expect(settings.settings.layoutEditor.rotationSnap == .rightAngle)
    }

    @Test func everySettingsChangeIsStillOneSave() {
        let store = PerfCountingSettingsStore()
        let settings = SettingsViewModel(secrets: secrets, settingsStore: store)
        let editor = makeEditor(settingsStore: store)
        editor.snap = .off
        let savesAfterEditor = store.saveCount

        settings.lengthUnit = .mm
        settings.showsPerformanceOverlay = true
        settings.graphicsQuality = .nice
        settings.graphicsQuality = .nice

        #expect(store.saveCount == savesAfterEditor + 3)
        #expect(store.load().layoutEditor.rotationSnap == .off)
    }

    @Test func theEditorAfterASettingsChangeStillReadsItsChoices() {
        let store = PerfCountingSettingsStore()
        let editor = makeEditor(settingsStore: store)
        editor.snap = .rightAngle
        let settings = SettingsViewModel(secrets: secrets, settingsStore: store)
        settings.lengthUnit = .mm

        let next = makeEditor(settingsStore: store)

        #expect(next.snap == .rightAngle)
    }

    // MARK: Without a store

    @Test func anEditorWithoutAStoreBehavesAsBefore() {
        let editor = makeEditor(settingsStore: nil)
        #expect(editor.snap == .fine)
        #expect(editor.snapSettings == .default)

        editor.snap = .off
        var changed = editor.snapSettings
        changed.showsDimensions = false
        editor.snapSettings = changed

        #expect(editor.snap == .off)
        #expect(editor.rotationStepDegrees == LayoutEditorViewModel.freeRotationStepDegrees)
        #expect(editor.snapSettings == changed)
    }
}
