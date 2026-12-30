import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupManifestCodec")
struct BackupManifestCodecTests {
    private static let sha = String(repeating: "0a", count: 32)
    private static let idA = "0A1B2C3D-0000-4000-8000-00000000000A"
    private static let idB = "0A1B2C3D-0000-4000-8000-00000000000B"

    private func file(
        _ path: String,
        size: Int64 = 1,
        sha256: String = BackupManifestCodecTests.sha
    ) -> BackupFileEntry {
        BackupFileEntry(path: path, size: size, sha256: sha256, modifiedAt: TestDates.jan1)
    }

    private func manifest(_ files: [BackupFileEntry], version: Int = 1) -> BackupManifest {
        BackupManifest(
            formatVersion: version,
            appVersion: "0.1.0 (1)",
            createdAt: TestDates.jan2,
            scope: .everything,
            files: files
        )
    }

    private func encoded(_ files: [BackupFileEntry], version: Int = 1) throws -> Data {
        try BackupManifestCodec.encode(manifest(files, version: version))
    }

    // MARK: Round trip

    @Test func aManifestSurvivesTheRoundTrip() throws {
        let original = manifest([file("settings.json", size: 0), file("Catalog/catalog.json", size: 4_294_967_294)])
        let data = try BackupManifestCodec.encode(original)
        let decoded = try BackupManifestCodec.decode(data)
        #expect(decoded == original)
        #expect(decoded.totalBytes == 4_294_967_294)
    }

    @Test func datesAreCutToWholeSeconds() throws {
        let entry = BackupFileEntry(
            path: "settings.json",
            size: 1,
            sha256: BackupManifestCodecTests.sha,
            modifiedAt: TestDates.jan1.addingTimeInterval(0.9)
        )
        let original = BackupManifest(
            appVersion: "1",
            createdAt: TestDates.jan2.addingTimeInterval(0.5),
            scope: .singleScan,
            files: [entry]
        )
        #expect(entry.modifiedAt == TestDates.jan1)
        #expect(original.createdAt == TestDates.jan2)
        let data = try BackupManifestCodec.encode(original)
        let decoded = try BackupManifestCodec.decode(data)
        #expect(decoded == original)
    }

    @Test func filesAreSortedByPath() {
        let sorted = manifest([file("settings.json"), file("Catalog/catalog.json")])
        #expect(sorted.files.map(\.path) == ["Catalog/catalog.json", "settings.json"])
    }

    @Test func aHandWrittenManifestIsRead() throws {
        let json = """
        {
          "appVersion": "0.1.0 (1)",
          "createdAt": "2026-01-02T00:00:00Z",
          "files": [
            {
              "modifiedAt": "2026-01-01T00:00:00Z",
              "path": "settings.json",
              "sha256": "\(BackupManifestCodecTests.sha)",
              "size": 1
            }
          ],
          "formatVersion": 1,
          "scope": "everything"
        }
        """
        let decoded = try BackupManifestCodec.decode(Data(json.utf8))
        #expect(decoded == manifest([file("settings.json")]))
    }

    // MARK: Refusals

    @Test(arguments: ["", "[]", "{}", "{\"formatVersion\": \"1\"}", "{\"formatVersion\": 1}"])
    func dataThatIsNotAManifestIsRefused(text: String) {
        #expect(throws: BackupError.notABackup("Its manifest can't be read.")) {
            _ = try BackupManifestCodec.decode(Data(text.utf8))
        }
    }

    @Test(arguments: [2, 99, 0, -1])
    func otherVersionsAreRefused(version: Int) throws {
        let data = try encoded([], version: version)
        #expect(throws: BackupError.unsupportedVersion(version)) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    @Test func aNewerVersionIsNamedEvenWhenTheRestIsUnknown() {
        #expect(throws: BackupError.unsupportedVersion(2)) {
            _ = try BackupManifestCodec.decode(Data("{\"formatVersion\": 2, \"files\": \"new\"}".utf8))
        }
    }

    @Test func aPathListedTwiceIsRefused() throws {
        let data = try encoded([file("settings.json"), file("settings.json")])
        #expect(throws: BackupError.unsafeEntry(.duplicate)) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    @Test func aMalformedChecksumIsRefused() throws {
        let data = try encoded([file("settings.json", sha256: "abc")])
        #expect(throws: BackupError.notABackup("Its manifest holds an invalid checksum.")) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    @Test(arguments: [Int64(-1), Int64.min, 0xFFFF_FFFF, Int64.max])
    func aSizeOutsideTheLimitsIsRefused(size: Int64) throws {
        let data = try encoded([file("settings.json", size: size)])
        #expect(throws: BackupError.limitExceeded("One of its files is too large.")) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    @Test func aTotalAboveTheLimitIsRefused() throws {
        // 17 files of nearly 4 GiB; the limit is 64 GiB.
        let files = (0..<17).map { file("file\($0)", size: 0xFFFF_FFFE) }
        let data = try encoded(files)
        #expect(throws: BackupError.limitExceeded("Its files are too large in total.")) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    @Test func tooManyFilesAreRefusedBeforeEncoding() {
        // `manifest.json` is an entry too, so 99,999 files are the most.
        let files = Array(repeating: file("settings.json"), count: 100_000)
        let tooMany = manifest(files)
        #expect(throws: BackupError.limitExceeded("It holds too many files.")) {
            _ = try BackupManifestCodec.encode(tooMany)
        }
    }

    @Test func aManifestAboveTheByteLimitIsNotParsed() {
        let data = Data(count: BackupLimits.maxManifestBytes + 1)
        #expect(throws: BackupError.limitExceeded("Its list of files is too long.")) {
            _ = try BackupManifestCodec.decode(data)
        }
    }

    // MARK: Checksum form

    @Test func onlySixtyFourLowerCaseHexDigitsAreAChecksum() {
        let valid = String(repeating: "0123456789abcdef", count: 4)
        #expect(BackupManifestCodec.isSHA256(valid))
        #expect(!BackupManifestCodec.isSHA256(""))
        #expect(!BackupManifestCodec.isSHA256(String(valid.dropLast())))
        #expect(!BackupManifestCodec.isSHA256(valid + "0"))
        #expect(!BackupManifestCodec.isSHA256(valid.uppercased()))
        #expect(!BackupManifestCodec.isSHA256(String(valid.dropLast()) + "g"))
        #expect(!BackupManifestCodec.isSHA256(String(valid.dropLast()) + "\u{FF11}"))
    }

    // MARK: Summary

    @Test func theSummaryCountsWhatThePathsName() {
        let objectA = "Objects/\(BackupManifestCodecTests.idA)"
        let roomA = "Rooms/\(BackupManifestCodecTests.idA)"
        let roomB = "Rooms/\(BackupManifestCodecTests.idB)"
        let item = "Catalog/\(BackupManifestCodecTests.idA)"
        let source = manifest([
            file(objectA + "/meta.json", size: 10),
            file(objectA + "/Images/IMG_0001.HEIC", size: 20),
            file(objectA + "/layouts/not-a-layout.json"), // objects have no layouts
            file(roomA + "/meta.json"),
            file(roomA + "/layouts/One.json"),
            file(roomA + "/layouts/Two.json"),
            file(roomA + "/layouts/notes.txt"),
            file(roomA + "/.layout-draft.json"),
            file(roomB + "/layouts/One.json"),
            file("Catalog/catalog.json"),
            file(item + "/model.usdz"),
            file(item + "/thumbnail.jpg"),
            file("settings.json"),
        ])

        let summary = BackupArchiveSummary(manifest: source)

        let expected = BackupArchiveSummary(
            formatVersion: 1,
            appVersion: "0.1.0 (1)",
            createdAt: TestDates.jan2,
            scope: .everything,
            objectScanCount: 1,
            roomScanCount: 2,
            layoutCount: 3,
            furnitureModelCount: 1,
            catalogItemCount: nil,
            includesSettings: true,
            fileCount: 13,
            totalBytes: 41
        )
        #expect(summary == expected)
    }

    @Test func theSummaryLeavesOutPathsThatBreakTheRules() {
        let summary = BackupArchiveSummary(manifest: manifest([
            file("Rooms/not-a-uuid/meta.json"),
            file("../settings.json"),
        ]))
        #expect(summary.roomScanCount == 0)
        #expect(!summary.includesSettings)
        #expect(summary.fileCount == 2)
    }

    @Test func theSummaryOfAnEmptyManifestIsEmpty() {
        let summary = BackupArchiveSummary(manifest: manifest([]))
        #expect(summary.objectScanCount == 0)
        #expect(summary.fileCount == 0)
        #expect(summary.totalBytes == 0)
    }
}
