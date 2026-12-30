import Foundation
import Testing
@testable import ScanSpaceKit

/// `StoredZipWriter` and `StoredZipReader` on real files.
@Suite("Stored ZIP round trip")
struct StoredZipRoundTripTests {
    let temp: TemporaryDirectory
    let archiveURL: URL

    init() throws {
        temp = try TemporaryDirectory()
        archiveURL = temp.url.appending(path: "backup.zip", directoryHint: .notDirectory)
    }

    private func destination(_ name: String) -> URL {
        temp.url.appending(path: name, directoryHint: .notDirectory)
    }

    /// A writer that refuses files above `maxFileBytes` or more than `maxEntryCount` entries.
    private func limitedWriter(maxFileBytes: Int64 = 100, maxEntryCount: Int = 100) throws -> StoredZipWriter {
        try StoredZipWriter(
            url: archiveURL,
            zip64OffsetThreshold: 0xFFFF_FFFF,
            zip64CountThreshold: 0xFFFF,
            maxFileBytes: maxFileBytes,
            maxEntryCount: maxEntryCount
        )
    }

    /// An archive with the one entry `a.txt` holding `text`.
    private func writeSingleEntry(_ text: String) throws {
        let writer = try StoredZipWriter(url: archiveURL)
        try writer.addData(Data(text.utf8), path: "a.txt")
        try writer.finish()
    }

    // MARK: Bytes

    @Test func archiveHasExactlyTheSpecifiedBytes() throws {
        try writeSingleEntry("123456789")

        // Made with Python's `struct` and `zlib`, and opened with its `zipfile`.
        let localRecord = "504b0304140000080000000021002639f4cb0900000009000000" + "05000000"
            + "612e747874" + "313233343536373839"
        let directory = "504b01021403140000080000000021002639f4cb0900000009000000" + "050000000000"
            + "00000000" + "0000a481" + "00000000" + "612e747874"
        let end = "504b05060000000001000100330000002c0000000000"
        let bytes = try Data(contentsOf: archiveURL)
        let expected = localRecord + directory + end
        #expect(ZipTestFiles.hex(bytes) == expected)
    }

    @Test func aStreamedFileGivesTheSameBytesAsData() throws {
        try writeSingleEntry("123456789")
        let source = try ZipTestFiles.write(Data("123456789".utf8), named: "source.txt", in: temp.url)
        let streamedURL = destination("streamed.zip")

        let writer = try StoredZipWriter(url: streamedURL)
        try writer.addFile(at: source, path: "a.txt") { _ in }
        try writer.finish()

        let streamed = try Data(contentsOf: streamedURL)
        let fromData = try Data(contentsOf: archiveURL)
        #expect(streamed == fromData)
    }

    @Test func anEmptyArchiveOpensWithoutEntries() throws {
        let writer = try StoredZipWriter(url: archiveURL)
        try writer.finish()

        let reader = try StoredZipReader(url: archiveURL)
        #expect(reader.entries.isEmpty)
        #expect(reader.archiveByteCount == 22)
    }

    // MARK: Contents

    @Test func severalFilesComeBackUnchanged() throws {
        let big = ZipTestFiles.pattern(count: 3 * 1024 * 1024 + 17)
        let bigURL = try ZipTestFiles.write(big, named: "big.bin", in: temp.url)
        let emptyURL = try ZipTestFiles.write(Data(), named: "empty.bin", in: temp.url)
        let bigPath = "Objects/big.bin"
        let unicodePath = "Rooms/Küche – 台所 🛋.json"

        let writer = try StoredZipWriter(url: archiveURL)
        try writer.addFile(at: bigURL, path: bigPath) { _ in }
        try writer.addFile(at: emptyURL, path: "empty.bin") { _ in }
        try writer.addData(Data("{}".utf8), path: unicodePath)
        try writer.finish()
        let reader = try StoredZipReader(url: archiveURL)

        #expect(reader.entries.map(\.path) == [bigPath, "empty.bin", unicodePath])
        #expect(reader.entries.map(\.size) == [3_145_745, 0, 2])
        // Checksum of the pattern from zlib's crc32.
        #expect(reader.entries.first?.crc32 == 0x79B0_70F0)
        let output = destination("out.bin")
        let bigEntry = try #require(reader.entries.first)
        try reader.extract(bigEntry, to: output) { _ in }
        let extracted = try Data(contentsOf: output)
        #expect(extracted == big)
        let empty = try reader.readData(of: reader.entries[1], maxBytes: 0)
        #expect(empty.isEmpty)
        let text = try reader.readData(of: reader.entries[2], maxBytes: 2)
        #expect(text == Data("{}".utf8))
    }

    @Test func anEmptyEntryIsExtractedAsAnEmptyFile() throws {
        try writeSingleEntry("")
        let reader = try StoredZipReader(url: archiveURL)
        let output = destination("out.txt")

        try reader.extract(reader.entries[0], to: output) { _ in }

        let extracted = try Data(contentsOf: output)
        #expect(extracted.isEmpty)
    }

    @Test func aDirectoryLongerThanAChunkRoundTrips() throws {
        // 3,000 names of 404 bytes: the directory has 1.35 MB and is written and read in
        // pieces of 1 MiB.
        let padding = String(repeating: "n", count: 400)
        let names = (0..<3_000).map { String(1_000 + $0) + padding }
        let writer = try StoredZipWriter(url: archiveURL)
        for name in names { try writer.addData(Data(name.utf8.prefix(4)), path: name) }
        try writer.finish()

        let reader = try StoredZipReader(url: archiveURL)

        #expect(reader.entries.map(\.path) == names)
        let last = try reader.readData(of: reader.entries[2_999], maxBytes: 4)
        #expect(last == Data("3999".utf8))
    }

    @Test func writerAndReaderReportTheSameEntries() throws {
        let source = try ZipTestFiles.write(Data("123456789".utf8), named: "source.txt", in: temp.url)
        let writer = try StoredZipWriter(url: archiveURL)
        let first = try writer.addFile(at: source, path: "a.txt") { _ in }
        let second = try writer.addData(Data("a".utf8), path: "b.txt")
        try writer.finish()
        let reader = try StoredZipReader(url: archiveURL)

        #expect(first == ZipEntryInfo(path: "a.txt", size: 9, crc32: 0xCBF4_3926))
        #expect(second == ZipEntryInfo(path: "b.txt", size: 1, crc32: 0xE8B7_BE43))
        #expect(writer.entries == [first, second])
        var readBack = reader.entries
        for index in readBack.indices { readBack[index].localHeaderOffset = 0 }
        #expect(readBack == writer.entries)
        // 30 bytes of header, 5 of name and 9 of data.
        #expect(reader.entries.map(\.localHeaderOffset) == [0, 44])
    }

    @Test func chunksArriveInOrderAndBounded() throws {
        let content = ZipTestFiles.pattern(count: BackupLimits.chunkBytes + 5)
        let source = try ZipTestFiles.write(content, named: "source.bin", in: temp.url)
        var written = Data()
        var read = Data()
        var largest = 0

        let writer = try StoredZipWriter(url: archiveURL)
        try writer.addFile(at: source, path: "a.bin") { chunk in
            written.append(chunk)
            largest = max(largest, chunk.count)
        }
        try writer.finish()
        let reader = try StoredZipReader(url: archiveURL)
        try reader.extract(reader.entries[0], to: destination("out.bin")) { chunk in
            read.append(chunk)
            largest = max(largest, chunk.count)
        }

        #expect(written == content)
        #expect(read == content)
        #expect(largest <= BackupLimits.chunkBytes)
    }

    // MARK: Cancelling

    @Test func cancellingStopsTheWriter() throws {
        let source = try ZipTestFiles.write(Data("abc".utf8), named: "source.txt", in: temp.url)
        let writer = try StoredZipWriter(url: archiveURL)

        #expect(throws: BackupError.cancelled) {
            try writer.addFile(at: source, path: "a.txt") { _ in throw BackupError.cancelled }
        }

        #expect(writer.entries.isEmpty)
        #expect(throws: BackupError.self) { try writer.finish() }
        writer.abandon()
        writer.abandon()
    }

    @Test func cancellingAnExtractLeavesNoFile() throws {
        try writeSingleEntry("abc")
        let reader = try StoredZipReader(url: archiveURL)
        let output = destination("out.txt")

        #expect(throws: BackupError.cancelled) {
            try reader.extract(reader.entries[0], to: output) { _ in throw BackupError.cancelled }
        }

        #expect(!ZipTestFiles.exists(output))
    }

    // MARK: Writer refusals

    @Test func aFileAboveTheLimitIsRefusedByName() throws {
        let exact = try ZipTestFiles.write(Data(count: 10), named: "exact.bin", in: temp.url)
        let large = try ZipTestFiles.write(Data(count: 11), named: "large.bin", in: temp.url)
        let writer = try limitedWriter(maxFileBytes: 10)

        let accepted = try writer.addFile(at: exact, path: "Objects/exact.bin") { _ in }
        #expect(accepted.size == 10)
        #expect(throws: BackupError.fileTooLarge("large.bin")) {
            try writer.addFile(at: large, path: "Objects/large.bin") { _ in }
        }
    }

    @Test func dataAboveTheLimitIsRefusedByName() throws {
        let writer = try limitedWriter(maxFileBytes: 10)
        #expect(throws: BackupError.fileTooLarge("large.bin")) {
            try writer.addData(Data(count: 11), path: "Objects/large.bin")
        }
    }

    @Test func tooManyEntriesAreRefused() throws {
        let writer = try limitedWriter(maxEntryCount: 1)
        try writer.addData(Data(), path: "a")
        #expect(throws: ZipFailure.tooManyEntries) {
            try writer.addData(Data(), path: "b")
        }
    }

    @Test func aMissingSourceIsUnreadable() throws {
        let writer = try StoredZipWriter(url: archiveURL)
        #expect(throws: BackupError.sourceUnreadable("“missing.txt” can't be found.")) {
            try writer.addFile(at: destination("missing.txt"), path: "a.txt") { _ in }
        }
    }

    @Test func aFolderIsNotARegularFile() throws {
        let folder = temp.url.appending(path: "folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let writer = try StoredZipWriter(url: archiveURL)
        #expect(throws: BackupError.sourceUnreadable("“folder” is not a regular file.")) {
            try writer.addFile(at: folder, path: "a.txt") { _ in }
        }
    }

    @Test func aSymbolicLinkIsNotFollowed() throws {
        let target = try ZipTestFiles.write(Data("secret".utf8), named: "target.txt", in: temp.url)
        let link = destination("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let writer = try StoredZipWriter(url: archiveURL)
        #expect(throws: BackupError.sourceUnreadable("“link.txt” is not a regular file.")) {
            try writer.addFile(at: link, path: "a.txt") { _ in }
        }
    }

    @Test func namesMustFitTheFormat() throws {
        let writer = try StoredZipWriter(url: archiveURL)
        #expect(throws: BackupError.unsafeEntry(.emptyPath)) {
            try writer.addData(Data(), path: "")
        }
        #expect(throws: BackupError.unsafeEntry(.tooLong)) {
            try writer.addData(Data(), path: String(repeating: "a", count: 65_536))
        }
    }

    @Test func hostileNamesAreWrittenAsTheyAre() throws {
        // The importer's tests need such archives; `BackupArchivePath` is what refuses them.
        let names = ["../evil.txt", "/etc/passwd", "a\\b", String(repeating: "a", count: 65_535)]
        let writer = try StoredZipWriter(url: archiveURL)
        for name in names { try writer.addData(Data(), path: name) }
        try writer.finish()

        let reader = try StoredZipReader(url: archiveURL)
        #expect(reader.entries.map(\.path) == names)
    }

    @Test func anExistingFileIsNeverOverwritten() throws {
        _ = try ZipTestFiles.write(Data("keep".utf8), named: "backup.zip", in: temp.url)
        #expect(throws: BackupError.writeFailed("“backup.zip” already exists.")) {
            _ = try StoredZipWriter(url: archiveURL)
        }
        let kept = try Data(contentsOf: archiveURL)
        #expect(kept == Data("keep".utf8))
    }

    @Test func aFinishedWriterTakesNoMoreEntries() throws {
        let writer = try StoredZipWriter(url: archiveURL)
        try writer.finish()
        #expect(throws: BackupError.self) { try writer.addData(Data(), path: "a.txt") }
        #expect(throws: BackupError.self) { try writer.finish() }
        writer.abandon()
        let reader = try StoredZipReader(url: archiveURL)
        #expect(reader.entries.isEmpty)
    }

    // MARK: Reader refusals

    @Test func extractKeepsAFileThatIsAlreadyThere() throws {
        try writeSingleEntry("new")
        let output = try ZipTestFiles.write(Data("old".utf8), named: "out.txt", in: temp.url)
        let reader = try StoredZipReader(url: archiveURL)

        #expect(throws: BackupError.writeFailed("“out.txt” already exists.")) {
            try reader.extract(reader.entries[0], to: output) { _ in }
        }

        let kept = try Data(contentsOf: output)
        #expect(kept == Data("old".utf8))
    }

    @Test func readDataRefusesAnEntryAboveTheLimit() throws {
        try writeSingleEntry("abc")
        let reader = try StoredZipReader(url: archiveURL)
        #expect(throws: ZipFailure.entryTooLarge) {
            _ = try reader.readData(of: reader.entries[0], maxBytes: 2)
        }
    }

    @Test func anEntryOfAnotherArchiveIsRefused() throws {
        try writeSingleEntry("abc")
        let reader = try StoredZipReader(url: archiveURL)
        let foreign = ZipEntryInfo(path: "b.txt", size: 1, crc32: 0, localHeaderOffset: 7)
        #expect(throws: ZipFailure.unknownEntry) {
            _ = try reader.readData(of: foreign, maxBytes: 10)
        }
    }

    @Test func aClosedReaderRefusesToRead() throws {
        try writeSingleEntry("abc")
        let reader = try StoredZipReader(url: archiveURL)
        reader.close()
        reader.close()
        #expect(throws: ZipFailure.closed) {
            _ = try reader.readData(of: reader.entries[0], maxBytes: 10)
        }
    }

    @Test func aMissingArchiveCannotBeRead() throws {
        do {
            _ = try StoredZipReader(url: archiveURL)
            Issue.record("A missing file was opened.")
        } catch BackupError.readFailed(let reason) {
            // The system's message may name the file but never its folder.
            #expect(!reason.contains(temp.url.path(percentEncoded: false)))
        }
    }
}
