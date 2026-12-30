import Foundation
import Testing
@testable import ScanSpaceKit

/// The ZIP64 records, reached with tiny thresholds instead of 4 GB files.
@Suite("Stored ZIP: ZIP64")
struct StoredZipZip64Tests {
    let temp: TemporaryDirectory
    let archiveURL: URL

    init() throws {
        temp = try TemporaryDirectory()
        archiveURL = temp.url.appending(path: "backup.zip", directoryHint: .notDirectory)
    }

    private func open(_ builder: RawZipBuilder) throws -> StoredZipReader {
        try builder.data().write(to: archiveURL)
        return try StoredZipReader(url: archiveURL)
    }

    /// One entry behind ZIP64 end records.
    private func zip64Builder(_ zip64: RawZipBuilder.Zip64 = RawZipBuilder.Zip64()) -> RawZipBuilder {
        var builder = RawZipBuilder([RawZipBuilder.Entry("a.txt")])
        builder.zip64 = zip64
        return builder
    }

    private func writeArchive(offsetThreshold: Int64, countThreshold: Int) throws {
        let writer = try StoredZipWriter(
            url: archiveURL,
            zip64OffsetThreshold: offsetThreshold,
            zip64CountThreshold: countThreshold
        )
        try writer.addData(Data("1".utf8), path: "a")
        try writer.addData(Data("22".utf8), path: "b")
        try writer.finish()
    }

    // MARK: Writing

    @Test func recordsHaveExactlyTheSpecifiedBytes() throws {
        try writeArchive(offsetThreshold: 1, countThreshold: 1)

        // Made with Python's `struct` and `zlib`, and opened with its `zipfile`.
        let expected = [
            "504b030414000008000000002100b7efdc830100000001000000010000006131",
            "504b03042d0000080000000021000e177e640200000002000000010000006232",
            "32504b0102140314000008000000002100b7efdc830100000001000000010000",
            "000000000000000000a4810000000061504b01022d032d000008000000002100",
            "0e177e64020000000200000001000c000000000000000000a481ffffffff6201",
            "0008002000000000000000504b06062c000000000000002d032d000000000000",
            "000000020000000000000002000000000000006a000000000000004100000000",
            "000000504b060700000000ab0000000000000001000000504b050600000000ff",
            "ffffffffffffffffffffff0000",
        ].joined()
        let bytes = try Data(contentsOf: archiveURL)
        #expect(ZipTestFiles.hex(bytes) == expected)
    }

    @Test(arguments: [(Int64(1), 1), (Int64(1), 0xFFFF), (Int64(0xFFFF_FFFF), 1), (Int64(0xFFFF_FFFF), 2)])
    func archivesRoundTrip(offsetThreshold: Int64, countThreshold: Int) throws {
        try writeArchive(offsetThreshold: offsetThreshold, countThreshold: countThreshold)

        let reader = try StoredZipReader(url: archiveURL)

        #expect(reader.entries.map(\.path) == ["a", "b"])
        #expect(reader.entries.map(\.localHeaderOffset) == [0, 32])
        let second = try reader.readData(of: reader.entries[1], maxBytes: 10)
        #expect(second == Data("22".utf8))
    }

    @Test func aSmallArchiveHasNoZip64Records() throws {
        try writeArchive(offsetThreshold: 0xFFFF_FFFF, countThreshold: 3)
        let bytes = try Data(contentsOf: archiveURL)
        // Two entries: 32 + 33 bytes of files, 2 * 47 of directory, 22 of end record.
        #expect(bytes.count == 181)
    }

    // MARK: Reading

    @Test func aHandMadeZip64ArchiveOpens() throws {
        let reader = try open(zip64Builder())
        #expect(reader.entries.map(\.path) == ["a.txt"])
    }

    @Test func aDeclaredCountAboveTheLimitIsRefused() throws {
        #expect(throws: ZipFailure.tooManyEntries) {
            _ = try open(zip64Builder(.init(entryCount: 100_001)))
        }
    }

    @Test func aDeclaredDirectoryAboveTheLimitIsRefused() throws {
        #expect(throws: ZipFailure.directoryTooLong) {
            _ = try open(zip64Builder(.init(directorySize: 60_000_001)))
        }
    }

    @Test(arguments: [UInt64.max, UInt64(Int64.max), UInt64(Int64.max / 4), 9_999])
    func hugeOffsetsAreRefusedWithoutOverflow(offset: UInt64) throws {
        #expect(throws: ZipFailure.damaged) {
            _ = try open(zip64Builder(.init(directoryOffset: offset)))
        }
        #expect(throws: ZipFailure.damaged) {
            _ = try open(zip64Builder(.init(claimedRecordOffset: offset)))
        }
        #expect(throws: ZipFailure.damaged) {
            _ = try open(zip64Builder(.init(recordSize: offset)))
        }
    }

    @Test func aWrongRecordSignatureIsRefused() throws {
        #expect(throws: ZipFailure.damaged) {
            _ = try open(zip64Builder(.init(recordSignature: 0x0102_0304)))
        }
    }

    @Test func aZip64ArchiveOnSeveralDisksIsRefused() throws {
        #expect(throws: ZipFailure.foreignFeature) {
            _ = try open(zip64Builder(.init(diskCount: 2)))
        }
    }

    @Test func endRecordsThatDisagreeAreRefused() throws {
        var builder = zip64Builder()
        builder.entryCount = 2
        #expect(throws: ZipFailure.damaged) { _ = try open(builder) }
    }

    @Test func aMarkerWithoutZip64RecordsIsRefused() throws {
        var builder = RawZipBuilder([RawZipBuilder.Entry("a.txt")])
        builder.directoryOffset = 0xFFFF_FFFF
        #expect(throws: ZipFailure.damaged) { _ = try open(builder) }
    }

    @Test func anEntryOffsetIsTakenFromItsExtraField() throws {
        var entry = RawZipBuilder.Entry("a.txt")
        entry.claimedOffset = 0xFFFF_FFFF
        // An unknown field in front of it is skipped.
        entry.extra = [0x99, 0x99, 0x01, 0x00, 0xAB] + RawZipBuilder.zip64Extra(0)
        let reader = try open(RawZipBuilder([entry]))
        #expect(reader.entries.map(\.localHeaderOffset) == [0])
    }

    @Test(arguments: [
        [UInt8](), // none
        [0x01, 0x00, 0x04, 0x00, 0, 0, 0, 0], // four bytes instead of eight
        [0x01, 0x00, 0x08, 0x00, 0, 0], // cut off
        [0x01], // no room for a length
    ])
    func aDamagedOffsetFieldIsRefused(extra: [UInt8]) throws {
        var entry = RawZipBuilder.Entry("a.txt")
        entry.claimedOffset = 0xFFFF_FFFF
        entry.extra = extra
        #expect(throws: ZipFailure.damaged) { _ = try open(RawZipBuilder([entry])) }
    }
}
