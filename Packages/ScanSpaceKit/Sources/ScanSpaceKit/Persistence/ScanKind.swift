import Foundation

/// The two kinds of scans the app manages. Each kind lives in its own top-level
/// folder inside the app's Documents directory.
public enum ScanKind: String, Codable, CaseIterable, Sendable {
    case object
    case room

    /// Folder name under Documents (`/Objects/<uuid>/`, `/Rooms/<uuid>/`).
    public var directoryName: String {
        switch self {
        case .object: "Objects"
        case .room: "Rooms"
        }
    }

    /// Human readable singular name, used for default scan names.
    public var displayName: String {
        switch self {
        case .object: "Object"
        case .room: "Room"
        }
    }
}
