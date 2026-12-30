import Foundation

/// Builds ZIP bytes by hand, with a switch for every way an archive can be wrong.
///
/// On purpose it shares nothing with the production code: the numbers below are written
/// out again from the ZIP specification, so a mistake in `ZipFormat` can't hide in both.
struct RawZipBuilder {
    struct Entry {
        var name: [UInt8]
        var data: [UInt8]

        // Central directory.
        var madeBy: UInt16 = 0x0314 // Unix, version 2.0
        var flags: UInt16 = 0x0800 // UTF-8 names
        var method: UInt16 = 0
        var crc: UInt32
        var compressedSize: UInt32
        var size: UInt32
        var extra: [UInt8] = []
        var comment: [UInt8] = []
        var disk: UInt16 = 0
        var externalAttributes: UInt32 = 0x81A4_0000 // regular file, 0644
        /// The offset the directory claims; `nil` is the real one.
        var claimedOffset: UInt32?

        // Local header.
        /// `false` leaves the local header and the data out.
        var isWritten = true
        var localSignature: UInt32 = 0x0403_4B50
        var localName: [UInt8]
        var localFlags: UInt16 = 0x0800
        var localMethod: UInt16 = 0
        var localCRC: UInt32
        var localCompressedSize: UInt32
        var localSize: UInt32
        var localExtra: [UInt8] = []

        init(_ name: String, _ text: String = "data") {
            self.init(nameBytes: Array(name.utf8), data: Array(text.utf8))
        }

        init(nameBytes: [UInt8], data: [UInt8]) {
            let checksum = RawZipBuilder.crc32(data)
            let count = UInt32(data.count)
            name = nameBytes
            localName = nameBytes
            self.data = data
            crc = checksum
            localCRC = checksum
            compressedSize = count
            size = count
            localCompressedSize = count
            localSize = count
        }

        /// The same size in all four fields.
        mutating func declareSize(_ value: UInt32) {
            compressedSize = value
            size = value
            localCompressedSize = value
            localSize = value
        }
    }

    struct Zip64 {
        var entryCount: UInt64?
        var directorySize: UInt64?
        var directoryOffset: UInt64?
        /// The offset the locator claims; `nil` is the real one.
        var claimedRecordOffset: UInt64?
        var recordSignature: UInt32 = 0x0606_4B50
        var recordSize: UInt64 = 44
        var diskCount: UInt32 = 1
    }

    var entries: [Entry] = []
    /// Written in front of the end record when set.
    var zip64: Zip64?
    // Fields of the end record; `nil` is the real value (the marker with `zip64`).
    var entryCount: UInt16?
    var entryCountOnDisk: UInt16?
    var directorySize: UInt32?
    var directoryOffset: UInt32?
    var disk: UInt16 = 0
    var comment: [UInt8] = []

    init(_ entries: [Entry] = []) {
        self.entries = entries
    }

    // MARK: Output

    func data() -> Data {
        var output: [UInt8] = []
        var directory: [UInt8] = []
        for entry in entries {
            let offset = UInt32(output.count)
            if entry.isWritten { output += RawZipBuilder.localRecord(entry) }
            directory += RawZipBuilder.directoryRecord(entry, offset: entry.claimedOffset ?? offset)
        }
        let directoryStart = output.count
        output += directory
        if let zip64 {
            appendZip64(zip64, directoryStart: directoryStart, directoryCount: directory.count, to: &output)
        }
        appendEnd(directoryStart: directoryStart, directoryCount: directory.count, to: &output)
        return Data(output)
    }

    static func localRecord(_ entry: Entry) -> [UInt8] {
        var bytes: [UInt8] = []
        put32(entry.localSignature, &bytes)
        put16(20, &bytes)
        put16(entry.localFlags, &bytes)
        put16(entry.localMethod, &bytes)
        put16(0, &bytes)
        put16(0x0021, &bytes)
        put32(entry.localCRC, &bytes)
        put32(entry.localCompressedSize, &bytes)
        put32(entry.localSize, &bytes)
        put16(UInt16(entry.localName.count), &bytes)
        put16(UInt16(entry.localExtra.count), &bytes)
        bytes += entry.localName
        bytes += entry.localExtra
        bytes += entry.data
        return bytes
    }

    private static func directoryRecord(_ entry: Entry, offset: UInt32) -> [UInt8] {
        var bytes: [UInt8] = []
        put32(0x0201_4B50, &bytes)
        put16(entry.madeBy, &bytes)
        put16(20, &bytes)
        put16(entry.flags, &bytes)
        put16(entry.method, &bytes)
        put16(0, &bytes)
        put16(0x0021, &bytes)
        put32(entry.crc, &bytes)
        put32(entry.compressedSize, &bytes)
        put32(entry.size, &bytes)
        put16(UInt16(entry.name.count), &bytes)
        put16(UInt16(entry.extra.count), &bytes)
        put16(UInt16(entry.comment.count), &bytes)
        put16(entry.disk, &bytes)
        put16(0, &bytes)
        put32(entry.externalAttributes, &bytes)
        put32(offset, &bytes)
        bytes += entry.name
        bytes += entry.extra
        bytes += entry.comment
        return bytes
    }

    private func appendZip64(
        _ zip64: Zip64,
        directoryStart: Int,
        directoryCount: Int,
        to output: inout [UInt8]
    ) {
        let recordOffset = UInt64(output.count)
        let count = zip64.entryCount ?? UInt64(entries.count)
        RawZipBuilder.put32(zip64.recordSignature, &output)
        RawZipBuilder.put64(zip64.recordSize, &output)
        RawZipBuilder.put16(0x032D, &output)
        RawZipBuilder.put16(45, &output)
        RawZipBuilder.put32(0, &output)
        RawZipBuilder.put32(0, &output)
        RawZipBuilder.put64(count, &output)
        RawZipBuilder.put64(count, &output)
        RawZipBuilder.put64(zip64.directorySize ?? UInt64(directoryCount), &output)
        RawZipBuilder.put64(zip64.directoryOffset ?? UInt64(directoryStart), &output)
        RawZipBuilder.put32(0x0706_4B50, &output)
        RawZipBuilder.put32(0, &output)
        RawZipBuilder.put64(zip64.claimedRecordOffset ?? recordOffset, &output)
        RawZipBuilder.put32(zip64.diskCount, &output)
    }

    private func appendEnd(directoryStart: Int, directoryCount: Int, to output: inout [UInt8]) {
        let isZip64 = zip64 != nil
        let count = entryCount ?? (isZip64 ? 0xFFFF : UInt16(entries.count))
        RawZipBuilder.put32(0x0605_4B50, &output)
        RawZipBuilder.put16(disk, &output)
        RawZipBuilder.put16(disk, &output)
        RawZipBuilder.put16(entryCountOnDisk ?? count, &output)
        RawZipBuilder.put16(count, &output)
        RawZipBuilder.put32(directorySize ?? (isZip64 ? 0xFFFF_FFFF : UInt32(directoryCount)), &output)
        RawZipBuilder.put32(directoryOffset ?? (isZip64 ? 0xFFFF_FFFF : UInt32(directoryStart)), &output)
        RawZipBuilder.put16(UInt16(comment.count), &output)
        output += comment
    }

    // MARK: Bytes

    /// A ZIP64 extra field with one 8-byte value.
    static func zip64Extra(_ value: UInt64) -> [UInt8] {
        var bytes: [UInt8] = []
        put16(0x0001, &bytes)
        put16(8, &bytes)
        put64(value, &bytes)
        return bytes
    }

    /// CRC-32 bit by bit: slow, and independent of the table in `CRC32`.
    static func crc32(_ data: [UInt8]) -> UInt32 {
        var value: UInt32 = 0xFFFF_FFFF
        for byte in data {
            value ^= UInt32(byte)
            for _ in 0..<8 {
                let isOdd = value & 1 == 1
                value >>= 1
                if isOdd { value ^= 0xEDB8_8320 }
            }
        }
        return value ^ 0xFFFF_FFFF
    }

    private static func put16(_ value: UInt16, _ bytes: inout [UInt8]) {
        put(UInt64(value), count: 2, &bytes)
    }

    private static func put32(_ value: UInt32, _ bytes: inout [UInt8]) {
        put(UInt64(value), count: 4, &bytes)
    }

    private static func put64(_ value: UInt64, _ bytes: inout [UInt8]) {
        put(value, count: 8, &bytes)
    }

    private static func put(_ value: UInt64, count: Int, _ bytes: inout [UInt8]) {
        var rest = value
        for _ in 0..<count {
            bytes.append(UInt8(rest & 0xFF))
            rest >>= 8
        }
    }
}

/// Files and byte patterns shared by the ZIP tests.
enum ZipTestFiles {
    /// Bytes that differ from chunk to chunk: byte `i` is `(i * 31 + i / 256) mod 256`.
    static func pattern(count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for index in bytes.indices {
            bytes[index] = UInt8(truncatingIfNeeded: index * 31 + (index >> 8))
        }
        return Data(bytes)
    }

    static func write(_ data: Data, named name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name, directoryHint: .notDirectory)
        try data.write(to: url)
        return url
    }

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    static func hex(_ data: Data) -> String {
        data.map { (byte: UInt8) -> String in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }
        .joined()
    }
}
