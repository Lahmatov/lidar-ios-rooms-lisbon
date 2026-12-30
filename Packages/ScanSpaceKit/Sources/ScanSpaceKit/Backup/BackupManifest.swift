import Foundation

/// What an archive holds: everything, or one scan with what it needs.
public enum BackupScopeKind: String, Codable, Sendable {
    /// All scans, the catalog and the non-secret settings.
    case everything
    /// One scan. For a room also the user's catalog items its layouts refer to (with
    /// their models and thumbnails), so the furniture is not "missing" after an import.
    /// Never the settings.
    case singleScan
}

/// One file of an archive, as `manifest.json` lists it.
public struct BackupFileEntry: Codable, Equatable, Sendable {
    /// The entry's path in the archive (`BackupArchivePath` rules), e.g.
    /// `Rooms/<UUID>/floorplan.json`.
    public var path: String
    /// Size in bytes.
    public var size: Int64
    /// SHA-256 of the file's bytes: 64 lower-case hexadecimal digits.
    public var sha256: String
    /// The file's modification date when it was exported, in whole seconds. Restored on
    /// import; the newest date of a scan's files decides "newer" in a merge.
    public var modifiedAt: Date

    public init(path: String, size: Int64, sha256: String, modifiedAt: Date) {
        self.path = path
        self.size = size
        self.sha256 = sha256
        self.modifiedAt = BackupManifest.wholeSeconds(modifiedAt)
    }
}

/// `manifest.json`: the last entry of every archive. It describes every other entry and
/// nothing about the device or the user beyond their own content.
public struct BackupManifest: Codable, Equatable, Sendable {
    /// `BackupFormat.currentVersion` when written.
    public var formatVersion: Int
    /// Marketing version and build of the app that wrote the archive, e.g. `0.1.0 (1)`.
    public var appVersion: String
    /// When the export started, in whole seconds.
    public var createdAt: Date
    public var scope: BackupScopeKind
    /// Every entry except `manifest.json` itself, sorted by `path`.
    public var files: [BackupFileEntry]

    public init(
        formatVersion: Int = BackupFormat.currentVersion,
        appVersion: String,
        createdAt: Date,
        scope: BackupScopeKind,
        files: [BackupFileEntry]
    ) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.createdAt = BackupManifest.wholeSeconds(createdAt)
        self.scope = scope
        self.files = files.sorted { $0.path < $1.path }
    }

    /// Sum of the listed file sizes; sizes below zero count as zero.
    public var totalBytes: Int64 {
        files.reduce(Int64(0)) { $0 + Swift.max($1.size, 0) }
    }

    /// `date` cut to whole seconds, so a value survives the ISO 8601 round trip unchanged.
    public static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

/// JSON form of `BackupManifest`: pretty-printed, sorted keys, ISO 8601 dates, so a
/// person can read it on a Mac.
public enum BackupManifestCodec {
    private struct VersionHeader: Decodable {
        var formatVersion: Int
    }

    /// - Throws: `BackupError.writeFailed`, `.limitExceeded` (too many files, a manifest
    ///   above `BackupLimits.maxManifestBytes`).
    public static func encode(_ manifest: BackupManifest) throws -> Data {
        guard manifest.files.count < BackupLimits.maxEntryCount else {
            throw BackupError.limitExceeded("It holds too many files.")
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data: Data
        do {
            data = try encoder.encode(manifest)
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
        guard data.count <= BackupLimits.maxManifestBytes else {
            throw BackupError.limitExceeded("Its list of files is too long.")
        }
        return data
    }

    /// Decodes and checks the manifest's own shape: version, file count, and for every
    /// file a non-negative size within `BackupLimits.maxFileBytes`, a well-formed SHA-256
    /// and a path that is listed once. It does not compare the manifest with the
    /// archive's entries and does not apply `BackupArchivePath`; the importer does both.
    /// - Throws: `BackupError.notABackup`, `.unsupportedVersion` (above the current
    ///   version, or below 1), `.limitExceeded`, `.unsafeEntry(.duplicate)`.
    public static func decode(_ data: Data) throws -> BackupManifest {
        guard data.count <= BackupLimits.maxManifestBytes else {
            throw BackupError.limitExceeded("Its list of files is too long.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let header: VersionHeader
        do {
            header = try decoder.decode(VersionHeader.self, from: data)
        } catch {
            throw BackupError.notABackup("Its manifest can't be read.")
        }
        guard (1...BackupFormat.currentVersion).contains(header.formatVersion) else {
            throw BackupError.unsupportedVersion(header.formatVersion)
        }
        let manifest: BackupManifest
        do {
            manifest = try decoder.decode(BackupManifest.self, from: data)
        } catch {
            throw BackupError.notABackup("Its manifest can't be read.")
        }
        try validate(manifest)
        return manifest
    }

    private static func validate(_ manifest: BackupManifest) throws {
        guard manifest.files.count < BackupLimits.maxEntryCount else {
            throw BackupError.limitExceeded("It holds too many files.")
        }
        var seen = Set<String>()
        var total: Int64 = 0
        for file in manifest.files {
            guard file.size >= 0, file.size <= BackupLimits.maxFileBytes else {
                throw BackupError.limitExceeded("One of its files is too large.")
            }
            guard isSHA256(file.sha256) else {
                throw BackupError.notABackup("Its manifest holds an invalid checksum.")
            }
            guard seen.insert(file.path).inserted else {
                throw BackupError.unsafeEntry(.duplicate)
            }
            total += file.size
            guard total <= BackupLimits.maxTotalBytes else {
                throw BackupError.limitExceeded("Its files are too large in total.")
            }
        }
    }

    /// `true` for exactly 64 lower-case hexadecimal digits.
    public static func isSHA256(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard scalars.count == 64 else { return false }
        for scalar in scalars {
            let isDigit = scalar.value >= 48 && scalar.value <= 57
            let isLowerHex = scalar.value >= 97 && scalar.value <= 102
            if !isDigit && !isLowerHex { return false }
        }
        return true
    }
}

/// What the import screen shows about an archive before anything is imported.
public struct BackupArchiveSummary: Equatable, Sendable {
    public var formatVersion: Int
    public var appVersion: String
    public var createdAt: Date
    public var scope: BackupScopeKind
    public var objectScanCount: Int
    public var roomScanCount: Int
    /// Layout files of all rooms (`Rooms/<UUID>/layouts/*.json`).
    public var layoutCount: Int
    /// Catalog items with a 3D model file (`Catalog/<UUID>/model.usdz`).
    public var furnitureModelCount: Int
    /// Items in the archive's `catalog.json`; `nil` when it has none or it was not read.
    public var catalogItemCount: Int?
    public var includesSettings: Bool
    public var fileCount: Int
    public var totalBytes: Int64

    public init(
        formatVersion: Int,
        appVersion: String,
        createdAt: Date,
        scope: BackupScopeKind,
        objectScanCount: Int,
        roomScanCount: Int,
        layoutCount: Int,
        furnitureModelCount: Int,
        catalogItemCount: Int? = nil,
        includesSettings: Bool,
        fileCount: Int,
        totalBytes: Int64
    ) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.createdAt = createdAt
        self.scope = scope
        self.objectScanCount = objectScanCount
        self.roomScanCount = roomScanCount
        self.layoutCount = layoutCount
        self.furnitureModelCount = furnitureModelCount
        self.catalogItemCount = catalogItemCount
        self.includesSettings = includesSettings
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }

    /// The counts that follow from the manifest's paths alone. Paths that break the
    /// `BackupArchivePath` rules are not counted (the importer refuses such an archive
    /// before it shows a summary).
    public init(manifest: BackupManifest) {
        var objectIDs = Set<UUID>()
        var roomIDs = Set<UUID>()
        var layouts = 0
        var models = 0
        var hasSettings = false
        for file in manifest.files {
            guard let parsed = try? BackupArchivePath(file.path) else { continue }
            switch parsed.location {
            case .manifest:
                break
            case .settings:
                hasSettings = true
            case .scanFile(let kind, let id, let relative):
                if kind == .object { objectIDs.insert(id) } else { roomIDs.insert(id) }
                let isLayout = kind == .room && relative.count == 2
                    && relative[0] == RoomScanLayout.layoutsDirectoryName
                    && relative[1].hasSuffix(".json")
                if isLayout { layouts += 1 }
            case .catalogFile:
                break
            case .catalogItemFile(_, let name):
                if name == CatalogLayout.modelFileName { models += 1 }
            }
        }
        self.init(
            formatVersion: manifest.formatVersion,
            appVersion: manifest.appVersion,
            createdAt: manifest.createdAt,
            scope: manifest.scope,
            objectScanCount: objectIDs.count,
            roomScanCount: roomIDs.count,
            layoutCount: layouts,
            furnitureModelCount: models,
            includesSettings: hasSettings,
            fileCount: manifest.files.count,
            totalBytes: manifest.totalBytes
        )
    }
}
