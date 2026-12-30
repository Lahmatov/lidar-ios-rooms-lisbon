import Foundation

// Backup through the Files app (Phase 10, docs/adr/0007).
//
// With a free Apple ID there is no iCloud, and deleting the app deletes everything. A
// backup is ONE archive file the user saves wherever the system file exporter or the
// share sheet lets them. This file holds the constants of the format; the manifest is in
// `BackupManifest.swift`, the path rules in `BackupArchivePath.swift`, the errors in
// `BackupError.swift` and the service protocols in `BackupServices.swift`.
//
// Container: a ZIP file in which every entry is STORED (compression method 0), so a Mac
// opens it with a double click and the app can stream it without a decompressor.
//
// ```
// Objects/<UUID>/...        every object scan folder (see `BackupContentRules`)
// Rooms/<UUID>/...          every room scan folder: plan, layouts, draft, finishes, plan edit
// Catalog/catalog.json      the user's furniture items
// Catalog/<UUID>/model.usdz, thumbnail.jpg
// settings.json             non-secret settings (`BackupSettingsSnapshot`); whole backups only
// manifest.json             `BackupManifest`; always the LAST entry
// ```
//
// Never in a backup: the Claude API key (Keychain) and the AI data-sharing consent. The
// engine has no access to either: it gets no `SecretStore`, and `BackupSettingsSnapshot`
// has no field for the consent.

/// Names and the version of the backup archive.
public enum BackupFormat {
    /// Version of the archive layout and of `manifest.json`. An archive with a higher
    /// version is refused (`BackupError.unsupportedVersion`); raise it for a change an
    /// older app could not read.
    public static let currentVersion = 1
    public static let fileExtension = "zip"
    public static let manifestPath = "manifest.json"
    public static let settingsPath = "settings.json"
    public static let objectsDirectoryName = ScanKind.object.directoryName
    public static let roomsDirectoryName = ScanKind.room.directoryName
    public static let catalogDirectoryName = CatalogLayout.directoryName

    /// The only names an archive may have at its top level. Anything else (also what
    /// other ZIP tools add, such as `__MACOSX`) makes the archive invalid.
    public static let allowedTopLevelNames: Set<String> = [
        manifestPath, settingsPath, objectsDirectoryName, roomsDirectoryName, catalogDirectoryName,
    ]

    /// The scan kind stored under a top-level directory name; `nil` for the others.
    public static func scanKind(forTopLevelName name: String) -> ScanKind? {
        ScanKind.allCases.first { $0.directoryName == name }
    }
}

/// Limits of a backup archive. An archive is hostile input: every limit is checked
/// before the data it guards is read or written.
public enum BackupLimits {
    /// Most entries of an archive, `manifest.json` included.
    public static let maxEntryCount = 100_000
    /// Largest `manifest.json`, in bytes.
    public static let maxManifestBytes = 64 * 1024 * 1024
    /// Largest `settings.json`, in bytes.
    public static let maxSettingsBytes = 256 * 1024
    /// Largest single file, in bytes. Entry sizes are stored in the ZIP's 32-bit fields
    /// (ZIP64 is used only for offsets and the entry count), so a file of 4 GiB or more
    /// is refused with `BackupError.fileTooLarge` instead of being written.
    public static let maxFileBytes: Int64 = 0xFFFF_FFFE
    /// Largest sum of all entry sizes, in bytes.
    public static let maxTotalBytes: Int64 = 64 * 1024 * 1024 * 1024
    /// Longest entry path, in UTF-8 bytes.
    public static let maxPathBytes = 512
    /// Longest single path component, in UTF-8 bytes (the file-system limit).
    public static let maxComponentBytes = 255
    /// Deepest entry path, in components (`Objects/<UUID>/Images/IMG_0001.HEIC` has 4).
    public static let maxPathDepth = 8
    /// Free space that must remain after an export or an import, in bytes.
    public static let diskSpaceMarginBytes: Int64 = 200 * 1024 * 1024
    /// Bytes read and written per step while streaming; also the most file data held in
    /// memory at once.
    public static let chunkBytes = 1024 * 1024
}

/// What goes into a backup and what stays out, by name. Pure, so the exporter and the
/// tests agree.
public enum BackupContentRules {
    /// Top-level names of a scan folder that are never exported: Object Capture's
    /// checkpoint is a resume cache that can be larger than the photos.
    public static let excludedScanTopLevelNames: Set<String> = [ObjectScanLayout.checkpointDirectoryName]

    /// The only hidden file that is exported: the autosaved layout draft of a room.
    public static let allowedHiddenFileNames: Set<String> = [RoomScanLayout.layoutDraftFileName]

    /// Whether the file with `components` (relative to its scan folder, at least one)
    /// belongs in a backup. Left out: the excluded top-level names, in-progress models
    /// (`ModelInstaller.isPartialFileName`) and hidden files other than the layout draft
    /// at the top of a room scan.
    public static func includesScanFile(components: [String], kind: ScanKind) -> Bool {
        guard let first = components.first, let last = components.last else { return false }
        if excludedScanTopLevelNames.contains(first) { return false }
        if ModelInstaller.isPartialFileName(last) { return false }
        for (index, component) in components.enumerated() where isHiddenName(component) {
            let isDraft = kind == .room && components.count == 1 && index == 0
                && allowedHiddenFileNames.contains(component)
            if !isDraft { return false }
        }
        return true
    }

    /// Whether the file system hides `component`. Compared as a byte: a combining mark after
    /// the dot joins it to one `Character`, and `hasPrefix(".")` would then say no.
    static func isHiddenName(_ component: String) -> Bool {
        component.utf8.first == UInt8(ascii: ".")
    }

    /// The only file names allowed inside `Catalog/<UUID>/`.
    public static let catalogItemFileNames: Set<String> = [CatalogLayout.modelFileName, CatalogLayout.thumbnailFileName]
}
