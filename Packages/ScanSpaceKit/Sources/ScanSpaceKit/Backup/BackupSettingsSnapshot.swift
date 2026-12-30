import Foundation

/// The non-secret settings a whole backup carries (`settings.json`).
///
/// By construction it cannot hold the Claude API key (that lives only in the Keychain,
/// behind `SecretStore`) or the AI data-sharing consent (`AIDataSharingConsent` is not a
/// field of `AppSettings` and has none here): restoring a backup can neither grant nor
/// withdraw consent, and the consent window is shown again on a fresh install.
///
/// The performance overlay switch is a diagnostic of one device and is not carried.
public struct BackupSettingsSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var lengthUnit: LengthUnit
    public var graphicsQuality: GraphicsQuality
    public var layoutValidator: LayoutValidatorSettings
    public var layoutEditor: LayoutEditorPreferences
    /// The AI model name the user typed in Settings; `nil` while the app's default is
    /// used, so a backup never pins the default of the app version that wrote it.
    public var customAIModel: String?

    public init(settings: AppSettings) {
        schemaVersion = BackupSettingsSnapshot.currentSchemaVersion
        lengthUnit = settings.lengthUnit
        graphicsQuality = settings.graphicsQuality
        layoutValidator = settings.layoutValidator.normalized()
        layoutEditor = settings.layoutEditor.normalized()
        let model = AppSettings.normalizedModel(settings.claudeModel)
        customAIModel = model == AppSettings.defaultClaudeModel ? nil : model
    }

    /// `settings` with the carried values put in; everything else (the performance
    /// overlay switch) stays as it is.
    public func applied(to settings: AppSettings) -> AppSettings {
        var result = settings
        result.lengthUnit = lengthUnit
        result.graphicsQuality = graphicsQuality
        result.layoutValidator = layoutValidator.normalized()
        result.layoutEditor = layoutEditor.normalized()
        result.claudeModel = customAIModel.map(AppSettings.normalizedModel) ?? AppSettings.defaultClaudeModel
        return result
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, lengthUnit, graphicsQuality, layoutValidator, layoutEditor, customAIModel
    }

    /// Lenient: a missing or unknown value falls back to its default, so settings
    /// written by another app version never fail an import. The model name is cut to
    /// `maxModelNameLength` characters and dropped when it holds a control character.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings.default
        let storedVersion = try? container.decode(Int.self, forKey: .schemaVersion)
        let storedUnit = try? container.decode(LengthUnit.self, forKey: .lengthUnit)
        let storedQuality = try? container.decode(GraphicsQuality.self, forKey: .graphicsQuality)
        let storedValidator = try? container.decode(LayoutValidatorSettings.self, forKey: .layoutValidator)
        let storedEditor = try? container.decode(LayoutEditorPreferences.self, forKey: .layoutEditor)
        let storedModel = try? container.decode(String.self, forKey: .customAIModel)
        schemaVersion = storedVersion ?? BackupSettingsSnapshot.currentSchemaVersion
        lengthUnit = storedUnit ?? defaults.lengthUnit
        graphicsQuality = storedQuality ?? defaults.graphicsQuality
        layoutValidator = (storedValidator ?? defaults.layoutValidator).normalized()
        layoutEditor = (storedEditor ?? defaults.layoutEditor).normalized()
        customAIModel = storedModel.flatMap(BackupSettingsSnapshot.sanitizedModelName)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(lengthUnit, forKey: .lengthUnit)
        try container.encode(graphicsQuality, forKey: .graphicsQuality)
        try container.encode(layoutValidator, forKey: .layoutValidator)
        try container.encode(layoutEditor, forKey: .layoutEditor)
        try container.encodeIfPresent(customAIModel, forKey: .customAIModel)
    }

    /// Longest model name taken from an archive.
    public static let maxModelNameLength = 100

    /// A trimmed, single-line model name; `nil` for a blank one, one with a control
    /// character, or the app's default.
    static func sanitizedModelName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != AppSettings.defaultClaudeModel else { return nil }
        for scalar in trimmed.unicodeScalars where scalar.properties.generalCategory == .control {
            return nil
        }
        return String(trimmed.prefix(maxModelNameLength))
    }
}

/// JSON form of `settings.json`: pretty-printed with sorted keys.
public enum BackupSettingsCodec {
    public static func encode(_ snapshot: BackupSettingsSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(snapshot)
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }

    /// - Throws: `BackupError.limitExceeded` above `BackupLimits.maxSettingsBytes`,
    ///   `.invalidContent` when it is not a settings file or a newer schema.
    public static func decode(_ data: Data) throws -> BackupSettingsSnapshot {
        guard data.count <= BackupLimits.maxSettingsBytes else {
            throw BackupError.limitExceeded("Its settings file is too large.")
        }
        let snapshot: BackupSettingsSnapshot
        do {
            snapshot = try JSONDecoder().decode(BackupSettingsSnapshot.self, from: data)
        } catch {
            throw BackupError.invalidContent("Its settings can't be read.")
        }
        guard (1...BackupSettingsSnapshot.currentSchemaVersion).contains(snapshot.schemaVersion) else {
            throw BackupError.invalidContent("Its settings were saved by a newer version of ScanSpace.")
        }
        return snapshot
    }
}
