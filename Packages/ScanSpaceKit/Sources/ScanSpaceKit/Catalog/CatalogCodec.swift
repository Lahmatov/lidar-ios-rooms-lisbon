import Foundation

/// JSON encoding of the user's catalog (`catalog.json`): pretty-printed with sorted keys,
/// shape `{"schemaVersion": 1, "items": [...]}`.
///
/// Decoding is lossy on purpose: the file is visible in the Files app, so a single
/// damaged or invalid item is skipped instead of hiding the whole catalog.
public enum CatalogCodec {
    /// - Throws: `CatalogError.writeFailed` (e.g. a non-finite number in an item, more
    ///   than `CatalogLimits.maxItems` items).
    public static func encode(_ items: [FurnitureItem]) throws -> Data {
        guard items.count <= CatalogLimits.maxItems else { throw CatalogError.tooManyItems }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(CatalogFile(schemaVersion: CatalogLimits.currentSchemaVersion, items: items))
        } catch {
            throw CatalogError.writeFailed(error.localizedDescription)
        }
    }

    /// - Returns: the valid items in stored order (at most `CatalogLimits.maxItems`;
    ///   a repeated id keeps its first entry). Items that fail to decode or to validate
    ///   are skipped; a stored model or thumbnail path that `CatalogLayout.resolve`
    ///   rejects is dropped.
    /// - Throws: `CatalogError.unreadable` (too large, not a catalog),
    ///   `.unsupportedSchemaVersion` for a version above the current one (or below 1).
    public static func decode(_ data: Data) throws -> [FurnitureItem] {
        guard data.count <= CatalogLimits.maxCatalogFileBytes else {
            throw CatalogError.unreadable("The file is too large.")
        }
        let decoder = JSONDecoder()
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw CatalogError.unreadable("It is not a ScanSpace catalog.")
        }
        guard (1...CatalogLimits.currentSchemaVersion).contains(header.schemaVersion) else {
            throw CatalogError.unsupportedSchemaVersion(header.schemaVersion)
        }
        let file: LossyCatalogFile
        do {
            file = try decoder.decode(LossyCatalogFile.self, from: data)
        } catch {
            throw CatalogError.unreadable("Its list of items is missing or invalid.")
        }

        var seen = Set<UUID>()
        var result: [FurnitureItem] = []
        for element in file.items {
            guard result.count < CatalogLimits.maxItems else { break }
            guard let decoded = element.item, let valid = try? decoded.validated() else { continue }
            guard seen.insert(valid.id).inserted else { continue }
            result.append(withSafePaths(valid))
        }
        return result
    }

    /// Placeholder folder for the path check; only the path rules matter.
    private static let probeCatalog = URL(filePath: "/catalog", directoryHint: .isDirectory)

    private static func withSafePaths(_ item: FurnitureItem) -> FurnitureItem {
        var copy = item
        if let path = copy.modelPath,
           CatalogLayout.resolve(relativePath: path, inCatalog: probeCatalog) == nil {
            copy.modelPath = nil
        }
        if let path = copy.thumbnailPath,
           CatalogLayout.resolve(relativePath: path, inCatalog: probeCatalog) == nil {
            copy.thumbnailPath = nil
        }
        return copy
    }

    private struct CatalogFile: Encodable {
        var schemaVersion: Int
        var items: [FurnitureItem]
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }

    private struct LossyCatalogFile: Decodable {
        var items: [LossyItem]
    }

    /// Decodes to `nil` instead of throwing, so the unkeyed container moves on.
    private struct LossyItem: Decodable {
        var item: FurnitureItem?

        init(from decoder: any Decoder) throws {
            item = try? FurnitureItem(from: decoder)
        }
    }
}
