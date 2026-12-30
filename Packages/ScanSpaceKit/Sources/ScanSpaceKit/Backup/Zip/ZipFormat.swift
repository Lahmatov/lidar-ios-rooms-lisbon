import Foundation

// The records of a ZIP file, as far as a stored-only archive needs them. All numbers are
// little-endian. Order in the file:
//
// ```
// local file header + name + data      once per entry
// central directory header + name + extra field   once per entry
// ZIP64 end record, ZIP64 locator      only when an offset or the count needs them
// end of central directory record
// ```

/// Constants of the ZIP format and the values our writer puts into every record.
enum ZipFormat {
    static let localHeaderSignature: UInt32 = 0x0403_4B50
    static let directoryHeaderSignature: UInt32 = 0x0201_4B50
    static let endRecordSignature: UInt32 = 0x0605_4B50
    static let zip64EndRecordSignature: UInt32 = 0x0606_4B50
    static let zip64LocatorSignature: UInt32 = 0x0706_4B50

    // Sizes of the fixed parts, in bytes.
    static let localHeaderBytes = 30
    static let directoryHeaderBytes = 46
    static let endRecordBytes = 22
    static let zip64EndRecordBytes = 56
    static let zip64LocatorBytes = 20
    /// The signature and size field of a ZIP64 end record, which its own size excludes.
    static let zip64EndRecordPrefixBytes = 12
    /// Longest name and longest archive comment: both lengths are 16-bit fields.
    static let maxNameBytes = 0xFFFF
    static let maxCommentBytes = 0xFFFF
    /// Where the CRC-32 and the two sizes start inside a local header.
    static let localHeaderChecksumOffset = 14

    /// "The real value is in a ZIP64 record."
    static let marker16: UInt16 = 0xFFFF
    static let marker32: UInt32 = 0xFFFF_FFFF
    static let zip64ExtraID: UInt16 = 0x0001

    static let storedMethod: UInt16 = 0
    static let encryptedFlag: UInt16 = 1 << 0
    static let dataDescriptorFlag: UInt16 = 1 << 3
    static let utf8NamesFlag: UInt16 = 1 << 11

    static let versionNeeded: UInt16 = 20
    static let versionNeededZip64: UInt16 = 45

    /// 1 January 1980, 00:00, the first date the format can hold. The real dates are in
    /// the manifest.
    static let dosTime: UInt16 = 0
    static let dosDate: UInt16 = (1 << 5) | 1

    /// "Made by" systems whose external attributes hold Unix file modes.
    static let unixHost: UInt16 = 3
    static let darwinHost: UInt16 = 19
    static let fileTypeMask: UInt32 = 0o170000
    static let regularFileType: UInt32 = 0o100000
    /// A regular file with permissions 0644.
    static let regularFileAttributes: UInt32 = 0o100644 << 16

    /// Longest central directory the reader accepts: room for `BackupLimits.maxPathBytes`
    /// and the fixed parts of every entry.
    static let maxDirectoryBytes = Int64(BackupLimits.maxEntryCount) * 600
}

/// The refusals of the container layer, in one place so the reader and its tests agree.
enum ZipFailure {
    static let incomplete = BackupError.notABackup("It is not a complete ZIP file.")
    static let damaged = BackupError.notABackup("Its list of files is damaged.")
    static let foreignFeature = BackupError.notABackup("It uses ZIP features that ScanSpace never writes.")
    static let tooManyEntries = BackupError.limitExceeded("It holds too many files.")
    static let directoryTooLong = BackupError.limitExceeded("Its list of files is too long.")
    static let entryTooLarge = BackupError.limitExceeded("One of its files is too large.")
    static let totalTooLarge = BackupError.limitExceeded("Its files are too large in total.")
    static let largerThanArchive = BackupError.limitExceeded("Its files claim to be larger than the backup itself.")
    static let closed = BackupError.readFailed("It is already closed.")
    static let unknownEntry = BackupError.readFailed("The file is not part of this backup.")
}

/// Small file helpers shared by the writer and the reader.
enum ZipFiles {
    /// Creates an empty file at `url` and opens it for writing.
    /// - Throws: `BackupError.writeFailed` when something exists there or it can't be made.
    static func createForWriting(_ url: URL) throws -> FileHandle {
        let path = url.path(percentEncoded: false)
        guard !FileManager.default.fileExists(atPath: path) else {
            throw BackupError.writeFailed("“\(url.lastPathComponent)” already exists.")
        }
        guard FileManager.default.createFile(atPath: path, contents: nil) else {
            throw BackupError.writeFailed("“\(url.lastPathComponent)” can't be created.")
        }
        do {
            return try FileHandle(forWritingTo: url)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }

    /// The part of an entry name after the last `/`, for messages.
    static func fileName(ofEntry path: String) -> String {
        guard let last = Array(path.utf8).split(separator: UInt8(ascii: "/")).last else { return path }
        return String(decoding: last, as: UTF8.self)
    }
}

/// Collects little-endian fields of a record.
struct ZipRecordBuilder {
    private(set) var data = Data()

    mutating func uint16(_ value: UInt16) { append(value) }
    mutating func uint32(_ value: UInt32) { append(value) }
    mutating func uint64(_ value: UInt64) { append(value) }
    mutating func bytes(_ value: [UInt8]) { data.append(contentsOf: value) }

    private mutating func append<Value: FixedWidthInteger & UnsignedInteger>(_ value: Value) {
        for index in 0..<(Value.bitWidth / 8) {
            data.append(UInt8(truncatingIfNeeded: value >> (8 * index)))
        }
    }
}

/// Reads little-endian fields in order. Every read is checked against the end of the
/// bytes and throws `ZipFailure.damaged` instead of trapping.
struct ZipByteCursor {
    private let bytes: [UInt8]
    private var offset: Int

    init(_ bytes: [UInt8], at offset: Int = 0) {
        self.bytes = bytes
        self.offset = offset
    }

    var remaining: Int { bytes.count - offset }

    mutating func uint16() throws -> UInt16 { try next(UInt16.self) }
    mutating func uint32() throws -> UInt32 { try next(UInt32.self) }

    /// A 64-bit size, count or offset. Values no real archive can have are refused, so
    /// that adding a few of them can't overflow.
    mutating func int64() throws -> Int64 {
        let value = try next(UInt64.self)
        guard value <= UInt64(Int64.max / 4) else { throw ZipFailure.damaged }
        return Int64(value)
    }

    mutating func take(_ count: Int) throws -> [UInt8] {
        guard count >= 0, count <= remaining else { throw ZipFailure.damaged }
        let result = Array(bytes[offset..<(offset + count)])
        offset += count
        return result
    }

    private mutating func next<Value: FixedWidthInteger & UnsignedInteger>(_ type: Value.Type) throws -> Value {
        let count = Value.bitWidth / 8
        guard count <= remaining else { throw ZipFailure.damaged }
        var value: Value = 0
        for index in 0..<count {
            let byte = Value(truncatingIfNeeded: bytes[offset + index])
            value |= byte << (8 * index)
        }
        offset += count
        return value
    }
}
