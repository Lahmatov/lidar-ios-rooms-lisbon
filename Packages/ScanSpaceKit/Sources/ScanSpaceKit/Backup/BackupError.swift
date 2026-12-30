import Foundation

/// Why one entry of an archive is not acceptable. Every case is a separate refusal, so
/// each hostile-archive test can name the rule it exercises.
public enum BackupEntryProblem: String, Equatable, Sendable, CaseIterable {
    /// The name is empty.
    case emptyPath
    /// The name is not valid UTF-8.
    case notUTF8
    /// Starts with `/` (or holds a drive or volume separator `:`).
    case absolutePath
    /// A `..` component.
    case parentTraversal
    /// A `.` or an empty component (`a//b`, a trailing `/`).
    case emptyComponent
    /// A backslash: a path separator on other systems.
    case backslash
    /// A control character (including NUL) in the name.
    case controlCharacter
    /// Longer than `BackupLimits.maxPathBytes` or a component above `maxComponentBytes`.
    case tooLong
    /// More components than `BackupLimits.maxPathDepth`.
    case tooDeep
    /// The first component is not in `BackupFormat.allowedTopLevelNames`.
    case unknownTopLevel
    /// A known top-level name with a shape the layout does not allow (`manifest.json/x`,
    /// `Rooms/not-a-uuid/...`, `Catalog/<UUID>/other.bin`, a file directly in `Objects/`).
    case notAllowedHere
    /// A hidden file or folder other than a room's layout draft.
    case hiddenFile
    /// The same path twice.
    case duplicate
    /// Two paths that differ only in letter case or Unicode normalisation.
    case caseCollision
    /// One path is a file and another uses it as a folder.
    case fileDirectoryConflict
    /// A symbolic link (or any entry that is not a regular file).
    case symbolicLink
    /// A directory entry. The app never writes them; folders exist through their files.
    case directoryEntry
    /// The entry is encrypted.
    case encrypted
}

/// Everything that can go wrong while exporting, inspecting or importing a backup.
///
/// Messages are for the user and never contain a full path: a file is named by its last
/// path component at most.
public enum BackupError: Error, Equatable, Sendable, LocalizedError {
    /// The user cancelled. Never shown as an error.
    case cancelled
    case notEnoughDiskSpace(requiredBytes: Int64, availableBytes: Int64)
    /// A single file of `BackupLimits.maxFileBytes` or more; the text is its file name.
    case fileTooLarge(String)
    /// A file that should be exported could not be read; the text is a reason.
    case sourceUnreadable(String)
    case writeFailed(String)
    /// The archive could not be read from where it is stored (also: still in the cloud).
    case readFailed(String)
    /// Not a ZIP file, a damaged ZIP directory, or no usable `manifest.json`.
    case notABackup(String)
    /// The archive was written by a newer app version.
    case unsupportedVersion(Int)
    case unsafeEntry(BackupEntryProblem)
    /// An entry is compressed. Only stored entries are accepted, so an archive can never
    /// unpack to more than its own size.
    case compressedEntry
    /// A count or size limit of `BackupLimits`; the text names it.
    case limitExceeded(String)
    /// An entry's data is not as long as the directory or the manifest says; the text is
    /// the file name.
    case sizeMismatch(String)
    /// An entry's CRC-32 or SHA-256 does not match; the text is the file name.
    case checksumMismatch(String)
    /// The manifest and the entries disagree (a file listed but absent, or present but
    /// not listed); the text is a reason.
    case manifestMismatch(String)
    /// The archive is intact but nothing in it can be imported; the text is a reason.
    case invalidContent(String)
    /// An earlier import was interrupted and has not been finished or undone yet.
    case importPending
    /// "Replace all" was asked for an archive that holds a single scan.
    case replaceNeedsWholeBackup

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Cancelled."
        case .notEnoughDiskSpace(let required, let available):
            let need = BackupError.megabytes(required)
            let free = BackupError.megabytes(available)
            return "Not enough free space on this iPhone. About \(need) MB are needed and \(free) MB are free."
        case .fileTooLarge(let name):
            return "“\(name)” is 4 GB or larger, which a backup can't hold. Remove or export that file separately, then try again."
        case .sourceUnreadable(let reason):
            return "A file couldn't be read for the backup. \(reason)"
        case .writeFailed(let reason):
            return "The backup couldn't be written. \(reason)"
        case .readFailed(let reason):
            return "The backup file couldn't be opened. If it is stored in a cloud folder, download it first. \(reason)"
        case .notABackup(let reason):
            return "This file is not a ScanSpace backup. \(reason)"
        case .unsupportedVersion(let version):
            return "This backup was made by a newer version of ScanSpace (format \(version)). Update ScanSpace to restore it."
        case .unsafeEntry, .compressedEntry:
            return "This file is not a ScanSpace backup, or it was changed after it was made. Nothing was imported."
        case .limitExceeded(let what):
            return "This backup is too large to import. \(what)"
        case .sizeMismatch(let name), .checksumMismatch(let name):
            return "The backup is damaged (“\(name)” does not match its checksum). Nothing was imported."
        case .manifestMismatch(let reason):
            return "The backup is incomplete or was changed after it was made. \(reason) Nothing was imported."
        case .invalidContent(let reason):
            return "Nothing in this backup can be imported. \(reason)"
        case .importPending:
            return "An earlier import has not finished. Close and reopen ScanSpace, then try again."
        case .replaceNeedsWholeBackup:
            return "This file holds a single scan, so it can only be merged."
        }
    }

    /// Whole megabytes, rounded up, never negative.
    static func megabytes(_ bytes: Int64) -> Int64 {
        let bytesPerMegabyte: Int64 = 1024 * 1024
        guard bytes > 0 else { return 0 }
        return (bytes + bytesPerMegabyte - 1) / bytesPerMegabyte
    }
}
