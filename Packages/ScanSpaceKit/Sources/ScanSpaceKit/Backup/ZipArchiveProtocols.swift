import Foundation

// The container layer of a backup (Phase 10, docs/adr/0007): a ZIP file whose entries
// are all STORED. The protocols are here so the export and import engine can be written
// and tested against them; the implementations are `StoredZipWriter` and
// `StoredZipReader` in `Backup/Zip/`.
//
// Neither protocol is `Sendable`: a writer or reader is created, used and released
// inside one blocking job (`BlockingWork.run`).

/// One entry of a ZIP archive as its central directory describes it.
public struct ZipEntryInfo: Equatable, Sendable {
    /// The entry's name, e.g. `Rooms/<UUID>/floorplan.json`. Not yet checked against
    /// `BackupArchivePath`.
    public var path: String
    /// Size of the data in bytes (stored: the same compressed and uncompressed).
    public var size: Int64
    /// CRC-32 (IEEE 802.3, as ZIP uses it) of the data.
    public var crc32: UInt32
    /// Offset of the entry's local header from the start of the file. Set by the reader;
    /// 0 for an entry a writer just reported.
    public var localHeaderOffset: Int64

    public init(path: String, size: Int64, crc32: UInt32, localHeaderOffset: Int64 = 0) {
        self.path = path
        self.size = size
        self.crc32 = crc32
        self.localHeaderOffset = localHeaderOffset
    }
}

/// Called with every chunk of file data that passes through a writer or reader, in
/// order. The engine hashes the chunk, reports progress and throws
/// `BackupError.cancelled` to stop.
public typealias ZipChunkHandler = (Data) throws -> Void

/// Writes a stored-only ZIP file, one entry after the other, never holding more than
/// `BackupLimits.chunkBytes` of file data in memory.
public protocol ZipArchiveWriting: AnyObject {
    /// Entries added so far, in order.
    var entries: [ZipEntryInfo] { get }

    /// Streams the regular file at `sourceURL` into the archive as the entry `path`.
    /// The size and CRC-32 are taken from the bytes actually read, so a file that changes
    /// while it is read still gives a consistent entry.
    /// - Throws: `BackupError.fileTooLarge` (with the file's name) above
    ///   `BackupLimits.maxFileBytes`, `.sourceUnreadable` when the file is not a
    ///   regular file or cannot be read, `.limitExceeded` for too many entries,
    ///   `.writeFailed`, and whatever `onChunk` throws. After a throw the writer must
    ///   not be used again (delete the unfinished archive).
    @discardableResult
    func addFile(at sourceURL: URL, path: String, onChunk: ZipChunkHandler) throws -> ZipEntryInfo

    /// Adds a small entry from memory (`manifest.json`, `settings.json`).
    @discardableResult
    func addData(_ data: Data, path: String) throws -> ZipEntryInfo

    /// Writes the central directory (ZIP64 records when an offset or the entry count
    /// needs them) and closes the file.
    /// - Throws: `BackupError.writeFailed`.
    func finish() throws

    /// Closes the file without finishing it. Safe to call after a throw and twice.
    func abandon()
}

/// Reads a stored-only ZIP file that is hostile input.
///
/// Opening it parses the central directory and refuses the whole archive unless every
/// entry is a stored, unencrypted, regular file whose name is valid UTF-8, whose sizes
/// agree (compressed, uncompressed, local header) and whose data lies inside the file
/// without overlapping another entry; the entry count and the sum of sizes are within
/// `BackupLimits`, and the sum of sizes is not larger than the file itself.
public protocol ZipArchiveReading: AnyObject {
    /// Every entry, in central-directory order.
    var entries: [ZipEntryInfo] { get }
    /// Size of the archive file in bytes.
    var archiveByteCount: Int64 { get }

    /// The data of a small entry, CRC-32 checked.
    /// - Throws: `BackupError.limitExceeded` when the entry is larger than `maxBytes`,
    ///   `.sizeMismatch`, `.checksumMismatch` (with the entry's file name), `.readFailed`.
    func readData(of entry: ZipEntryInfo, maxBytes: Int) throws -> Data

    /// Streams an entry into a new file at `destinationURL` (its folder must exist; the
    /// file must not). The size and the CRC-32 are checked; on any failure the partly
    /// written file is removed.
    /// - Throws: `BackupError.sizeMismatch`, `.checksumMismatch`, `.readFailed`,
    ///   `.writeFailed`, and whatever `onChunk` throws.
    func extract(_ entry: ZipEntryInfo, to destinationURL: URL, onChunk: ZipChunkHandler) throws

    /// Closes the file. Safe to call twice.
    func close()
}
