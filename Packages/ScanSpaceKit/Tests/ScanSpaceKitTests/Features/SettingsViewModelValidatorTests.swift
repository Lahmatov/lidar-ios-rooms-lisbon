import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("SettingsViewModel layout validator")
struct SettingsViewModelValidatorTests {
    let secrets = InMemorySecretStore()
    let settingsStore = InMemorySettingsStore(AppSettings(claudeModel: "claude-opus-5-5", lengthUnit: .mm))

    func makeViewModel() -> SettingsViewModel {
        SettingsViewModel(secrets: secrets, settingsStore: settingsStore)
    }

    @Test func startsWithTheStoredValues() {
        var stored = LayoutValidatorSettings.default
        stored.windowDistanceMeters = 0.8
        settingsStore.save(AppSettings(layoutValidator: stored))

        let vm = makeViewModel()

        #expect(vm.layoutValidator == stored)
        #expect(!vm.isLayoutValidatorDefault)
    }

    @Test func settingAValueSavesItAndKeepsTheOtherSettings() {
        let vm = makeViewModel()
        #expect(vm.isLayoutValidatorDefault)

        vm.layoutValidator.minClearanceMeters = 0.9

        let saved = settingsStore.load()
        #expect(saved.layoutValidator.minClearanceMeters == 0.9)
        #expect(saved.claudeModel == "claude-opus-5-5")
        #expect(saved.lengthUnit == .mm)
        #expect(vm.settings.layoutValidator.minClearanceMeters == 0.9)
        #expect(!vm.isLayoutValidatorDefault)
    }

    @Test func outOfRangeValuesAreNormalized() {
        let vm = makeViewModel()

        vm.layoutValidator.minClearanceMeters = 10
        vm.layoutValidator.accessDepthMeters = -1
        vm.layoutValidator.windowHeightThresholdMeters = .nan

        let saved = settingsStore.load().layoutValidator
        #expect(saved.minClearanceMeters == LayoutValidatorSettings.minClearanceRange.upperBound)
        #expect(saved.accessDepthMeters == LayoutValidatorSettings.accessDepthRange.lowerBound)
        #expect(saved.windowHeightThresholdMeters == LayoutValidatorSettings.defaultWindowHeightThresholdMeters)
        #expect(vm.layoutValidator == saved)
    }

    @Test func unchangedValueIsNotSavedAgain() {
        let vm = makeViewModel()
        settingsStore.save(AppSettings(claudeModel: "marker"))

        vm.layoutValidator = .default

        #expect(settingsStore.load().claudeModel == "marker")
    }

    @Test func togglingACheck() {
        let vm = makeViewModel()

        vm.setValidatorCheck(.windows, isEnabled: false)
        #expect(!vm.layoutValidator.isEnabled(.windows))
        #expect(!settingsStore.load().layoutValidator.isEnabled(.windows))
        #expect(settingsStore.load().layoutValidator.isEnabled(.doors))

        vm.setValidatorCheck(.windows, isEnabled: true)
        #expect(settingsStore.load().layoutValidator.enabledChecks == Set(LayoutValidationCheck.allCases))
        #expect(vm.isLayoutValidatorDefault)
    }

    @Test func resetRestoresTheDefaults() {
        let vm = makeViewModel()
        vm.layoutValidator.windowDistanceMeters = 1.2
        vm.setValidatorCheck(.access, isEnabled: false)

        vm.resetLayoutValidator()

        #expect(vm.isLayoutValidatorDefault)
        #expect(settingsStore.load().layoutValidator == .default)
        #expect(settingsStore.load().lengthUnit == .mm)
    }
}
