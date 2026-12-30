import Foundation

// Parsing and checking the directory of a hostile archive. The order is fixed: find the
// end record, check where the directory lies, read its entries one by one, then compare
// each entry with its local header. The first broken rule refuses the whole file, and
// every size is checked before memory is reserved or data is read for it.

extension StoredZipReader {
    /// The checked contents of an archive.
    struct Directory {
        /// In central-directory order.
        let entries: [ZipEntryInfo]
        /// Where each entry's data starts, by the offset of its local header.
        let dataOffsets: [Int64: Int64]

        init(reading file: ZipFileSource) throws {
            let location = try DirectoryLocation(reading: file)
            let entries = try Directory.readEntries(of: file, at: location)
            dataOffsets = try Directory.checkLocalHeaders(of: entries, in: file, directoryOffset: location.offset)
            self.entries = entries
        }
    }

    /// Where the central directory is, from the records at the end of the file.
    struct DirectoryLocation {
        private(set) var entryCount: Int64
        private(set) var size: Int64
        private(set) var offset: Int64

        init(reading file: ZipFileSource) throws {
            let end = try EndRecord(findingIn: file)
            entryCount = Int64(end.entryCount)
            size = Int64(end.directorySize)
            offset = Int64(end.directoryOffset)
            var directoryEnd = end.recordOffset
            if let zip64 = try Zip64EndRecord(before: end, in: file) {
                entryCount = zip64.entryCount
                size = zip64.directorySize
                offset = zip64.directoryOffset
                directoryEnd = zip64.recordOffset
            } else if end.hasMarker {
                throw ZipFailure.damaged
            }

            guard entryCount <= Int64(BackupLimits.maxEntryCount) else { throw ZipFailure.tooManyEntries }
            guard size <= ZipFormat.maxDirectoryBytes else { throw ZipFailure.directoryTooLong }
            // Our writer leaves no gap between the directory and the end records.
            guard offset + size == directoryEnd else { throw ZipFailure.damaged }
            guard entryCount * Int64(ZipFormat.directoryHeaderBytes) <= size else { throw ZipFailure.damaged }
        }
    }
}

// MARK: - End records

/// The classic end of central directory record.
private struct EndRecord {
    /// Where the record starts in the file.
    let recordOffset: Int64
    let entryCount: UInt16
    let directorySize: UInt32
    let directoryOffset: UInt32

    var hasMarker: Bool {
        entryCount == ZipFormat.marker16
            || directorySize == ZipFormat.marker32
            || directoryOffset == ZipFormat.marker32
    }

    /// Searches backwards through the only part of a file that can hold the record: its
    /// fixed part plus the longest comment.
    init(findingIn file: ZipFileSource) throws {
        let longest = Int64(ZipFormat.endRecordBytes + ZipFormat.maxCommentBytes)
        let tailCount = Int(min(file.byteCount, longest))
        guard tailCount >= ZipFormat.endRecordBytes else { throw ZipFailure.incomplete }
        let tailOffset = file.byteCount - Int64(tailCount)
        let tail = try file.bytes(at: tailOffset, count: tailCount)
        var index = tailCount - ZipFormat.endRecordBytes
        while index >= 0, !EndRecord.isRecord(at: index, in: tail) {
            index -= 1
        }
        guard index >= 0 else { throw ZipFailure.incomplete }

        var cursor = ZipByteCursor(tail, at: index + 4)
        let disk = try cursor.uint16()
        let directoryDisk = try cursor.uint16()
        let entriesOnDisk = try cursor.uint16()
        entryCount = try cursor.uint16()
        directorySize = try cursor.uint32()
        directoryOffset = try cursor.uint32()
        recordOffset = tailOffset + Int64(index)
        guard disk == 0, directoryDisk == 0, entriesOnDisk == entryCount else {
            throw ZipFailure.foreignFeature
        }
    }

    /// The signature, with a comment that ends exactly where the file does. Anything else
    /// is a chance match inside a comment or in file data.
    private static func isRecord(at index: Int, in tail: [UInt8]) -> Bool {
        // The first byte rules out nearly every position without reading a field.
        guard tail[index] == UInt8(truncatingIfNeeded: ZipFormat.endRecordSignature) else { return false }
        var signature = ZipByteCursor(tail, at: index)
        guard (try? signature.uint32()) == ZipFormat.endRecordSignature else { return false }
        var comment = ZipByteCursor(tail, at: index + ZipFormat.endRecordBytes - 2)
        guard let length = try? comment.uint16() else { return false }
        return Int(length) == comment.remaining
    }
}

/// The ZIP64 end record, for archives beyond 4 GiB or 65,535 entries.
private struct Zip64EndRecord {
    let recordOffset: Int64
    let entryCount: Int64
    let directorySize: Int64
    let directoryOffset: Int64

    /// `nil` when there is no ZIP64 locator in front of the classic record.
    init?(before end: EndRecord, in file: ZipFileSource) throws {
        let locatorOffset = end.recordOffset - Int64(ZipFormat.zip64LocatorBytes)
        guard locatorOffset >= 0 else { return nil }
        var locator = ZipByteCursor(try file.bytes(at: locatorOffset, count: ZipFormat.zip64LocatorBytes))
        guard try locator.uint32() == ZipFormat.zip64LocatorSignature else { return nil }
        let recordDisk = try locator.uint32()
        recordOffset = try locator.int64()
        let diskCount = try locator.uint32()
        guard recordDisk == 0, diskCount <= 1 else { throw ZipFailure.foreignFeature }
        guard recordOffset + Int64(ZipFormat.zip64EndRecordBytes) <= locatorOffset else { throw ZipFailure.damaged }

        var record = ZipByteCursor(try file.bytes(at: recordOffset, count: ZipFormat.zip64EndRecordBytes))
        guard try record.uint32() == ZipFormat.zip64EndRecordSignature else { throw ZipFailure.damaged }
        let recordSize = try record.int64()
        guard recordOffset + Int64(ZipFormat.zip64EndRecordPrefixBytes) + recordSize == locatorOffset else {
            throw ZipFailure.damaged
        }
        _ = try record.take(4) // versions
        let disk = try record.uint32()
        let directoryDisk = try record.uint32()
        let entriesOnDisk = try record.int64()
        entryCount = try record.int64()
        directorySize = try record.int64()
        directoryOffset = try record.int64()
        guard disk == 0, directoryDisk == 0, entriesOnDisk == entryCount else { throw ZipFailure.foreignFeature }
        guard agrees(with: end) else { throw ZipFailure.damaged }
    }

    /// Every classic field holds its marker or the same value, so no other ZIP tool can
    /// see a different directory in this file than we do.
    private func agrees(with end: EndRecord) -> Bool {
        let isCountEqual = end.entryCount == ZipFormat.marker16 || Int64(end.entryCount) == entryCount
        let isSizeEqual = end.directorySize == ZipFormat.marker32 || Int64(end.directorySize) == directorySize
        let isOffsetEqual = end.directoryOffset == ZipFormat.marker32
            || Int64(end.directoryOffset) == directoryOffset
        return isCountEqual && isSizeEqual && isOffsetEqual
    }
}

// MARK: - Central directory

extension StoredZipReader.Directory {
    fileprivate static func readEntries(
        of file: ZipFileSource,
        at location: StoredZipReader.DirectoryLocation
    ) throws -> [ZipEntryInfo] {
        var stream = DirectoryStream(file: file, offset: location.offset, size: location.size)
        var entries: [ZipEntryInfo] = []
        entries.reserveCapacity(Int(location.entryCount))
        // `String` equality ignores Unicode normalisation, which is what is wanted here:
        // everything after this uses the names as `String` keys.
        var names = Set<String>()
        var total: Int64 = 0
        for _ in 0..<location.entryCount {
            let entry = try readEntry(from: &stream)
            guard names.insert(entry.path).inserted else { throw BackupError.unsafeEntry(.duplicate) }
            total += entry.size
            guard total <= BackupLimits.maxTotalBytes else { throw ZipFailure.totalTooLarge }
            entries.append(entry)
        }
        guard stream.remaining == 0 else { throw ZipFailure.damaged }
        // Stored data can't be larger than the file that holds it (unpacking bombs).
        guard total <= file.byteCount else { throw ZipFailure.largerThanArchive }
        return entries
    }

    private static func readEntry(from stream: inout DirectoryStream) throws -> ZipEntryInfo {
        let header = try DirectoryHeader(try stream.take(ZipFormat.directoryHeaderBytes))
        let nameBytes = try stream.take(Int(header.nameCount))
        let extra = try stream.take(Int(header.extraCount))
        _ = try stream.take(Int(header.commentCount))

        try header.checkStorage()
        let path = try checkedName(nameBytes)
        try header.checkFileType()
        guard header.compressedSize == header.size else {
            throw BackupError.sizeMismatch(ZipFiles.fileName(ofEntry: path))
        }
        guard Int64(header.size) <= BackupLimits.maxFileBytes else { throw ZipFailure.entryTooLarge }
        var headerOffset = Int64(header.headerOffset)
        if header.headerOffset == ZipFormat.marker32 {
            headerOffset = try zip64HeaderOffset(inExtra: extra)
        }
        return ZipEntryInfo(
            path: path,
            size: Int64(header.size),
            crc32: header.crc32,
            localHeaderOffset: headerOffset
        )
    }

    private static func checkedName(_ bytes: [UInt8]) throws -> String {
        guard let last = bytes.last else { throw BackupError.unsafeEntry(.emptyPath) }
        // Comparing the bytes also refuses names Foundation would change while decoding.
        guard let name = String(bytes: bytes, encoding: .utf8), Array(name.utf8) == bytes else {
            throw BackupError.unsafeEntry(.notUTF8)
        }
        guard last != UInt8(ascii: "/") else { throw BackupError.unsafeEntry(.directoryEntry) }
        return name
    }

    /// The offset in the ZIP64 extra field. It is the field's only value, because sizes
    /// are never in ZIP64 form.
    private static func zip64HeaderOffset(inExtra extra: [UInt8]) throws -> Int64 {
        var cursor = ZipByteCursor(extra)
        while cursor.remaining > 0 {
            let id = try cursor.uint16()
            let count = Int(try cursor.uint16())
            var value = ZipByteCursor(try cursor.take(count))
            guard id == ZipFormat.zip64ExtraID else { continue }
            guard count == 8 else { throw ZipFailure.damaged }
            return try value.int64()
        }
        throw ZipFailure.damaged
    }
}

/// The fixed part of one central directory header.
private struct DirectoryHeader {
    let madeBy: UInt16
    let flags: UInt16
    let method: UInt16
    let crc32: UInt32
    let compressedSize: UInt32
    let size: UInt32
    let nameCount: UInt16
    let extraCount: UInt16
    let commentCount: UInt16
    let externalAttributes: UInt32
    let headerOffset: UInt32

    init(_ bytes: [UInt8]) throws {
        var cursor = ZipByteCursor(bytes)
        guard try cursor.uint32() == ZipFormat.directoryHeaderSignature else { throw ZipFailure.damaged }
        madeBy = try cursor.uint16()
        _ = try cursor.uint16() // version needed
        flags = try cursor.uint16()
        method = try cursor.uint16()
        _ = try cursor.uint32() // time and date
        crc32 = try cursor.uint32()
        compressedSize = try cursor.uint32()
        size = try cursor.uint32()
        nameCount = try cursor.uint16()
        extraCount = try cursor.uint16()
        commentCount = try cursor.uint16()
        let disk = try cursor.uint16()
        _ = try cursor.uint16() // internal attributes
        externalAttributes = try cursor.uint32()
        headerOffset = try cursor.uint32()
        guard disk == 0 else { throw ZipFailure.foreignFeature }
    }

    /// Stored, not encrypted, sizes in the headers, and no feature we do not know.
    func checkStorage() throws {
        guard method == ZipFormat.storedMethod else { throw BackupError.compressedEntry }
        guard flags & ZipFormat.encryptedFlag == 0 else { throw BackupError.unsafeEntry(.encrypted) }
        // Covers data descriptors (bit 3) and everything else but UTF-8 names.
        guard flags & ~ZipFormat.utf8NamesFlag == 0 else { throw ZipFailure.foreignFeature }
    }

    /// Refuses symbolic links, folders and devices.
    func checkFileType() throws {
        let host = madeBy >> 8
        guard host == ZipFormat.unixHost || host == ZipFormat.darwinHost else { return }
        let type = (externalAttributes >> 16) & ZipFormat.fileTypeMask
        guard type == 0 || type == ZipFormat.regularFileType else {
            throw BackupError.unsafeEntry(.symbolicLink)
        }
    }
}

/// Hands out the central directory piece by piece, so that its whole length is never in
/// memory at once.
private struct DirectoryStream {
    private let file: ZipFileSource
    private var nextOffset: Int64
    /// Bytes of the directory not read from the file yet.
    private var unread: Int64
    private var buffer = ZipByteCursor([])

    init(file: ZipFileSource, offset: Int64, size: Int64) {
        self.file = file
        nextOffset = offset
        unread = size
    }

    var remaining: Int64 { unread + Int64(buffer.remaining) }

    mutating func take(_ count: Int) throws -> [UInt8] {
        if buffer.remaining < count { try refill(toHold: count) }
        return try buffer.take(count)
    }

    private mutating func refill(toHold count: Int) throws {
        guard Int64(count) <= remaining else { throw ZipFailure.damaged }
        let leftover = try buffer.take(buffer.remaining)
        let wanted = max(Int64(count - leftover.count), min(unread, Int64(BackupLimits.chunkBytes)))
        let fresh = try file.bytes(at: nextOffset, count: Int(wanted))
        nextOffset += wanted
        unread -= wanted
        buffer = ZipByteCursor(leftover + fresh)
    }
}

// MARK: - Local headers

extension StoredZipReader.Directory {
    /// Compares every entry with its local header and makes sure that no two entries
    /// share bytes and that all data lies in front of the directory.
    /// - Returns: where each entry's data starts, by the offset of its local header.
    fileprivate static func checkLocalHeaders(
        of entries: [ZipEntryInfo],
        in file: ZipFileSource,
        directoryOffset: Int64
    ) throws -> [Int64: Int64] {
        var dataOffsets: [Int64: Int64] = [:]
        dataOffsets.reserveCapacity(entries.count)
        var previousEnd: Int64 = 0
        for entry in entries.sorted(by: { $0.localHeaderOffset < $1.localHeaderOffset }) {
            guard entry.localHeaderOffset >= previousEnd else { throw ZipFailure.damaged }
            let dataOffset = try checkedDataOffset(of: entry, in: file, directoryOffset: directoryOffset)
            previousEnd = dataOffset + entry.size
            guard previousEnd <= directoryOffset else { throw ZipFailure.damaged }
            dataOffsets[entry.localHeaderOffset] = dataOffset
        }
        return dataOffsets
    }

    private static func checkedDataOffset(
        of entry: ZipEntryInfo,
        in file: ZipFileSource,
        directoryOffset: Int64
    ) throws -> Int64 {
        let name = Array(entry.path.utf8)
        let headerCount = ZipFormat.localHeaderBytes + name.count
        guard entry.localHeaderOffset + Int64(headerCount) <= directoryOffset else { throw ZipFailure.damaged }

        var cursor = ZipByteCursor(try file.bytes(at: entry.localHeaderOffset, count: headerCount))
        guard try cursor.uint32() == ZipFormat.localHeaderSignature else { throw ZipFailure.damaged }
        _ = try cursor.uint16() // version needed
        let flags = try cursor.uint16()
        let method = try cursor.uint16()
        _ = try cursor.uint32() // time and date
        let crc32 = try cursor.uint32()
        let compressedSize = try cursor.uint32()
        let size = try cursor.uint32()
        let nameCount = try cursor.uint16()
        let extraCount = try cursor.uint16()
        guard flags & ~ZipFormat.utf8NamesFlag == 0, method == ZipFormat.storedMethod else {
            throw ZipFailure.damaged
        }
        guard Int(nameCount) == name.count, try cursor.take(name.count) == name else { throw ZipFailure.damaged }
        guard Int64(size) == entry.size, Int64(compressedSize) == entry.size else {
            throw BackupError.sizeMismatch(ZipFiles.fileName(ofEntry: entry.path))
        }
        guard crc32 == entry.crc32 else {
            throw BackupError.checksumMismatch(ZipFiles.fileName(ofEntry: entry.path))
        }
        return entry.localHeaderOffset + Int64(headerCount) + Int64(extraCount)
    }
}
