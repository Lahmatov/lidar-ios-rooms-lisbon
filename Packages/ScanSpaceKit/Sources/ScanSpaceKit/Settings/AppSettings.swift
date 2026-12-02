import Foundation
import Synchronization

/// Non-secret user preferences.
public struct AppSettings: Equatable, Sendable {
    public static let defaultClaudeModel = "claude-sonnet-5-5"

    public var claudeModel: String
    public var lengthUnit: LengthUnit
    /// Numbers and switches of the layout validator (Phase 5), edited in Settings.
    public var layoutValidator: LayoutValidatorSettings

    public init(
        claudeModel: String = AppSettings.defaultClaudeModel,
        lengthUnit: LengthUnit = .cm,
        layoutValidator: LayoutValidatorSettings = .default
    ) {
        self.claudeModel = claudeModel
        self.lengthUnit = lengthUnit
        self.layoutValidator = layoutValidator
    }

    public static let `default` = AppSettings()

    /// Returns a trimmed model id, or the default when the input is blank.
    public static func normalizedModel(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultClaudeModel : trimmed
    }
}

/// Persistence for `AppSettings`.
public protocol SettingsStore: Sendable {
    func load() -> AppSettings
    func save(_ settings: AppSettings)
}

/// `SettingsStore` backed by `UserDefaults`. Only non-secret values live here.
public final class UserDefaultsSettingsStore: SettingsStore, @unchecked Sendable {
    // UserDefaults is documented as thread-safe; @unchecked because older SDKs
    // don't annotate it as Sendable.
    private let defaults: UserDefaults

    enum Keys {
        static let claudeModel = "settings.claudeModel"
        static let lengthUnit = "settings.lengthUnit"
        /// JSON `Data` of `LayoutValidatorSettings`.
        static let layoutValidator = "settings.layoutValidator"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        let model = defaults.string(forKey: Keys.claudeModel).map(AppSettings.normalizedModel)
            ?? AppSettings.defaultClaudeModel
        let unit = defaults.string(forKey: Keys.lengthUnit).flatMap(LengthUnit.init(rawValue:)) ?? .cm
        return AppSettings(claudeModel: model, lengthUnit: unit, layoutValidator: loadLayoutValidator())
    }

    public func save(_ settings: AppSettings) {
        defaults.set(AppSettings.normalizedModel(settings.claudeModel), forKey: Keys.claudeModel)
        defaults.set(settings.lengthUnit.rawValue, forKey: Keys.lengthUnit)
        // Encoding plain numbers and strings cannot fail; if it ever does, the previous
        // value stays stored.
        if let data = try? JSONEncoder().encode(settings.layoutValidator.normalized()) {
            defaults.set(data, forKey: Keys.layoutValidator)
        }
    }

    /// The stored validator settings, clamped to their ranges; the defaults when nothing
    /// (or something unreadable) is stored.
    private func loadLayoutValidator() -> LayoutValidatorSettings {
        guard let data = defaults.data(forKey: Keys.layoutValidator),
              let stored = try? JSONDecoder().decode(LayoutValidatorSettings.self, from: data) else {
            return .default
        }
        return stored.normalized()
    }
}

/// In-memory `SettingsStore` for tests and previews.
public final class InMemorySettingsStore: SettingsStore {
    private let storage: Mutex<AppSettings>

    public init(_ settings: AppSettings = .default) {
        storage = Mutex(settings)
    }

    public func load() -> AppSettings { storage.withLock { $0 } }
    public func save(_ settings: AppSettings) { storage.withLock { $0 = settings } }
}
