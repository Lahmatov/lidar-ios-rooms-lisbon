import Foundation

public enum FloorPlanError: Error, Equatable, Sendable, LocalizedError {
    /// The scan folder has no `floorplan.json`.
    case missing
    /// The file exists but is not a readable floor plan (damaged, too large, not JSON).
    case unreadable(String)
    /// The file was written by a newer app version.
    case unsupportedSchemaVersion(Int)
    case writeFailed(String)
    /// The bundled sample apartment could not be loaded.
    case sampleUnavailable

    public var errorDescription: String? {
        switch self {
        case .missing:
            "This scan has no floor plan."
        case .unreadable(let reason):
            "The floor plan can't be read. \(reason)"
        case .unsupportedSchemaVersion(let version):
            "This floor plan was saved by a newer version of ScanSpace (format \(version))."
        case .writeFailed(let reason):
            "The floor plan couldn't be saved. \(reason)"
        case .sampleUnavailable:
            "The sample apartment isn't available."
        }
    }
}

/// JSON encoding of `FloorPlan` (`floorplan.json`): pretty-printed with sorted keys, so
/// files are stable, diffable and readable in the Files app.
public enum FloorPlanCodec {
    /// Upper bound for `FloorPlan.elementCount` when decoding. A real apartment has a
    /// few hundred elements; the cap keeps a damaged or hostile file from exhausting
    /// memory in the viewers.
    public static let maxElementCount = 20_000

    /// Upper bound for the corners of one room outline when decoding. Scanned rooms have
    /// a few dozen; every layout and hit-test pass walks all of them, so a damaged or
    /// hostile file must not bring hundreds of thousands.
    public static let maxPolygonPoints = 2_000

    /// Largest `floorplan.json` the app reads, in bytes.
    public static let maxFileBytes = 8 * 1024 * 1024

    /// - Throws: `FloorPlanError.writeFailed` (e.g. a non-finite number in the plan).
    public static func encode(_ plan: FloorPlan) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(plan)
        } catch {
            throw FloorPlanError.writeFailed(error.localizedDescription)
        }
    }

    /// - Throws: `FloorPlanError.unreadable` for anything that is not a valid plan
    ///   (including more than `maxElementCount` elements or `maxPolygonPoints` corners),
    ///   `.unsupportedSchemaVersion` for a `schemaVersion` above
    ///   `FloorPlan.currentSchemaVersion` (or below 1).
    public static func decode(_ data: Data) throws -> FloorPlan {
        guard data.count <= maxFileBytes else {
            throw FloorPlanError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()

        // Check the version first: a newer file may not decode as today's `FloorPlan`,
        // and "saved by a newer version" is the more helpful message.
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw FloorPlanError.unreadable("It is not a ScanSpace floor plan.")
        }
        guard (1...FloorPlan.currentSchemaVersion).contains(header.schemaVersion) else {
            throw FloorPlanError.unsupportedSchemaVersion(header.schemaVersion)
        }

        let plan: FloorPlan
        do {
            plan = try decoder.decode(FloorPlan.self, from: data)
        } catch {
            throw FloorPlanError.unreadable("Some of its data is missing or invalid.")
        }
        guard plan.elementCount <= maxElementCount else {
            throw FloorPlanError.unreadable("It has too many elements.")
        }
        guard plan.rooms.allSatisfy({ $0.polygon.count <= maxPolygonPoints }) else {
            throw FloorPlanError.unreadable("A room outline has too many corners.")
        }
        return plan
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }
}
