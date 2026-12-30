import Foundation

/// Reads a ZIP file whose entries are all stored. The file is hostile input: opening it
/// checks everything `ZipArchiveReading` promises (see `StoredZipReader+Directory.swift`)
/// before any entry is offered, and every read checks the length and the CRC-32.
public final class StoredZipReader: ZipArchiveReading {
    public let entries: [ZipEntryInfo]
    public let archiveByteCount: Int64

    private let file: ZipFileSource
    /// Where each entry's data starts, by the offset of its local header.
    private let dataOffsets: [Int64: Int64]

    /// - Throws: `BackupError.readFailed` when the file can't be opened or read, and
    ///   `.notABackup`, `.compressedEntry`, `.unsafeEntry`, `.sizeMismatch`,
    ///   `.checksumMismatch` or `.limitExceeded` when the archive is refused.
    public init(url: URL) throws {
        let file = try ZipFileSource(url: url)
        let directory = try Directory(reading: file)
        self.file = file
        entries = directory.entries
        dataOffsets = directory.dataOffsets
        archiveByteCount = file.byteCount
    }

    public func readData(of entry: ZipEntryInfo, maxBytes: Int) throws -> Data {
        guard entry.size <= Int64(maxBytes) else { throw ZipFailure.entryTooLarge }
        var data = Data()
        try stream(entry) { chunk in
            data.append(chunk)
        }
        return data
    }

    public func extract(_ entry: ZipEntryInfo, to destinationURL: URL, onChunk: ZipChunkHandler) throws {
        // Throws before the cleanup below exists, so a file that was already there stays.
        let output = try ZipFiles.createForWriting(destinationURL)
        do {
            try stream(entry) { chunk in
                try onChunk(chunk)
                try StoredZipReader.writing { try output.write(contentsOf: chunk) }
            }
            try StoredZipReader.writing { try output.close() }
        } catch {
            try? output.close()
            try? FileManager.default.removeItem(at: destinationURL)
            throw error
        }
    }

    public func close() {
        file.close()
    }

    /// Passes the entry's data on in chunks, then checks its length and CRC-32.
    private func stream(_ entry: ZipEntryInfo, to consume: ZipChunkHandler) throws {
        guard let dataOffset = dataOffsets[entry.localHeaderOffset] else { throw ZipFailure.unknownEntry }
        let name = ZipFiles.fileName(ofEntry: entry.path)
        try file.seek(to: dataOffset)
        var remaining = entry.size
        var crc: UInt32 = 0
        while remaining > 0 {
            // One pool per chunk: see `StoredZipWriter.copy`.
            let count = try autoreleasepool { () throws -> Int in
                let wanted = Int(min(remaining, Int64(BackupLimits.chunkBytes)))
                let chunk = try file.readChunk(upTo: wanted)
                guard !chunk.isEmpty else { throw BackupError.sizeMismatch(name) }
                crc = CRC32.update(crc, with: chunk)
                try consume(chunk)
                return chunk.count
            }
            remaining -= Int64(count)
        }
        guard crc == entry.crc32 else { throw BackupError.checksumMismatch(name) }
    }

    private static func writing(_ work: () throws -> Void) throws {
        do {
            try work()
        } catch {
            throw BackupError.writeFailed(error.localizedDescription)
        }
    }
}

/// Random access to the archive file; every failure is a `BackupError.readFailed`.
final class ZipFileSource {
    let byteCount: Int64
    private var handle: FileHandle?

    init(url: URL) throws {
        do {
            let opened = try FileHandle(forReadingFrom: url)
            let end = try opened.seekToEnd()
            handle = opened
            byteCount = Int64(clamping: end)
        } catch {
            throw BackupError.readFailed(error.localizedDescription)
        }
    }

    func seek(to offset: Int64) throws {
        guard let handle else { throw ZipFailure.closed }
        do {
            try handle.seek(toOffset: UInt64(clamping: offset))
        } catch {
            throw BackupError.readFailed(error.localizedDescription)
        }
    }

    /// Up to `count` bytes from the current position; empty at the end of the file.
    func readChunk(upTo count: Int) throws -> Data {
        guard let handle else { throw ZipFailure.closed }
        do {
            return try handle.read(upToCount: count) ?? Data()
        } catch {
            throw BackupError.readFailed(error.localizedDescription)
        }
    }

    /// Exactly `count` bytes from `offset`.
    /// - Throws: `ZipFailure.incomplete` when the file ends before that.
    func bytes(at offset: Int64, count: Int) throws -> [UInt8] {
        try seek(to: offset)
        var result: [UInt8] = []
        result.reserveCapacity(count)
        while result.count < count {
            let missing = count - result.count
            let chunk = try autoreleasepool { () throws -> [UInt8] in
                Array(try readChunk(upTo: missing))
            }
            guard !chunk.isEmpty else { throw ZipFailure.incomplete }
            result.append(contentsOf: chunk)
        }
        return result
    }

    func close() {
        // Nothing was written, so a failed close loses nothing.
        try? handle?.close()
        handle = nil
    }
}
