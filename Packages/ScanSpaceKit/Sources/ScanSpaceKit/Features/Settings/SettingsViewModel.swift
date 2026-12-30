import Foundation
import Observation

/// View model for the Settings tab.
///
/// The full API key is written to the `SecretStore` and is never kept in a
/// published property after saving; the UI only ever sees a masked version.
@MainActor
@Observable
public final class SettingsViewModel: AIConsentRequesting {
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

    // MARK: AI data sharing
    /// The stored answer to the consent question; not part of `settings`.
    public private(set) var aiDataSharingConsent: AIDataSharingConsent
    /// `true` while the consent window should be shown from Settings.
    public private(set) var isAwaitingAIConsent = false

    @ObservationIgnored private let consentGate: AIConsentGate
    @ObservationIgnored private let secrets: any SecretStore
    @ObservationIgnored private let settingsStore: any SettingsStore
    /// Bumped by every key read, save and delete; a read that finishes after a newer one
    /// of these must not change `maskedAPIKey`.
    @ObservationIgnored private var keyStateGeneration = 0

    /// - Parameter loadsKeyState: `true` (the default) reads the Keychain in the
    ///   initialiser. The app passes `false` so launch does not wait for the Keychain,
    ///   and the Settings screen calls `loadKeyState()` when it appears (Phase 7).
    public init(secrets: any SecretStore, settingsStore: any SettingsStore, loadsKeyState: Bool = true) {
        self.secrets = secrets
        self.settingsStore = settingsStore
        self.consentGate = AIConsentGate(settingsStore: settingsStore)
        self.aiDataSharingConsent = settingsStore.loadAIDataSharingConsent()
        let loaded = settingsStore.load()
        self.settings = loaded
        self.modelNameInput = loaded.claudeModel
        if loadsKeyState {
            refreshKeyState()
        }
    }

    /// Reads the Keychain off the main actor and updates `maskedAPIKey`. The key itself
    /// never leaves the background closure: only its masked form comes back. A failed read
    /// hides the key and shows the Keychain error. A key saved or deleted while the read
    /// runs wins over the read's result.
    public func loadKeyState() async {
        keyStateGeneration += 1
        let generation = keyStateGeneration
        let secrets = self.secrets
        do {
            let masked = try await BlockingWork.run {
                try secrets.string(for: .claudeAPIKey).map { SettingsViewModel.mask($0) }
            }
            guard generation == keyStateGeneration else { return }
            if masked != maskedAPIKey { maskedAPIKey = masked }
        } catch {
            guard generation == keyStateGeneration else { return }
            maskedAPIKey = nil
            status = .error(Self.describe(error))
        }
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
        keyStateGeneration += 1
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
        keyStateGeneration += 1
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
        persistSettings()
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
            persistSettings()
        }
    }

    // MARK: Graphics and diagnostics (Phase 7)

    /// Rendering budget of the 3D views; saved at once. Views read it through the
    /// environment (`\.graphicsQuality`, set at the root from this property).
    public var graphicsQuality: GraphicsQuality {
        get { settings.graphicsQuality }
        set {
            guard newValue != settings.graphicsQuality else { return }
            settings.graphicsQuality = newValue
            persistSettings()
        }
    }

    /// Whether the performance overlay is drawn over every screen; saved at once.
    public var showsPerformanceOverlay: Bool {
        get { settings.showsPerformanceOverlay }
        set {
            guard newValue != settings.showsPerformanceOverlay else { return }
            settings.showsPerformanceOverlay = newValue
            persistSettings()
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
            persistSettings()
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

    // MARK: AI data sharing

    /// Re-reads the stored consent; it can change elsewhere (the assistant's window).
    public func refreshAIDataSharingConsent() {
        let stored = consentGate.consent
        if stored != aiDataSharingConsent { aiDataSharingConsent = stored }
    }

    /// "Review and Allow…": asks for consent unless it is already granted.
    public func reviewAIDataSharing() {
        refreshAIDataSharingConsent()
        isAwaitingAIConsent = !aiDataSharingConsent.isGranted
    }

    public func allowAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.grant()
        isAwaitingAIConsent = false
        refreshAIDataSharingConsent()
    }

    public func declineAIDataSharing() {
        guard isAwaitingAIConsent else { return }
        consentGate.decline()
        isAwaitingAIConsent = false
        refreshAIDataSharingConsent()
    }

    /// "Withdraw Permission": stores `declined`.
    public func withdrawAIDataSharing() {
        consentGate.decline()
        refreshAIDataSharingConsent()
    }

    public func clearStatus() {
        status = .none
    }

    // MARK: Helpers

    /// Masks a secret for display: keeps a recognisable prefix and the last 4
    /// characters, e.g. `sk-ant-…WXYZ`. Short values are fully hidden.
    public nonisolated static func mask(_ secret: String) -> String {
        let minimumLengthToReveal = 16
        guard secret.count >= minimumLengthToReveal else { return "••••••••" }
        let prefix = secret.hasPrefix("sk-ant-") ? "sk-ant-" : String(secret.prefix(3))
        return "\(prefix)…\(secret.suffix(4))"
    }

    /// Saves `settings`. The layout editor's preferences are not edited here: the editor
    /// writes them to the same store, so the stored ones are taken over first and a save
    /// from this screen never puts an older copy back.
    private func persistSettings() {
        let storedEditorPreferences = settingsStore.loadLayoutEditorPreferences()
        if settings.layoutEditor != storedEditorPreferences {
            settings.layoutEditor = storedEditorPreferences
        }
        settingsStore.save(settings)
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
