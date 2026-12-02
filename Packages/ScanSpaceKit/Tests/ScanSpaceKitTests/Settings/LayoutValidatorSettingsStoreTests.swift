import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("UserDefaultsSettingsStore layout validator")
struct LayoutValidatorSettingsStoreTests {
    let suiteName = "ScanSpaceKitTests.validator.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    @Test func roundTripsTheValidatorSettings() {
        var validator = LayoutValidatorSettings.default
        validator.minClearanceMeters = 0.9
        validator.windowHeightThresholdMeters = 1.4
        validator.windowDistanceMeters = 0.7
        validator.accessDepthMeters = 0.8
        validator.enabledChecks = [.roomBounds, .overlaps]
        let settings = AppSettings(claudeModel: "claude-opus-5-5", lengthUnit: .mm, layoutValidator: validator)

        UserDefaultsSettingsStore(defaults: defaults).save(settings)
        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()

        #expect(loaded == settings)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func nothingStoredGivesTheDefaults() {
        #expect(UserDefaultsSettingsStore(defaults: defaults).load().layoutValidator == .default)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func garbageDataGivesTheDefaults() {
        defaults.set(Data("not json".utf8), forKey: UserDefaultsSettingsStore.Keys.layoutValidator)
        defaults.set("claude-opus-5-5", forKey: UserDefaultsSettingsStore.Keys.claudeModel)
        defaults.set(LengthUnit.mm.rawValue, forKey: UserDefaultsSettingsStore.Keys.lengthUnit)

        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()

        #expect(loaded.layoutValidator == .default)
        #expect(loaded.claudeModel == "claude-opus-5-5")
        #expect(loaded.lengthUnit == .mm)
        defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func outOfRangeStoredValuesAreClamped() {
        let json = #"{"minClearanceMeters": 9, "accessDepthMeters": 0.01, "enabledChecks": ["walls", "teleport"]}"#
        defaults.set(Data(json.utf8), forKey: UserDefaultsSettingsStore.Keys.layoutValidator)

        let loaded = UserDefaultsSettingsStore(defaults: defaults).load()

        #expect(loaded.layoutValidator.minClearanceMeters == LayoutValidatorSettings.minClearanceRange.upperBound)
        #expect(loaded.layoutValidator.accessDepthMeters == LayoutValidatorSettings.accessDepthRange.lowerBound)
        #expect(loaded.layoutValidator.windowDistanceMeters == LayoutValidatorSettings.defaultWindowDistanceMeters)
        #expect(loaded.layoutValidator.enabledChecks == [.walls])
        #expect(loaded.claudeModel == AppSettings.defaultClaudeModel)
        #expect(loaded.lengthUnit == .cm)
        defaults.removePersistentDomain(forName: suiteName)
    }
}

@Suite("LayoutAssistantFailure.make(from:)")
struct LayoutAssistantFailureMappingTests {
    private struct UnknownError: Error {}

    @Test func claudeErrorKeepsItsTextAndFlags() throws {
        let failure = try #require(LayoutAssistantFailure.make(from: ClaudeError.missingAPIKey))
        #expect(failure.message == ClaudeError.missingAPIKey.errorDescription)
        #expect(failure.pointsToSettings)
        #expect(!failure.isTransient)

        let transient = try #require(LayoutAssistantFailure.make(from: ClaudeError.overloaded))
        #expect(transient.isTransient)
        #expect(!transient.pointsToSettings)
    }

    @Test func assistantErrorKeepsItsText() throws {
        let failure = try #require(LayoutAssistantFailure.make(from: LayoutAssistantError.emptyCatalog))
        #expect(failure.message == LayoutAssistantError.emptyCatalog.errorDescription)
        #expect(!failure.pointsToSettings)
    }

    @Test func cancellationIsNotAFailure() {
        #expect(LayoutAssistantFailure.make(from: CancellationError()) == nil)
    }

    @Test func unknownErrorGetsTheGenericText() throws {
        let failure = try #require(LayoutAssistantFailure.make(from: UnknownError()))
        #expect(failure.message == LayoutAssistantFailure.genericMessage)
        #expect(!failure.isTransient)
    }
}
