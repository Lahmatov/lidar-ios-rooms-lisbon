import Foundation

/// Reads and writes a room scan's `floorplan.json`, so view models can be tested
/// without the file system.
///
/// Both calls are synchronous and may block on file IO; callers on the main actor run
/// them through `BlockingWork.run`.
public protocol FloorPlanStoring: Sendable {
    /// - Parameter folder: the scan folder (`ScanStoring.folderURL(id:kind:)`).
    /// - Throws: `FloorPlanError.missing` when there is no `floorplan.json`,
    ///   `.unreadable` / `.unsupportedSchemaVersion` when it cannot be used.
    func loadFloorPlan(inScanFolder folder: URL) throws -> FloorPlan

    /// Writes `floorplan.json` atomically, replacing an older one. Does not update
    /// `meta.json`; call `ScanStoring.syncFileList` afterwards.
    /// - Throws: `FloorPlanError.writeFailed`.
    func saveFloorPlan(_ plan: FloorPlan, inScanFolder folder: URL) throws
}

/// `FloorPlanStoring` on the real file system.
public struct FloorPlanFileStore: FloorPlanStoring {
    public init() {}

    public func loadFloorPlan(inScanFolder folder: URL) throws -> FloorPlan {
        let url = RoomScanLayout.floorPlanURL(in: folder)
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else {
            throw FloorPlanError.missing
        }
        // Check the size before reading: the file can be replaced in the Files app.
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber,
           size.intValue > FloorPlanCodec.maxFileBytes {
            throw FloorPlanError.unreadable("The file is too large.")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw FloorPlanError.unreadable(error.localizedDescription)
        }
        return try FloorPlanCodec.decode(data)
    }

    public func saveFloorPlan(_ plan: FloorPlan, inScanFolder folder: URL) throws {
        let data = try FloorPlanCodec.encode(plan)
        do {
            try data.write(to: RoomScanLayout.floorPlanURL(in: folder), options: .atomic)
        } catch {
            throw FloorPlanError.writeFailed(error.localizedDescription)
        }
    }
}
