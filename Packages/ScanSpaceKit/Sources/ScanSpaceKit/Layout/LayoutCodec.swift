import Foundation

/// JSON encoding of `FurnitureLayout`: pretty-printed with sorted keys.
public enum LayoutCodec {
    /// - Throws: `LayoutError.writeFailed` (a non-finite number, too many placements).
    public static func encode(_ layout: FurnitureLayout) throws -> Data {
        guard layout.placements.count <= LayoutLimits.maxPlacements else {
            throw LayoutError.writeFailed("The layout has too many pieces of furniture.")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(layout)
        } catch {
            throw LayoutError.writeFailed(error.localizedDescription)
        }
    }

    /// - Throws: `LayoutError.unreadable` (too large, not a layout, too many placements),
    ///   `.unsupportedSchemaVersion` for a version above the current one (or below 1).
    public static func decode(_ data: Data) throws -> FurnitureLayout {
        guard data.count <= LayoutLimits.maxFileBytes else {
            throw LayoutError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw LayoutError.unreadable("It is not a ScanSpace layout.")
        }
        guard (1...FurnitureLayout.currentSchemaVersion).contains(header.schemaVersion) else {
            throw LayoutError.unsupportedSchemaVersion(header.schemaVersion)
        }
        let layout: FurnitureLayout
        do {
            layout = try decoder.decode(FurnitureLayout.self, from: data)
        } catch {
            throw LayoutError.unreadable("Some of its data is missing or invalid.")
        }
        guard layout.placements.count <= LayoutLimits.maxPlacements else {
            throw LayoutError.unreadable("It has too many pieces of furniture.")
        }
        return layout
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }
}
