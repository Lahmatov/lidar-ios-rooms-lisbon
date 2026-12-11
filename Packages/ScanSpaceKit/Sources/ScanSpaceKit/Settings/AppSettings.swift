import Foundation
import Synchronization

/// Non-secret user preferences.
public struct AppSettings: Equatable, Sendable {
    public static let defaultClaudeModel = "claude-sonnet-5-5"

    public var claudeModel: String
    public var lengthUnit: LengthUnit
    /// Numbers and switches of the layout validator (Phase 5), edited in Settings.
    public var layoutValidator: LayoutValidatorSettings
    /// How much the 3D views may spend (Phase 7). `fast` unless the user chose otherwise.
    public var graphicsQuality: GraphicsQuality
    /// Shows the performance overlay (frame rate, hitches, slowest operations) over every screen.
    public var showsPerformanceOverlay: Bool
    /// The layout editor's snapping choices (Phase 7.1). Written by the editor through
    /// `SettingsStore.saveLayoutEditorPreferences`, not by the Settings screen.
    public var layoutEditor: LayoutEditorPreferences

    public init(
        claudeModel: String = AppSettings.defaultClaudeModel,
        lengthUnit: LengthUnit = .cm,
        layoutValidator: LayoutValidatorSettings = .default,
        graphicsQuality: GraphicsQuality = .fast,
        showsPerformanceOverlay: Bool = false,
        layoutEditor: LayoutEditorPreferences = .default
    ) {
        self.claudeModel = claudeModel
        self.lengthUnit = lengthUnit
        self.layoutValidator = layoutValidator
        self.graphicsQuality = graphicsQuality
        self.showsPerformanceOverlay = showsPerformanceOverlay
        self.layoutEditor = layoutEditor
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

    /// Only the layout editor's part of the settings (Phase 7.1). The default reads
    /// everything with `load()`.
    func loadLayoutEditorPreferences() -> LayoutEditorPreferences
    /// Stores only the layout editor's part, normalised; every other setting stays as it
    /// is stored. The default is `load()`, change, `save(_:)`.
    func saveLayoutEditorPreferences(_ preferences: LayoutEditorPreferences)
}

extension SettingsStore {
    public func loadLayoutEditorPreferences() -> LayoutEditorPreferences {
        load().layoutEditor
    }

    public func saveLayoutEditorPreferences(_ preferences: LayoutEditorPreferences) {
        var settings = load()
        settings.layoutEditor = preferences.normalized()
        save(settings)
    }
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
        /// Raw value of `GraphicsQuality`.
        static let graphicsQuality = "settings.graphicsQuality"
        static let showsPerformanceOverlay = "settings.showsPerformanceOverlay"
        /// JSON `Data` of `LayoutEditorPreferences`.
        static let layoutEditor = "settings.layoutEditor"
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        let model = defaults.string(forKey: Keys.claudeModel).map(AppSettings.normalizedModel)
            ?? AppSettings.defaultClaudeModel
        let unit = defaults.string(forKey: Keys.lengthUnit).flatMap(LengthUnit.init(rawValue:)) ?? .cm
        // An unknown or missing quality falls back to the default (`fast`).
        let quality = defaults.string(forKey: Keys.graphicsQuality).flatMap(GraphicsQuality.init(rawValue:)) ?? .fast
        return AppSettings(
            claudeModel: model,
            lengthUnit: unit,
            layoutValidator: loadLayoutValidator(),
            graphicsQuality: quality,
            showsPerformanceOverlay: defaults.bool(forKey: Keys.showsPerformanceOverlay),
            layoutEditor: loadLayoutEditorPreferences()
        )
    }

    public func save(_ settings: AppSettings) {
        defaults.set(AppSettings.normalizedModel(settings.claudeModel), forKey: Keys.claudeModel)
        defaults.set(settings.lengthUnit.rawValue, forKey: Keys.lengthUnit)
        defaults.set(settings.graphicsQuality.rawValue, forKey: Keys.graphicsQuality)
        defaults.set(settings.showsPerformanceOverlay, forKey: Keys.showsPerformanceOverlay)
        // Encoding plain numbers and strings cannot fail; if it ever does, the previous
        // value stays stored.
        if let data = try? JSONEncoder().encode(settings.layoutValidator.normalized()) {
            defaults.set(data, forKey: Keys.layoutValidator)
        }
        saveLayoutEditorPreferences(settings.layoutEditor)
    }

    /// The stored editor preferences, normalised; the defaults when nothing (or something
    /// unreadable) is stored.
    public func loadLayoutEditorPreferences() -> LayoutEditorPreferences {
        guard let data = defaults.data(forKey: Keys.layoutEditor),
              let stored = try? JSONDecoder().decode(LayoutEditorPreferences.self, from: data) else {
            return .default
        }
        return stored.normalized()
    }

    /// Writes one key, so the editor can save a snap change without rewriting (or
    /// overwriting) the settings edited in the Settings screen.
    public func saveLayoutEditorPreferences(_ preferences: LayoutEditorPreferences) {
        // Encoding plain numbers and strings cannot fail; if it ever does, the previous
        // value stays stored.
        if let data = try? JSONEncoder().encode(preferences.normalized()) {
            defaults.set(data, forKey: Keys.layoutEditor)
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
