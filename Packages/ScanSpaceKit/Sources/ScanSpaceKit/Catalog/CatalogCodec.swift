import Foundation

/// JSON encoding of the user's catalog (`catalog.json`): pretty-printed with sorted keys,
/// shape `{"schemaVersion": 1, "items": [...]}`.
///
/// Decoding is lossy on purpose: the file is visible in the Files app, so a single
/// damaged or invalid item is skipped instead of hiding the whole catalog. `decodeFile`
/// also returns the skipped items as they are, so the next save can write them back.
public enum CatalogCodec {
    /// What `catalog.json` holds.
    struct Contents: Sendable {
        var items: [FurnitureItem]
        /// Items this version can't read (damaged by an edit, or written by a newer
        /// version), unchanged. They are never shown.
        var unreadable: [ClaudeJSONValue]

        static let empty = Contents(items: [], unreadable: [])

        /// Without the unreadable entries of item `id`: that item was replaced or deleted.
        func removingUnreadable(id: UUID) -> Contents {
            Contents(items: items, unreadable: unreadable.filter { entry in
                entry["id"]?.stringValue.flatMap(UUID.init(uuidString:)) != id
            })
        }
    }

    /// - Throws: `CatalogError.writeFailed` (e.g. a non-finite number in an item, more
    ///   than `CatalogLimits.maxItems` items).
    public static func encode(_ items: [FurnitureItem]) throws -> Data {
        try encode(Contents(items: items, unreadable: []))
    }

    /// `contents` as `catalog.json`: the items, then the unreadable ones unchanged.
    static func encode(_ contents: Contents) throws -> Data {
        let items = contents.items
        guard items.count <= CatalogLimits.maxItems else { throw CatalogError.tooManyItems }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            return try encoder.encode(CatalogFile(
                schemaVersion: CatalogLimits.currentSchemaVersion,
                items: items.map(CatalogFile.Entry.item) + contents.unreadable.map(CatalogFile.Entry.unreadable)
            ))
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
        try decodeFile(data).items
    }

    /// `decode` plus the items it skips.
    static func decodeFile(_ data: Data) throws -> Contents {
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
        var unreadable: [ClaudeJSONValue] = []
        for element in file.items {
            guard let valid = element.item else {
                if let raw = element.unreadable { unreadable.append(raw) }
                continue
            }
            guard result.count < CatalogLimits.maxItems, seen.insert(valid.id).inserted else { continue }
            result.append(withSafePaths(valid))
        }
        return Contents(items: result, unreadable: unreadable)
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
        enum Entry: Encodable {
            case item(FurnitureItem)
            case unreadable(ClaudeJSONValue)

            func encode(to encoder: any Encoder) throws {
                switch self {
                case .item(let item): try item.encode(to: encoder)
                case .unreadable(let value): try value.encode(to: encoder)
                }
            }
        }

        var schemaVersion: Int
        var items: [Entry]
    }

    private struct VersionHeader: Decodable {
        var schemaVersion: Int
    }

    private struct LossyCatalogFile: Decodable {
        var items: [LossyItem]
    }

    /// Never throws, so the unkeyed container moves on.
    private struct LossyItem: Decodable {
        /// The valid item, else `nil`.
        var item: FurnitureItem?
        /// The JSON object of an item that does not decode or validate. Anything but an
        /// object is no item and is not kept.
        var unreadable: ClaudeJSONValue?

        init(from decoder: any Decoder) throws {
            item = try? FurnitureItem(from: decoder).validated()
            guard item == nil, let raw = try? ClaudeJSONValue(from: decoder), raw.objectValue != nil else { return }
            unreadable = raw
        }
    }
}
