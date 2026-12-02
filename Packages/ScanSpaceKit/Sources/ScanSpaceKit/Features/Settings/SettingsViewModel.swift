import Foundation
import Observation

/// View model for the Settings tab.
///
/// The full API key is written to the `SecretStore` and is never kept in a
/// published property after saving; the UI only ever sees a masked version.
@MainActor
@Observable
public final class SettingsViewModel {
    public enum Status: Equatable, Sendable {
        case none
        case info(String)
        case error(String)
    }

    // MARK: API key
    public var apiKeyInput: String = ""
    public private(set) var maskedAPIKey: String?
    public var hasAPIKey: Bool { maskedAPIKey != nil }

    // MARK: Preferences
    /// Every edit is persisted immediately (normalised), so switching tabs or quitting
    /// while the field is focused never loses it. `commitModelName()` also tidies the field.
    public var modelNameInput: String {
        didSet { persistModel(AppSettings.normalizedModel(modelNameInput)) }
    }
    public private(set) var settings: AppSettings

    public private(set) var status: Status = .none

    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let settingsStore: any SettingsStore

    public init(secrets: any SecretStore, settingsStore: any SettingsStore) {
        self.secrets = secrets
        self.settingsStore = settingsStore
        let loaded = settingsStore.load()
        self.settings = loaded
        self.modelNameInput = loaded.claudeModel
        refreshKeyState()
    }

    // MARK: API key

    /// Non-blocking hint shown under the field while typing.
    public var apiKeyFormatWarning: String? {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("sk-ant-") else { return nil }
        return "Claude API keys usually start with “sk-ant-”."
    }

    public var canSaveAPIKey: Bool {
        !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public func saveAPIKey() {
        let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            status = .error("Enter an API key first.")
            return
        }
        do {
            try secrets.setString(trimmed, for: .claudeAPIKey)
            apiKeyInput = ""
            maskedAPIKey = Self.mask(trimmed)
            status = .info("API key saved to the Keychain.")
        } catch {
            status = .error(Self.describe(error))
        }
    }

    public func deleteAPIKey() {
        do {
            try secrets.removeValue(for: .claudeAPIKey)
            maskedAPIKey = nil
            status = .info("API key removed.")
        } catch {
            status = .error(Self.describe(error))
        }
    }

    // MARK: Model

    /// Persists the model name; a blank value resets to the default.
    public func commitModelName() {
        let normalized = AppSettings.normalizedModel(modelNameInput)
        if modelNameInput != normalized {
            modelNameInput = normalized
        }
        persistModel(normalized)
    }

    private func persistModel(_ normalized: String) {
        guard normalized != settings.claudeModel else { return }
        settings.claudeModel = normalized
        settingsStore.save(settings)
    }

    public func resetModelName() {
        modelNameInput = AppSettings.defaultClaudeModel
        commitModelName()
    }

    public var isDefaultModel: Bool {
        settings.claudeModel == AppSettings.defaultClaudeModel
    }

    // MARK: Units

    public var lengthUnit: LengthUnit {
        get { settings.lengthUnit }
        set {
            guard newValue != settings.lengthUnit else { return }
            settings.lengthUnit = newValue
            settingsStore.save(settings)
        }
    }

    // MARK: Layout validator

    /// The validator's numbers and switches. Every change is normalised (clamped to the
    /// ranges, non-finite values reset) and saved at once, without touching the other
    /// settings.
    public var layoutValidator: LayoutValidatorSettings {
        get { settings.layoutValidator }
        set {
            let normalized = newValue.normalized()
            guard normalized != settings.layoutValidator else { return }
            settings.layoutValidator = normalized
            settingsStore.save(settings)
        }
    }

    public func setValidatorCheck(_ check: LayoutValidationCheck, isEnabled: Bool) {
        var updated = layoutValidator
        if isEnabled {
            updated.enabledChecks.insert(check)
        } else {
            updated.enabledChecks.remove(check)
        }
        layoutValidator = updated
    }

    public func resetLayoutValidator() {
        layoutValidator = .default
    }

    public var isLayoutValidatorDefault: Bool {
        settings.layoutValidator == .default
    }

    public func clearStatus() {
        status = .none
    }

    // MARK: Helpers

    /// Masks a secret for display: keeps a recognisable prefix and the last 4
    /// characters, e.g. `sk-ant-…WXYZ`. Short values are fully hidden.
    public static func mask(_ secret: String) -> String {
        let minimumLengthToReveal = 16
        guard secret.count >= minimumLengthToReveal else { return "••••••••" }
        let prefix = secret.hasPrefix("sk-ant-") ? "sk-ant-" : String(secret.prefix(3))
        return "\(prefix)…\(secret.suffix(4))"
    }

    private func refreshKeyState() {
        do {
            maskedAPIKey = try secrets.string(for: .claudeAPIKey).map(Self.mask)
        } catch {
            maskedAPIKey = nil
            status = .error(Self.describe(error))
        }
    }

    private static func describe(_ error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
