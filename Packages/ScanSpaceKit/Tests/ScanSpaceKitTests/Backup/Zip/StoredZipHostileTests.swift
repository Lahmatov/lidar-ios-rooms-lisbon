import Foundation
import Testing
@testable import ScanSpaceKit

/// One hand-made archive per rule of `StoredZipReader`. Each differs from a valid one in
/// a single point, so the test shows which rule refuses it.
@Suite("Stored ZIP: hostile archives")
struct StoredZipHostileTests {
    let temp: TemporaryDirectory
    let archiveURL: URL

    init() throws {
        temp = try TemporaryDirectory()
        archiveURL = temp.url.appending(path: "hostile.zip", directoryHint: .notDirectory)
    }

    private func open(bytes: Data) throws -> StoredZipReader {
        try bytes.write(to: archiveURL)
        return try StoredZipReader(url: archiveURL)
    }

    private func open(_ builder: RawZipBuilder) throws -> StoredZipReader {
        try open(bytes: builder.data())
    }

    /// Opens an archive with a valid entry in front of a changed one.
    private func open(changing change: (inout RawZipBuilder.Entry) -> Void) throws -> StoredZipReader {
        var entry = RawZipBuilder.Entry("Rooms/plan.json")
        change(&entry)
        return try open(RawZipBuilder([RawZipBuilder.Entry("first.txt"), entry]))
    }

    /// Opens an archive with one valid entry and a changed end record.
    private func open(changingEnd change: (inout RawZipBuilder) -> Void) throws -> StoredZipReader {
        var builder = RawZipBuilder([RawZipBuilder.Entry("a.txt")])
        change(&builder)
        return try open(builder)
    }

    // MARK: The unchanged archive

    @Test func theUnchangedArchiveOpens() throws {
        let reader = try open(changing: { _ in })
        #expect(reader.entries.map(\.path) == ["first.txt", "Rooms/plan.json"])
        let data = try reader.readData(of: reader.entries[1], maxBytes: 100)
        #expect(data == Data("data".utf8))
    }

    @Test func commentsAndLocalExtraFieldsAreSkipped() throws {
        var entry = RawZipBuilder.Entry("a.txt")
        entry.comment = Array("note".utf8)
        entry.localExtra = [1, 2, 3, 4, 5]
        var builder = RawZipBuilder([entry, RawZipBuilder.Entry("b.txt", "second")])
        builder.comment = Array("PK\u{5}\u{6} is not the end of this archive".utf8)
        let reader = try open(builder)
        let first = try reader.readData(of: reader.entries[0], maxBytes: 100)
        let second = try reader.readData(of: reader.entries[1], maxBytes: 100)
        #expect(first == Data("data".utf8))
        #expect(second == Data("second".utf8))
    }

    // MARK: Not a ZIP file

    @Test func anEmptyFileIsNotAZIP() throws {
        #expect(throws: ZipFailure.incomplete) { _ = try open(bytes: Data()) }
    }

    @Test func otherDataIsNotAZIP() throws {
        // Longer than the part of the file that is searched.
        #expect(throws: ZipFailure.incomplete) {
            _ = try open(bytes: Data(repeating: 0x50, count: 70_000))
        }
    }

    @Test func aTruncatedArchiveIsRefused() throws {
        let whole = RawZipBuilder([RawZipBuilder.Entry("a.txt")]).data()
        #expect(throws: ZipFailure.incomplete) { _ = try open(bytes: whole.dropLast()) }
        #expect(throws: ZipFailure.incomplete) { _ = try open(bytes: whole.prefix(60)) }
    }

    @Test func anArchiveCutAtTheFrontIsRefused() throws {
        let whole = RawZipBuilder([RawZipBuilder.Entry("a.txt")]).data()
        #expect(throws: ZipFailure.damaged) { _ = try open(bytes: whole.dropFirst()) }
    }

    @Test func dataAfterTheEndIsRefused() throws {
        let whole = RawZipBuilder([RawZipBuilder.Entry("a.txt")]).data()
        #expect(throws: ZipFailure.incomplete) { _ = try open(bytes: whole + Data([0])) }
    }

    // MARK: End record

    @Test func severalDisksAreRefused() throws {
        #expect(throws: ZipFailure.foreignFeature) { _ = try open(changingEnd: { $0.disk = 1 }) }
        #expect(throws: ZipFailure.foreignFeature) { _ = try open(changingEnd: { $0.entryCountOnDisk = 0 }) }
        #expect(throws: ZipFailure.foreignFeature) { _ = try open(changing: { $0.disk = 1 }) }
    }

    @Test func aWrongEntryCountIsRefused() throws {
        #expect(throws: ZipFailure.damaged) { _ = try open(changingEnd: { $0.entryCount = 0 }) }
        #expect(throws: ZipFailure.damaged) { _ = try open(changingEnd: { $0.entryCount = 2 }) }
    }

    @Test func aDirectoryOutsideTheFileIsRefused() throws {
        #expect(throws: ZipFailure.damaged) { _ = try open(changingEnd: { $0.directoryOffset = 1_000_000 }) }
        #expect(throws: ZipFailure.damaged) { _ = try open(changingEnd: { $0.directorySize = 1_000_000 }) }
    }

    @Test func aDirectoryAboveTheLimitIsRefused() throws {
        #expect(throws: ZipFailure.directoryTooLong) {
            _ = try open(changingEnd: { $0.directorySize = 60_000_001 })
        }
    }

    // MARK: Entry features

    @Test func aCompressedEntryIsRefused() throws {
        #expect(throws: BackupError.compressedEntry) { _ = try open(changing: { $0.method = 8 }) }
    }

    @Test func anEncryptedEntryIsRefused() throws {
        #expect(throws: BackupError.unsafeEntry(.encrypted)) { _ = try open(changing: { $0.flags = 0x0801 }) }
    }

    @Test func aDataDescriptorIsRefused() throws {
        #expect(throws: ZipFailure.foreignFeature) { _ = try open(changing: { $0.flags = 0x0808 }) }
    }

    @Test func aSymbolicLinkIsRefused() throws {
        #expect(throws: BackupError.unsafeEntry(.symbolicLink)) {
            _ = try open(changing: { $0.externalAttributes = 0xA1FF_0000 })
        }
        // The same made on a Mac (host 19).
        #expect(throws: BackupError.unsafeEntry(.symbolicLink)) {
            _ = try open(changing: {
                $0.madeBy = 0x1314
                $0.externalAttributes = 0xA1FF_0000
            })
        }
    }

    @Test func anEntryWithoutAFileTypeIsARegularFile() throws {
        let reader = try open(changing: { $0.externalAttributes = 0 })
        #expect(reader.entries.count == 2)
    }

    @Test func aDirectoryEntryIsRefused() throws {
        #expect(throws: BackupError.unsafeEntry(.directoryEntry)) {
            _ = try open(RawZipBuilder([RawZipBuilder.Entry("Rooms/", "")]))
        }
    }

    // MARK: Names

    @Test func anEmptyNameIsRefused() throws {
        #expect(throws: BackupError.unsafeEntry(.emptyPath)) {
            _ = try open(RawZipBuilder([RawZipBuilder.Entry("")]))
        }
    }

    @Test(arguments: [
        [0xFF, 0x61], // never valid
        [0x61, 0xC3], // cut off
        [0xC0, 0xAF], // overlong form of "/"
        [0xED, 0xA0, 0x80], // a surrogate
    ] as [[UInt8]])
    func aNameThatIsNotUTF8IsRefused(name: [UInt8]) throws {
        let entry = RawZipBuilder.Entry(nameBytes: name, data: [])
        #expect(throws: BackupError.unsafeEntry(.notUTF8)) { _ = try open(RawZipBuilder([entry])) }
    }

    @Test func aDuplicateNameIsRefused() throws {
        let entries = [RawZipBuilder.Entry("a.txt", "one"), RawZipBuilder.Entry("a.txt", "two")]
        #expect(throws: BackupError.unsafeEntry(.duplicate)) { _ = try open(RawZipBuilder(entries)) }
    }

    @Test func aDifferentLocalNameIsRefused() throws {
        #expect(throws: ZipFailure.damaged) {
            _ = try open(changing: { $0.localName = Array("Rooms/PLAN.json".utf8) })
        }
        #expect(throws: ZipFailure.damaged) {
            _ = try open(changing: { $0.localName = Array("Rooms/plan.js".utf8) })
        }
    }

    // MARK: Sizes

    @Test func sizesThatDisagreeAreRefused() throws {
        #expect(throws: BackupError.sizeMismatch("plan.json")) {
            _ = try open(changing: { $0.compressedSize = 3 })
        }
        #expect(throws: BackupError.sizeMismatch("plan.json")) {
            _ = try open(changing: { $0.localSize = 3 })
        }
        #expect(throws: BackupError.sizeMismatch("plan.json")) {
            _ = try open(changing: { $0.localCompressedSize = 3 })
        }
    }

    @Test func aSizeAboveTheFileLimitIsRefused() throws {
        #expect(throws: ZipFailure.entryTooLarge) {
            _ = try open(changing: { $0.declareSize(0xFFFF_FFFF) })
        }
    }

    @Test func sizesLargerThanTheArchiveAreRefused() throws {
        #expect(throws: ZipFailure.largerThanArchive) {
            _ = try open(changing: { $0.declareSize(1_000_000) })
        }
    }

    @Test func aTotalAboveTheLimitIsRefused() throws {
        // 17 entries of nearly 4 GiB declare 68 GiB; the limit is 64.
        let entries = (0..<17).map { (index: Int) -> RawZipBuilder.Entry in
            var entry = RawZipBuilder.Entry("file\(index)")
            entry.declareSize(0xFFFF_FFFE)
            return entry
        }
        #expect(throws: ZipFailure.totalTooLarge) { _ = try open(RawZipBuilder(entries)) }
    }

    // MARK: Data ranges

    @Test func anOffsetOutsideTheFileIsRefused() throws {
        #expect(throws: ZipFailure.damaged) { _ = try open(changing: { $0.claimedOffset = 1_000_000 }) }
    }

    @Test func anOffsetThatIsNotALocalHeaderIsRefused() throws {
        #expect(throws: ZipFailure.damaged) { _ = try open(changing: { $0.localSignature = 0x0102_0304 }) }
    }

    @Test func dataThatRunsIntoTheDirectoryIsRefused() throws {
        // 100 bytes instead of 4: less than the archive holds, more than lie before the
        // directory.
        #expect(throws: ZipFailure.damaged) { _ = try open(changing: { $0.declareSize(100) }) }
    }

    @Test func overlappingEntriesAreRefused() throws {
        // The data of the first entry is a complete record of the second one, and the
        // directory lists both.
        var inner = RawZipBuilder.Entry("inner.txt")
        let outer = RawZipBuilder.Entry(nameBytes: Array("a".utf8), data: RawZipBuilder.localRecord(inner))
        inner.isWritten = false
        inner.claimedOffset = 31 // 30 bytes of header and the name "a"
        #expect(throws: ZipFailure.damaged) { _ = try open(RawZipBuilder([outer, inner])) }
    }

    @Test func aLocalHeaderWithOtherFeaturesIsRefused() throws {
        #expect(throws: ZipFailure.damaged) { _ = try open(changing: { $0.localMethod = 8 }) }
        #expect(throws: ZipFailure.damaged) { _ = try open(changing: { $0.localFlags = 0x0801 }) }
    }

    // MARK: Checksums

    @Test func aWrongChecksumIsFoundWhenTheDataIsRead() throws {
        let reader = try open(changing: {
            $0.crc = 1
            $0.localCRC = 1
        })
        let entry = reader.entries[1]
        let output = temp.url.appending(path: "out.json", directoryHint: .notDirectory)

        #expect(throws: BackupError.checksumMismatch("plan.json")) {
            _ = try reader.readData(of: entry, maxBytes: 100)
        }
        #expect(throws: BackupError.checksumMismatch("plan.json")) {
            try reader.extract(entry, to: output) { _ in }
        }
        #expect(!ZipTestFiles.exists(output))
    }

    @Test func checksumsThatDisagreeAreRefused() throws {
        #expect(throws: BackupError.checksumMismatch("plan.json")) {
            _ = try open(changing: { $0.localCRC = 1 })
        }
    }

    @Test func aFileCutAfterOpeningIsASizeMismatch() throws {
        let reader = try open(changing: { _ in })
        let handle = try FileHandle(forWritingTo: archiveURL)
        try handle.truncate(atOffset: 20)
        try handle.close()

        #expect(throws: BackupError.sizeMismatch("first.txt")) {
            _ = try reader.readData(of: reader.entries[0], maxBytes: 100)
        }
    }
}
