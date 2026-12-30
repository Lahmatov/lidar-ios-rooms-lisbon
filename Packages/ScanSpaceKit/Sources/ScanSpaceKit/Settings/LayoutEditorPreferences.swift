import Foundation

// Raw-value coding ("off", "fine", "rightAngle"), so the stored preference stays readable.
extension RotationSnap: Codable {}

/// The layout editor's snapping choices, remembered between rooms and launches
/// (Phase 7.1): the angle step of rotating and the snapping switches.
///
/// The editor has no position grid: items snap to walls and to other items within
/// `LayoutSnapSettings.thresholdMeters`, so the threshold is the closest thing to a grid
/// size and is stored with the switches.
///
/// Part of `AppSettings` (`AppSettings.layoutEditor`), so it lives in `UserDefaults` with
/// the other non-secret preferences.
public struct LayoutEditorPreferences: Equatable, Codable, Sendable {
    /// The angle step of rotating (`off`, 15° or 90°).
    public var rotationSnap: RotationSnap
    /// Snapping to walls and items, the snap distance and the dimension labels.
    public var snapSettings: LayoutSnapSettings

    public init(rotationSnap: RotationSnap = .fine, snapSettings: LayoutSnapSettings = .default) {
        self.rotationSnap = rotationSnap
        self.snapSettings = snapSettings
    }

    /// What the editor used before the choices were stored: 15° steps, snapping on.
    public static let `default` = LayoutEditorPreferences()

    /// A copy with the snap distance inside its range.
    public func normalized() -> LayoutEditorPreferences {
        LayoutEditorPreferences(rotationSnap: rotationSnap, snapSettings: snapSettings.normalized())
    }

    private enum CodingKeys: String, CodingKey {
        case rotationSnap, snapSettings
    }

    /// Tolerant: a missing or unknown value falls back to its default, so a preference
    /// written by another app version never fails the whole settings load.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedSnap = try? container.decode(RotationSnap.self, forKey: .rotationSnap)
        let storedSettings = try? container.decode(LayoutSnapSettings.self, forKey: .snapSettings)
        rotationSnap = storedSnap ?? .fine
        snapSettings = (storedSettings ?? .default).normalized()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rotationSnap, forKey: .rotationSnap)
        try container.encode(snapSettings, forKey: .snapSettings)
    }
}
