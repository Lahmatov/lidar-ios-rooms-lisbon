import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("SettingsViewModel")
struct SettingsViewModelTests {
    let secrets = InMemorySecretStore()
    let settingsStore = InMemorySettingsStore()
    let validKey = "sk-ant-api03-ABCDEFGHIJKLMNOPQRSTUVWXYZ-1234"

    func makeViewModel() -> SettingsViewModel {
        SettingsViewModel(secrets: secrets, settingsStore: settingsStore)
    }

    // MARK: API key

    @Test func startsWithoutKey() {
        let vm = makeViewModel()
        #expect(!vm.hasAPIKey)
        #expect(vm.maskedAPIKey == nil)
        #expect(vm.status == .none)
    }

    @Test func showsMaskedExistingKeyOnLaunch() throws {
        try secrets.setString(validKey, for: .claudeAPIKey)
        let vm = makeViewModel()
        #expect(vm.hasAPIKey)
        #expect(vm.maskedAPIKey == "sk-ant-…1234")
        #expect(vm.apiKeyInput.isEmpty)
    }

    @Test func savesTrimmedKeyClearsInputAndMasks() throws {
        let vm = makeViewModel()
        vm.apiKeyInput = "  \(validKey)\n"
        #expect(vm.canSaveAPIKey)

        vm.saveAPIKey()

        #expect(try secrets.string(for: .claudeAPIKey) == validKey)
        #expect(vm.apiKeyInput.isEmpty)
        #expect(vm.maskedAPIKey == "sk-ant-…1234")
        #expect(vm.status == .info("API key saved to the Keychain."))
    }

    @Test func maskedKeyNeverContainsTheFullSecret() {
        let vm = makeViewModel()
        vm.apiKeyInput = validKey
        vm.saveAPIKey()
        let masked = vm.maskedAPIKey ?? ""
        #expect(!masked.contains("ABCDEFGHIJKLMNOP"))
        #expect(masked.count < 16)
    }

    @Test func blankKeyIsRejected() throws {
        let vm = makeViewModel()
        vm.apiKeyInput = "   "
        #expect(!vm.canSaveAPIKey)
        vm.saveAPIKey()
        #expect(vm.status == .error("Enter an API key first."))
        #expect(try secrets.string(for: .claudeAPIKey) == nil)
    }

    @Test func keychainFailureIsReportedAndKeyNotMarkedSaved() {
        let vm = makeViewModel()
        secrets.simulateFailure(.unexpectedStatus(-34018))
        vm.apiKeyInput = validKey
        vm.saveAPIKey()
        #expect(!vm.hasAPIKey)
        #expect(vm.status == .error("Keychain error (status -34018)."))
        #expect(vm.apiKeyInput == validKey, "Input is kept so the user can retry")
    }

    @Test func keychainReadFailureOnLaunchIsReported() {
        secrets.simulateFailure(.invalidData)
        let vm = makeViewModel()
        #expect(!vm.hasAPIKey)
        #expect(vm.status == .error("The stored secret could not be decoded."))
    }

    @Test func deletesKey() throws {
        try secrets.setString(validKey, for: .claudeAPIKey)
        let vm = makeViewModel()
        vm.deleteAPIKey()
        #expect(!vm.hasAPIKey)
        #expect(try secrets.string(for: .claudeAPIKey) == nil)
        #expect(vm.status == .info("API key removed."))
    }

    @Test func apiKeyIsNeverWrittenToUserDefaults() throws {
        let suite = "SettingsVMTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let vm = SettingsViewModel(secrets: secrets, settingsStore: UserDefaultsSettingsStore(defaults: defaults))

        vm.apiKeyInput = validKey
        vm.saveAPIKey()
        vm.modelNameInput = "claude-opus-5-5"
        vm.commitModelName()
        vm.lengthUnit = .mm

        let stored = defaults.persistentDomain(forName: suite) ?? [:]
        #expect(!stored.isEmpty)
        for value in stored.values {
            #expect(!"\(value)".contains(validKey))
        }
    }

    @Test(arguments: [
        ("", nil),
        ("sk-ant-api03-xyz", nil),
        ("abc123", "Claude API keys usually start with “sk-ant-”."),
    ] as [(String, String?)])
    func formatWarning(input: String, expected: String?) {
        let vm = makeViewModel()
        vm.apiKeyInput = input
        #expect(vm.apiKeyFormatWarning == expected)
    }

    @Test(arguments: [
        ("sk-ant-api03-ABCDEFGHIJ-WXYZ", "sk-ant-…WXYZ"),
        ("abcdefghijklmnopqrstuvwxyz", "abc…wxyz"),
        ("short", "••••••••"),
        ("sk-ant-123456789", "sk-ant-…6789"),
        ("sk-ant-12345678", "••••••••"),
        ("", "••••••••"),
    ])
    func mask(input: String, expected: String) {
        #expect(SettingsViewModel.mask(input) == expected)
    }

    // MARK: Model

    @Test func loadsModelFromStore() {
        settingsStore.save(AppSettings(claudeModel: "claude-opus-5-5", lengthUnit: .mm))
        let vm = makeViewModel()
        #expect(vm.modelNameInput == "claude-opus-5-5")
        #expect(vm.lengthUnit == .mm)
        #expect(!vm.isDefaultModel)
    }

    @Test func commitModelNamePersistsTrimmedValue() {
        let vm = makeViewModel()
        vm.modelNameInput = "  claude-opus-5-5 "
        vm.commitModelName()
        #expect(vm.modelNameInput == "claude-opus-5-5")
        #expect(settingsStore.load().claudeModel == "claude-opus-5-5")
    }

    @Test func typingPersistsWithoutExplicitCommit() {
        let vm = makeViewModel()
        vm.modelNameInput = "claude-opus-5-5 "
        // e.g. user switches tab or quits while the field is still focused
        #expect(settingsStore.load().claudeModel == "claude-opus-5-5")
        #expect(vm.modelNameInput == "claude-opus-5-5 ", "The field itself is not rewritten while typing")
    }

    @Test func clearingFieldWhileTypingPersistsDefaultButKeepsFieldEmpty() {
        settingsStore.save(AppSettings(claudeModel: "claude-opus-5-5"))
        let vm = makeViewModel()
        vm.modelNameInput = ""
        #expect(settingsStore.load().claudeModel == AppSettings.defaultClaudeModel)
        #expect(vm.modelNameInput.isEmpty)
    }

    @Test func blankModelNameResetsToDefault() {
        settingsStore.save(AppSettings(claudeModel: "claude-opus-5-5"))
        let vm = makeViewModel()
        vm.modelNameInput = "   "
        vm.commitModelName()
        #expect(vm.modelNameInput == AppSettings.defaultClaudeModel)
        #expect(settingsStore.load().claudeModel == AppSettings.defaultClaudeModel)
        #expect(vm.isDefaultModel)
    }

    @Test func resetModelName() {
        settingsStore.save(AppSettings(claudeModel: "claude-opus-5-5"))
        let vm = makeViewModel()
        vm.resetModelName()
        #expect(settingsStore.load().claudeModel == AppSettings.defaultClaudeModel)
    }

    // MARK: Units

    @Test func changingUnitPersists() {
        let vm = makeViewModel()
        vm.lengthUnit = .mm
        #expect(settingsStore.load().lengthUnit == .mm)
        vm.lengthUnit = .cm
        #expect(settingsStore.load().lengthUnit == .cm)
    }
}
