import Foundation

/// Writes a ZIP file whose entries are all stored (docs/adr/0007).
///
/// Every local header is written first with a zero checksum and size and patched once
/// the data has been copied, so no data descriptors are needed and every file is read
/// only once.
///
/// The writer does not apply the `BackupArchivePath` rules and does not look for
/// duplicate names; the exporter does both.
public final class StoredZipWriter: ZipArchiveWriting {
    private enum State {
        case open
        /// A write is under way or has failed: the file's contents are unknown.
        case broken
        case closed
    }

    public private(set) var entries: [ZipEntryInfo] = []

    private let handle: FileHandle
    private let zip64OffsetThreshold: Int64
    private let zip64CountThreshold: Int
    private let maxFileBytes: Int64
    private let maxEntryCount: Int
    private var state = State.open
    /// Bytes written so far, which is also where the next record goes.
    private var position: Int64 = 0
    /// Local header offset of each entry, in the order of `entries`.
    private var headerOffsets: [Int64] = []

    /// Creates a new file at `url`.
    /// - Throws: `BackupError.writeFailed` when a file exists there or can't be created.
    public convenience init(url: URL) throws {
        try self.init(
            url: url,
            zip64OffsetThreshold: Int64(ZipFormat.marker32),
            zip64CountThreshold: Int(ZipFormat.marker16)
        )
    }

    /// The thresholds and limits are parameters so tests reach them with small files.
    /// - Parameters:
    ///   - zip64OffsetThreshold: offsets (and a directory size) from here on use ZIP64.
    ///   - zip64CountThreshold: this many entries or more use ZIP64.
    init(
        url: URL,
        zip64OffsetThreshold: Int64,
        zip64CountThreshold: Int,
        maxFileBytes: Int64 = BackupLimits.maxFileBytes,
        maxEntryCount: Int = BackupLimits.maxEntryCount
    ) throws {
        self.zip64OffsetThreshold = zip64OffsetThreshold
        self.zip64CountThreshold = zip64CountThreshold
        self.maxFileBytes = maxFileBytes
        self.maxEntryCount = maxEntryCount
        handle = try ZipFiles.createForWriting(url)
    }

    // MARK: Entries

    @discardableResult
    public func addFile(at sourceURL: URL, path: String, onChunk: ZipChunkHandler) throws -> ZipEntryInfo {
        let name = try checkedName(path)
        let source = try StoredZipWriter.openSource(sourceURL)
        defer { try? source.close() }

        state = .broken
        let headerOffset = position
        try write(localHeader(name: name, crc32: 0, size: 0))
        let copied = try copy(source, fileName: sourceURL.lastPathComponent, onChunk: onChunk)
        try patchLocalHeader(at: headerOffset, crc32: copied.crc32, size: copied.size)
        let entry = record(path: path, size: copied.size, crc32: copied.crc32, headerOffset: headerOffset)
        state = .open
        return entry
    }

    @discardableResult
    public func addData(_ data: Data, path: String) throws -> ZipEntryInfo {
        let name = try checkedName(path)
        let size = Int64(data.count)
        guard size <= maxFileBytes else {
            throw BackupError.fileTooLarge(ZipFiles.fileName(ofEntry: path))
        }
        let crc = CRC32.checksum(data)

        state = .broken
        let headerOffset = position
        try write(localHeader(name: name, crc32: crc, size: size))
        try write(data)
        let entry = record(path: path, size: size, crc32: crc, headerOffset: headerOffset)
        state = .open
        return entry
    }

    // MARK: End

    public func finish() throws {
        try requireOpen()
        state = .broken
        let directoryOffset = position
        try writeDirectory()
        let directorySize = position - directoryOffset
        try write(endRecords(directoryOffset: directoryOffset, directorySize: directorySize))
        do {
            try handle.close()
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
        state = .closed
    }

    public func abandon() {
        guard state != .closed else { return }
        state = .closed
        // The caller deletes the unfinished file, so a failed close has nothing to lose.
        try? handle.close()
    }

    // MARK: Checks

    private func requireOpen() throws {
        guard state == .open else {
            throw BackupError.writeFailed("The backup file can't be written to any more.")
        }
    }

    /// The bytes of a new entry's name, after checking that an entry may be added.
    private func checkedName(_ path: String) throws -> [UInt8] {
        try requireOpen()
        guard entries.count < maxEntryCount else { throw ZipFailure.tooManyEntries }
        let name = Array(path.utf8)
        guard !name.isEmpty else { throw BackupError.unsafeEntry(.emptyPath) }
        guard name.count <= ZipFormat.maxNameBytes else { throw BackupError.unsafeEntry(.tooLong) }
        return name
    }

    /// Opens a regular file. Symbolic links are refused, not followed: they could pull a
    /// file from outside the scan folder into the backup.
    private static func openSource(_ url: URL) throws -> FileHandle {
        let name = url.lastPathComponent
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else {
            throw BackupError.sourceUnreadable("“\(name)” can't be found.")
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else {
            throw BackupError.sourceUnreadable("“\(name)” is not a regular file.")
        }
        do {
            return try FileHandle(forReadingFrom: url)
        } catch {
            throw BackupError.sourceUnreadable("“\(name)” can't be opened.")
        }
    }

    // MARK: Writing

    /// Copies `source` to the archive, chunk by chunk.
    private func copy(
        _ source: FileHandle,
        fileName: String,
        onChunk: ZipChunkHandler
    ) throws -> (size: Int64, crc32: UInt32) {
        var size: Int64 = 0
        var crc: UInt32 = 0
        var isAtEnd = false
        while !isAtEnd {
            // The chunks are autoreleased; without a pool per step a backup of several GB
            // would keep all of them in memory until the job ends.
            isAtEnd = try autoreleasepool { () throws -> Bool in
                let chunk = try StoredZipWriter.readChunk(from: source, fileName: fileName)
                guard !chunk.isEmpty else { return true }
                size += Int64(chunk.count)
                guard size <= maxFileBytes else { throw BackupError.fileTooLarge(fileName) }
                try onChunk(chunk)
                crc = CRC32.update(crc, with: chunk)
                try write(chunk)
                return false
            }
        }
        return (size, crc)
    }

    /// Up to `BackupLimits.chunkBytes`; empty at the end of the file.
    private static func readChunk(from source: FileHandle, fileName: String) throws -> Data {
        do {
            return try source.read(upToCount: BackupLimits.chunkBytes) ?? Data()
        } catch {
            throw BackupError.sourceUnreadable("“\(fileName)” can't be read.")
        }
    }

    private func write(_ data: Data) throws {
        guard !data.isEmpty else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
        position += Int64(data.count)
    }

    /// Fills in the checksum and the sizes of a local header, then returns to the end.
    private func patchLocalHeader(at headerOffset: Int64, crc32: UInt32, size: Int64) throws {
        var fields = ZipRecordBuilder()
        appendChecksumAndSizes(crc32: crc32, size: size, to: &fields)
        let target = headerOffset + Int64(ZipFormat.localHeaderChecksumOffset)
        do {
            try handle.seek(toOffset: UInt64(target))
            try handle.write(contentsOf: fields.data)
            try handle.seek(toOffset: UInt64(position))
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }

    private func record(path: String, size: Int64, crc32: UInt32, headerOffset: Int64) -> ZipEntryInfo {
        let entry = ZipEntryInfo(path: path, size: size, crc32: crc32)
        entries.append(entry)
        headerOffsets.append(headerOffset)
        return entry
    }

    /// Writes the central directory in pieces of about `BackupLimits.chunkBytes`.
    private func writeDirectory() throws {
        var pending = Data()
        for (entry, headerOffset) in zip(entries, headerOffsets) {
            pending.append(directoryHeader(for: entry, headerOffset: headerOffset))
            if pending.count >= BackupLimits.chunkBytes {
                try write(pending)
                pending = Data()
            }
        }
        try write(pending)
    }
}

// MARK: - Records

extension StoredZipWriter {
    private func versionNeeded(headerOffset: Int64) -> UInt16 {
        headerOffset >= zip64OffsetThreshold ? ZipFormat.versionNeededZip64 : ZipFormat.versionNeeded
    }

    /// The fields the local and the central header share, from the flags to the date.
    private func appendCommonFields(to record: inout ZipRecordBuilder) {
        record.uint16(ZipFormat.utf8NamesFlag)
        record.uint16(ZipFormat.storedMethod)
        record.uint16(ZipFormat.dosTime)
        record.uint16(ZipFormat.dosDate)
    }

    /// The checksum and the compressed and uncompressed size, which are equal.
    private func appendChecksumAndSizes(crc32: UInt32, size: Int64, to record: inout ZipRecordBuilder) {
        let size32 = UInt32(clamping: size) // at most `maxFileBytes`, so nothing is cut
        record.uint32(crc32)
        record.uint32(size32)
        record.uint32(size32)
    }

    /// The local header for an entry that starts at the current position, with its name.
    private func localHeader(name: [UInt8], crc32: UInt32, size: Int64) -> Data {
        var record = ZipRecordBuilder()
        record.uint32(ZipFormat.localHeaderSignature)
        record.uint16(versionNeeded(headerOffset: position))
        appendCommonFields(to: &record)
        appendChecksumAndSizes(crc32: crc32, size: size, to: &record)
        record.uint16(UInt16(clamping: name.count))
        record.uint16(0) // extra field length
        record.bytes(name)
        return record.data
    }

    private func directoryHeader(for entry: ZipEntryInfo, headerOffset: Int64) -> Data {
        let name = Array(entry.path.utf8)
        let version = versionNeeded(headerOffset: headerOffset)
        var extra = ZipRecordBuilder()
        var offset32 = UInt32(clamping: headerOffset)
        if headerOffset >= zip64OffsetThreshold {
            offset32 = ZipFormat.marker32
            extra.uint16(ZipFormat.zip64ExtraID)
            extra.uint16(8) // length of the one value that follows
            extra.uint64(UInt64(headerOffset))
        }

        var record = ZipRecordBuilder()
        record.uint32(ZipFormat.directoryHeaderSignature)
        record.uint16((ZipFormat.unixHost << 8) | version)
        record.uint16(version)
        appendCommonFields(to: &record)
        appendChecksumAndSizes(crc32: entry.crc32, size: entry.size, to: &record)
        record.uint16(UInt16(clamping: name.count))
        record.uint16(UInt16(clamping: extra.data.count))
        record.uint16(0) // comment length
        record.uint16(0) // disk the entry starts on
        record.uint16(0) // internal attributes
        record.uint32(ZipFormat.regularFileAttributes)
        record.uint32(offset32)
        record.bytes(name)
        record.bytes(Array(extra.data))
        return record.data
    }

    /// The end record, preceded by the ZIP64 records when a value needs them. All
    /// overflowing fields of the classic record then hold their markers.
    private func endRecords(directoryOffset: Int64, directorySize: Int64) -> Data {
        let needsZip64 = entries.count >= zip64CountThreshold
            || directoryOffset >= zip64OffsetThreshold
            || directorySize >= zip64OffsetThreshold
        var record = ZipRecordBuilder()
        if needsZip64 {
            appendZip64EndRecords(directoryOffset: directoryOffset, directorySize: directorySize, to: &record)
        }
        let count16 = needsZip64 ? ZipFormat.marker16 : UInt16(clamping: entries.count)
        record.uint32(ZipFormat.endRecordSignature)
        record.uint16(0) // this disk
        record.uint16(0) // disk of the directory
        record.uint16(count16)
        record.uint16(count16)
        record.uint32(needsZip64 ? ZipFormat.marker32 : UInt32(clamping: directorySize))
        record.uint32(needsZip64 ? ZipFormat.marker32 : UInt32(clamping: directoryOffset))
        record.uint16(0) // comment length
        return record.data
    }

    private func appendZip64EndRecords(
        directoryOffset: Int64,
        directorySize: Int64,
        to record: inout ZipRecordBuilder
    ) {
        let count = UInt64(entries.count)
        record.uint32(ZipFormat.zip64EndRecordSignature)
        record.uint64(UInt64(ZipFormat.zip64EndRecordBytes - ZipFormat.zip64EndRecordPrefixBytes))
        record.uint16((ZipFormat.unixHost << 8) | ZipFormat.versionNeededZip64)
        record.uint16(ZipFormat.versionNeededZip64)
        record.uint32(0) // this disk
        record.uint32(0) // disk of the directory
        record.uint64(count)
        record.uint64(count)
        record.uint64(UInt64(directorySize))
        record.uint64(UInt64(directoryOffset))

        record.uint32(ZipFormat.zip64LocatorSignature)
        record.uint32(0) // disk of the ZIP64 end record
        record.uint64(UInt64(directoryOffset + directorySize))
        record.uint32(1) // number of disks
    }
}
