import Foundation

/// File layout inside a room scan folder (`Documents/Rooms/<uuid>/`):
///
/// ```
/// meta.json
/// room.usdz        RoomPlan's parametric model of the room or merged apartment (metres, +Y up)
/// room-2.usdz …    further rooms, only when RoomPlan could not merge them into one model
/// room.json        the encoded `CapturedRoom`, `CapturedStructure` or (not merged)
///                  `[CapturedRoom]` (RoomPlan's own format)
/// floorplan.json   the app's `FloorPlan` (see `FloorPlanCodec`); the only file the viewers need
/// ```
///
/// A scan made from the sample apartment has only `floorplan.json`. While RoomPlan
/// exports, the model is written to `room.partial.usdz` (`ModelInstaller.partialURL`),
/// which `ScanStore` keeps out of `meta.files`.
public enum RoomScanLayout {
    public static let modelFileName = "room.usdz"
    public static let capturedDataFileName = "room.json"
    public static let floorPlanFileName = "floorplan.json"

    public static func modelURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: modelFileName, directoryHint: .notDirectory)
    }

    /// The model of one room of a scan whose rooms could not be merged. The first one is
    /// `room.usdz`, so the scan always has the file the viewers look for.
    public static func modelURL(in scanFolder: URL, roomIndex: Int) -> URL {
        guard roomIndex > 0 else { return modelURL(in: scanFolder) }
        return scanFolder.appending(path: "room-\(roomIndex + 1).usdz", directoryHint: .notDirectory)
    }

    public static func capturedDataURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: capturedDataFileName, directoryHint: .notDirectory)
    }

    public static func floorPlanURL(in scanFolder: URL) -> URL {
        scanFolder.appending(path: floorPlanFileName, directoryHint: .notDirectory)
    }
}
