import Foundation

/// Contents of `meta.json` stored in every scan folder.
///
/// The folder name is always `id.uuidString`, so a scan can be located from its
/// metadata alone. `files` lists the top-level file names inside the folder
/// (excluding `meta.json` itself) so that tools outside the app can see what a
/// scan contains.
public struct ScanMeta: Codable, Identifiable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public let id: UUID
    public let kind: ScanKind
    public var name: String
    public let createdAt: Date
    public var modifiedAt: Date
    /// File name (relative to the scan folder) of a thumbnail image, if any.
    public var thumbnailFile: String?
    /// Top-level file names inside the scan folder, sorted, excluding `meta.json`.
    public var files: [String]

    public init(
        id: UUID,
        kind: ScanKind,
        name: String,
        createdAt: Date,
        modifiedAt: Date? = nil,
        thumbnailFile: String? = nil,
        files: [String] = [],
        schemaVersion: Int = ScanMeta.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.kind = kind
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt ?? createdAt
        self.thumbnailFile = thumbnailFile
        self.files = files
    }
}

extension ScanMeta {
    /// Encoder used for `meta.json`. A new instance per call keeps this Sendable-safe.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
