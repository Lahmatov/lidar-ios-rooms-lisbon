import Foundation

// The service boundary of backup and restore (Phase 10, docs/adr/0007). View models take
// these protocols; `BackupExporter` and `BackupImporter` implement them on the real file
// system, tests pass fakes.

// MARK: - Locations

/// The folders backup and restore work in.
public struct BackupLocations: Equatable, Sendable {
    /// The app's Documents folder: `Objects/`, `Rooms/` and `Catalog/` live in it.
    public var documentsURL: URL
    /// A private folder on the same volume as `documentsURL` and outside it (the app
    /// uses Application Support), so staged data is never listed as a scan, never shown
    /// in the Files app and moves into place with a rename.
    public var workURL: URL
    /// Where an exported archive is written before the system exporter takes it.
    public var temporaryURL: URL

    public init(documentsURL: URL, workURL: URL, temporaryURL: URL) {
        self.documentsURL = documentsURL
        self.workURL = workURL
        self.temporaryURL = temporaryURL
    }

    /// Name of the journal file in `workURL`.
    public static let journalFileName = "import-journal.json"
    /// Prefix of an import's staging folder in `workURL`; the import's id follows.
    public static let stagingFolderPrefix = "import-"
    /// Prefix of an export's folder in `temporaryURL`; a UUID follows.
    public static let exportFolderPrefix = "BackupExport-"

    /// The journal of the import that is being committed. It exists exactly from the
    /// moment the first existing file may be moved until the import is finished or
    /// undone; its presence at launch means an import was interrupted.
    public var journalURL: URL {
        workURL.appending(path: Self.journalFileName, directoryHint: .notDirectory)
    }

    /// The staging folder of the import with `id`.
    public func stagingURL(forImport id: UUID) -> URL {
        workURL.appending(path: Self.stagingFolderPrefix + id.uuidString, directoryHint: .isDirectory)
    }

    /// The folder of a scan kind in Documents.
    public func directoryURL(for kind: ScanKind) -> URL {
        documentsURL.appending(path: kind.directoryName, directoryHint: .isDirectory)
    }

    public var catalogURL: URL {
        CatalogLayout.catalogDirectory(inDocuments: documentsURL)
    }
}

// MARK: - Disk space

/// Free space of the volume a folder is on, so "not enough space" is testable.
public protocol DiskSpaceProviding: Sendable {
    /// Bytes that can be written at `url`; `nil` when the system does not say (the
    /// caller then goes ahead and relies on the write errors).
    func availableBytes(at url: URL) -> Int64?
}

/// `DiskSpaceProviding` from the volume's resource values.
///
/// Reads `volumeAvailableCapacityForImportantUsage`, a required-reason API: the app's
/// privacy manifest declares the disk space category with reason E174.1 (checking for
/// enough space before writing a file).
public struct VolumeDiskSpace: DiskSpaceProviding {
    public init() {}

    public func availableBytes(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        // NOTE: "important usage" is 0 on volumes that do not support it (macOS test
        // hosts with some file systems); the plain capacity is the fallback.
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            return important
        }
        return values.volumeAvailableCapacity.map { Int64($0) }
    }
}

extension DiskSpaceProviding {
    /// Throws when writing `byteCount` bytes at `url` would leave less than
    /// `BackupLimits.diskSpaceMarginBytes` free. Does nothing when the free space is
    /// unknown.
    /// - Throws: `BackupError.notEnoughDiskSpace`.
    public func requireSpace(for byteCount: Int64, at url: URL) throws {
        guard let available = availableBytes(at: url) else { return }
        let required = Swift.max(byteCount, 0) + BackupLimits.diskSpaceMarginBytes
        guard available >= required else {
            throw BackupError.notEnoughDiskSpace(requiredBytes: required, availableBytes: available)
        }
    }
}

// MARK: - Progress

/// How far an export or the preparation of an import is. Sent at most about ten times a
/// second, from a background thread.
public struct BackupProgress: Equatable, Sendable {
    public enum Phase: String, Equatable, Sendable {
        /// Listing files and checking the disk space or the archive's directory.
        case preparing
        /// Streaming file data into or out of the archive (checksums are made on the way).
        case copying
        /// Checking the extracted files with the app's codecs and planning the merge.
        case validating
        /// Writing the manifest and the ZIP directory.
        case finishing
    }

    public var phase: Phase
    public var completedBytes: Int64
    public var totalBytes: Int64

    public init(phase: Phase, completedBytes: Int64 = 0, totalBytes: Int64 = 0) {
        self.phase = phase
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }

    /// `0...1`; 0 while the total is unknown.
    public var fraction: Double {
        guard totalBytes > 0 else { return 0 }
        let value = Double(completedBytes) / Double(totalBytes)
        return Swift.min(Swift.max(value, 0), 1)
    }
}

public typealias BackupProgressHandler = @Sendable (BackupProgress) -> Void

// MARK: - Export

/// What to export.
public enum BackupScope: Equatable, Sendable {
    /// Every scan, the catalog and the non-secret settings ("Back up…").
    case everything
    /// One scan ("Export this scan"); see `BackupScopeKind.singleScan`.
    case scan(id: UUID, kind: ScanKind)

    public var kind: BackupScopeKind {
        switch self {
        case .everything: .everything
        case .scan: .singleScan
        }
    }
}

/// Size of an export before it is made.
public struct BackupEstimate: Equatable, Sendable {
    public var fileCount: Int
    public var totalBytes: Int64

    public init(fileCount: Int, totalBytes: Int64) {
        self.fileCount = fileCount
        self.totalBytes = totalBytes
    }
}

/// A finished archive, waiting in the temporary folder for the system exporter.
public struct BackupExportResult: Equatable, Sendable {
    /// The archive: the only file in a folder of its own.
    public var archiveURL: URL
    public var summary: BackupArchiveSummary

    public init(archiveURL: URL, summary: BackupArchiveSummary) {
        self.archiveURL = archiveURL
        self.summary = summary
    }
}

/// Writes backup archives.
///
/// Cancelling: cancel the task that awaits `export`; it throws `BackupError.cancelled`
/// within one chunk and leaves no file behind.
public protocol BackupExporting: Sendable {
    /// Lists what `scope` would export, without reading file contents.
    /// - Throws: `BackupError.sourceUnreadable` (also: the scan no longer exists).
    func estimate(_ scope: BackupScope) async throws -> BackupEstimate

    /// Writes the archive of `scope` into a new folder of `BackupLocations.temporaryURL`.
    /// Checks the free space first, streams every file once (CRC-32 and SHA-256 are made
    /// on the way), writes `manifest.json` last.
    /// - Throws: `BackupError.notEnoughDiskSpace`, `.fileTooLarge`, `.sourceUnreadable`,
    ///   `.limitExceeded`, `.writeFailed`, `.cancelled`.
    func export(_ scope: BackupScope, progress: @escaping BackupProgressHandler) async throws -> BackupExportResult

    /// Deletes an exported archive and its folder (after the system exporter moved or
    /// copied it, or when the user closed the exporter). Never throws.
    func removeExportedArchive(_ result: BackupExportResult) async

    /// Deletes export folders a killed process left in the temporary folder. Blocking;
    /// call it from the launch-time background job.
    func removeStaleExports()
}

// MARK: - Import

/// How an archive is brought in.
public enum BackupImportMode: String, Equatable, Sendable, CaseIterable {
    /// Keeps everything on the device. A scan the device does not have is added. A scan
    /// with the same id is replaced only when the archive's copy is NEWER (the latest
    /// modification date of its files, to the second, is later than that of the
    /// device's copy); otherwise the device's copy stays. Catalog items the device does
    /// not have are added with their files; an item with the same id stays as it is on
    /// the device. Settings are not touched.
    case merge
    /// Replaces all scans, the catalog and the carried settings with the archive's.
    /// Only for whole backups, only after an explicit confirmation; the current data
    /// stays in place until the archive is extracted and checked completely.
    case replaceAll
}

/// What an import will do (before the commit) or did (after it).
public struct BackupImportPlan: Equatable, Sendable {
    public var mode: BackupImportMode
    /// Scans the device does not have yet.
    public var scansAdded: Int
    /// Scans replaced by the archive's copy (merge: the archive's is newer; replace all:
    /// every scan the device had).
    public var scansReplaced: Int
    /// Merge only: scans left as they are on the device (same id, not older).
    public var scansKept: Int
    /// Replace all only: scans on the device that are not in the archive and go away.
    public var scansRemoved: Int
    /// Scans of the archive left out because their `meta.json` (or a room's
    /// `floorplan.json`) is not readable by this app version.
    public var scansSkipped: Int
    public var catalogItemsAdded: Int
    /// Merge only: catalog items left as they are on the device (same id).
    public var catalogItemsKept: Int
    /// Optional files (a layout, the finishes, a plan edit, a draft) left out because
    /// the app's codec refused them.
    public var filesSkipped: Int
    public var replacesSettings: Bool

    public init(
        mode: BackupImportMode,
        scansAdded: Int = 0,
        scansReplaced: Int = 0,
        scansKept: Int = 0,
        scansRemoved: Int = 0,
        scansSkipped: Int = 0,
        catalogItemsAdded: Int = 0,
        catalogItemsKept: Int = 0,
        filesSkipped: Int = 0,
        replacesSettings: Bool = false
    ) {
        self.mode = mode
        self.scansAdded = scansAdded
        self.scansReplaced = scansReplaced
        self.scansKept = scansKept
        self.scansRemoved = scansRemoved
        self.scansSkipped = scansSkipped
        self.catalogItemsAdded = catalogItemsAdded
        self.catalogItemsKept = catalogItemsKept
        self.filesSkipped = filesSkipped
        self.replacesSettings = replacesSettings
    }

    /// `true` when committing changes nothing on the device.
    public var isEmpty: Bool {
        scansAdded == 0 && scansReplaced == 0 && scansRemoved == 0 && catalogItemsAdded == 0 && !replacesSettings
    }
}

/// An archive that was extracted into the staging folder and checked completely. Nothing
/// in Documents has changed yet.
public struct PreparedBackupImport: Equatable, Sendable, Identifiable {
    /// Names the staging folder (`BackupLocations.stagingURL(forImport:)`).
    public var id: UUID
    public var summary: BackupArchiveSummary
    public var plan: BackupImportPlan

    public init(id: UUID, summary: BackupArchiveSummary, plan: BackupImportPlan) {
        self.id = id
        self.summary = summary
        self.plan = plan
    }
}

/// What the launch-time check found.
public enum BackupRecoveryOutcome: Equatable, Sendable {
    /// No journal and no staging folder.
    case nothingToDo
    /// An import was interrupted before its commit began: the staged files were deleted,
    /// the existing data was never touched.
    case removedStagedFiles
    /// An import was interrupted during its commit and has now been completed.
    case completedImport
    /// An import was interrupted during its commit, could not be completed and was
    /// undone: the data is as it was before the import.
    case rolledBack
    /// Neither completing nor undoing worked; the journal stays for the next launch. The
    /// text is a reason for the log, never shown with a path.
    case failed(String)
}

/// Reads backup archives.
///
/// The order is always `inspect` (show what is inside) → `prepareImport` (extract and
/// check everything in the staging folder) → `commit` or `discard`. Only `commit` changes
/// Documents, and it only renames: every file it installs was written and verified
/// before, and a journal written first lets the next launch finish or undo it.
///
/// Cancelling: cancel the task that awaits `prepareImport`; it throws
/// `BackupError.cancelled` and removes its staging folder. `commit` cannot be cancelled.
///
/// `inspect` and `prepareImport` read the archive where it is (no copy) and hold its
/// security scope while they do.
public protocol BackupImporting: Sendable {
    /// Opens the archive, applies every structural rule (container, paths, limits,
    /// manifest against entries) and returns what is inside. Reads no file data except
    /// `manifest.json` and `catalog.json`.
    /// - Throws: `BackupError.readFailed`, `.notABackup`, `.unsupportedVersion`,
    ///   `.unsafeEntry`, `.compressedEntry`, `.limitExceeded`, `.manifestMismatch`.
    func inspect(archiveAt url: URL) async throws -> BackupArchiveSummary

    /// Extracts the archive into a new staging folder, checking every file's size,
    /// CRC-32 and SHA-256, then checks the content with the app's codecs and works out
    /// the plan for `mode`. On any failure the staging folder is removed and Documents
    /// is untouched.
    /// - Throws: everything `inspect` throws, `BackupError.notEnoughDiskSpace`,
    ///   `.sizeMismatch`, `.checksumMismatch`, `.invalidContent`, `.importPending`,
    ///   `.replaceNeedsWholeBackup`, `.writeFailed`, `.cancelled`.
    func prepareImport(
        archiveAt url: URL,
        mode: BackupImportMode,
        progress: @escaping BackupProgressHandler
    ) async throws -> PreparedBackupImport

    /// Moves the prepared data into place. On a failure everything already moved is
    /// moved back and the error is thrown; the data is then as before.
    /// - Returns: what was done.
    /// - Throws: `BackupError.writeFailed`, `.importPending`, `.invalidContent` when the
    ///   staging folder of `prepared` no longer exists.
    func commit(_ prepared: PreparedBackupImport) async throws -> BackupImportPlan

    /// Removes the staging folder of an import that will not be committed. Never throws.
    func discard(_ prepared: PreparedBackupImport) async

    /// `true` when a journal or a staging folder exists: one or two file-system checks,
    /// cheap enough for app launch.
    var hasInterruptedImport: Bool { get }

    /// Finishes or undoes an interrupted import and removes leftover staging folders.
    /// Blocking. Call it at launch, before anything reads `Objects/`, `Rooms/` or
    /// `Catalog/`, and only when `hasInterruptedImport` is `true`.
    func recoverInterruptedImport() -> BackupRecoveryOutcome
}
