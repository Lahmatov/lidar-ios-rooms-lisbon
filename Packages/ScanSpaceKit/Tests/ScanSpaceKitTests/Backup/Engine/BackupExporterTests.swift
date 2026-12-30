import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupExporter")
struct BackupExporterTests {
    private let device: BackupTestDevice

    init() throws {
        device = try BackupTestDevice()
    }

    private func manifest(of url: URL) throws -> BackupManifest {
        try BackupArchiveInspector.withArchive(at: url) { $0.manifest }
    }

    private func paths(in url: URL) throws -> Set<String> {
        Set(try manifest(of: url).files.map(\.path))
    }

    private var temporaryNames: [String] {
        (try? BackupFileSystem.names(in: device.locations.temporaryURL)) ?? []
    }

    // MARK: Content

    @Test func aWholeBackupListsEveryFileAndTheSettings() async throws {
        try device.populate()
        let url = try await device.backup()

        let expected = Set(try device.tree().keys).union(["settings.json"])
        let exported = try paths(in: url)
        #expect(exported == expected)
    }

    @Test func theManifestIsTheLastEntryAndDescribesTheArchive() async throws {
        try device.populate()
        let url = try await device.backup()

        let reader = try StoredZipReader(url: url)
        defer { reader.close() }
        let last = reader.entries.last?.path
        #expect(last == "manifest.json")

        let written = try manifest(of: url)
        #expect(written.formatVersion == BackupFormat.currentVersion)
        #expect(written.appVersion == "0.1.0 (1)")
        #expect(written.createdAt == TestDates.jan3)
        #expect(written.scope == .everything)
        let meta = written.files.first { $0.path.hasPrefix("Objects/") && $0.path.hasSuffix("/meta.json") }
        #expect(meta?.modifiedAt == TestDates.jan2)
    }

    @Test func checkpointPartialAndHiddenFilesStayOutButTheDraftIsIn() async throws {
        try device.populate()
        let object = "Objects/" + BackupTestIDs.object.uuidString
        let room = "Rooms/" + BackupTestIDs.room.uuidString
        try device.write("cache", to: object + "/Checkpoint/state.bin")
        try device.write("half", to: object + "/model.partial.usdz")
        try device.write("hidden", to: object + "/.DS_Store")
        try device.write("hidden", to: room + "/.hidden/file.json")
        let link = device.locations.documentsURL.appending(path: object + "/link.usdz", directoryHint: .notDirectory)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: device.folder(.object, BackupTestIDs.object)
        )

        let exported = try paths(in: try await device.backup())

        #expect(!exported.contains(object + "/Checkpoint/state.bin"))
        #expect(!exported.contains(object + "/model.partial.usdz"))
        #expect(!exported.contains(object + "/.DS_Store"))
        #expect(!exported.contains(room + "/.hidden/file.json"))
        #expect(!exported.contains(object + "/link.usdz"))
        #expect(exported.contains(object + "/model.usdz"))
        #expect(exported.contains(room + "/.layout-draft.json"))
    }

    @Test func foldersThatAreNoScansStayOut() async throws {
        try device.populate()
        try device.write("x", to: "Objects/Notes/meta.json")
        try device.write("x", to: "Objects/" + BackupTestIDs.make(9).uuidString + "/model.usdz")
        try device.write("x", to: "Catalog/Notes/model.usdz")
        try device.write("x", to: "Other/file.txt")

        let exported = try paths(in: try await device.backup())

        let strangers = exported.filter { path in
            path.contains("Notes") || path.contains(BackupTestIDs.make(9).uuidString) || path.hasPrefix("Other")
        }
        #expect(strangers.isEmpty)
    }

    @Test func aFileWithAPathTheRulesRefuseIsSkipped() async throws {
        try device.populate()
        let object = "Objects/" + BackupTestIDs.object.uuidString
        try device.write("deep", to: object + "/a/b/c/d/e/f/deep.txt")
        try device.write("fine", to: object + "/a/b/c/d/e/fine.txt")

        let exported = try paths(in: try await device.backup())

        #expect(!exported.contains(object + "/a/b/c/d/e/f/deep.txt"))
        #expect(exported.contains(object + "/a/b/c/d/e/fine.txt"))
    }

    /// The Mac that runs the tests cannot hold two such files, an iPhone can.
    @Test func ofTwoPathsThatDifferOnlyInCaseTheFirstIsKept() throws {
        let folder = "Objects/" + BackupTestIDs.object.uuidString
        var paths = BackupPathSet()
        let first = paths.insert(try BackupArchivePath(folder + "/Photo.jpg"))
        let sameName = paths.insert(try BackupArchivePath(folder + "/photo.jpg"))
        let fileAsFolder = paths.insert(try BackupArchivePath(folder + "/PHOTO.jpg/a.txt"))
        let nested = paths.insert(try BackupArchivePath(folder + "/Images/a.jpg"))
        let folderAsFile = paths.insert(try BackupArchivePath(folder + "/images"))
        let sibling = paths.insert(try BackupArchivePath(folder + "/Images/b.jpg"))
        #expect(first)
        #expect(!sameName)
        #expect(!fileAsFolder)
        #expect(nested)
        #expect(!folderAsFile)
        #expect(sibling)
    }

    // MARK: One scan

    @Test func aSingleRoomCarriesOnlyTheItemsItUsesAndNoSettings() async throws {
        try device.populate()
        let result = try await device.exporter().export(.scan(id: BackupTestIDs.room, kind: .room)) { _ in }

        let exported = try paths(in: result.archiveURL)
        let others = exported.filter { !$0.hasPrefix("Rooms/" + BackupTestIDs.room.uuidString + "/") }
        let sofa = "Catalog/" + BackupTestIDs.sofa.uuidString
        #expect(others == ["Catalog/catalog.json", sofa + "/model.usdz", sofa + "/thumbnail.jpg"])
        #expect(result.summary.scope == .singleScan)
        #expect(result.summary.catalogItemCount == 2)
        #expect(!result.summary.includesSettings)

        let items = try BackupArchiveInspector.withArchive(at: result.archiveURL) { archive -> [FurnitureItem] in
            let entry = try #require(archive.entries.first { $0.path.location == .catalogFile })
            return try CatalogCodec.decode(archive.reader.readData(of: entry.info, maxBytes: 1_000_000))
        }
        #expect(Set(items.map(\.id)) == [BackupTestIDs.sofa, BackupTestIDs.lamp])
    }

    @Test func aSingleObjectCarriesNoCatalog() async throws {
        try device.populate()
        let result = try await device.exporter().export(.scan(id: BackupTestIDs.object, kind: .object)) { _ in }

        let exported = try paths(in: result.archiveURL)
        let others = exported.filter { !$0.hasPrefix("Objects/" + BackupTestIDs.object.uuidString + "/") }
        #expect(others.isEmpty)
        #expect(result.archiveURL.lastPathComponent == "Mug-ScanSpace.zip")
    }

    @Test func aScanThatIsGoneIsReported() async throws {
        let exporter = device.exporter()
        let expected = BackupError.sourceUnreadable("This scan no longer exists.")
        let exportError = await backupFailure {
            try await exporter.export(.scan(id: BackupTestIDs.room, kind: .room)) { _ in }
        }
        let estimateError = await backupFailure {
            try await exporter.estimate(.scan(id: BackupTestIDs.room, kind: .room))
        }
        #expect(exportError == expected)
        #expect(estimateError == expected)
        #expect(temporaryNames.isEmpty)
    }

    // MARK: Estimate, names, measurements

    @Test func theEstimateMatchesTheArchive() async throws {
        try device.populate()
        let estimate = try await device.exporter().estimate(.everything)
        let result = try await device.exporter().export(.everything) { _ in }
        #expect(estimate.fileCount == result.summary.fileCount)
        #expect(estimate.totalBytes == result.summary.totalBytes)
        #expect(result.summary.objectScanCount == 1)
        #expect(result.summary.roomScanCount == 1)
        #expect(result.summary.layoutCount == 1)
        #expect(result.summary.furnitureModelCount == 2)
        #expect(result.summary.catalogItemCount == 3)
        #expect(result.summary.includesSettings)
    }

    @Test func anEmptyDeviceStillExportsItsSettings() async throws {
        let exported = try paths(in: try await device.backup())
        #expect(exported == ["settings.json"])
    }

    @Test func archiveNames() throws {
        let utc = try #require(TimeZone(identifier: "UTC"))
        let whole = BackupArchiveName.wholeBackup(at: TestDates.jan1.addingTimeInterval(9 * 3_600 + 5 * 60), timeZone: utc)
        #expect(whole == "ScanSpace-Backup-2026-01-01-0905.zip")
        #expect(BackupArchiveName.singleScan(named: "Flat 3/B: kitchen") == "Flat 3-B- kitchen-ScanSpace.zip")
        #expect(BackupArchiveName.singleScan(named: "..") == "Scan-ScanSpace.zip")
        let long = BackupArchiveName.singleScan(named: String(repeating: "ä", count: 300))
        #expect(long.utf8.count <= BackupArchiveName.maxBytes)
        #expect(long.hasSuffix("ä-ScanSpace.zip"))
    }

    @Test func recordsTheExportWithItsFileCount() async throws {
        try device.populate()
        let monitor = PerformanceMonitor()
        let result = try await device.exporter(performance: monitor).export(.everything) { _ in }
        let sample = monitor.snapshot().recent.first { $0.name == .backupExport }
        #expect(sample?.count == result.summary.fileCount)
    }

    @Test func progressEndsAtOneHundredPercentAndNeverGoesBack() async throws {
        try device.populate()
        let recorder = BackupTestRecorder<BackupProgress>()
        _ = try await device.exporter().export(.everything) { recorder.append($0) }
        let fractions = recorder.values.map(\.fraction)
        #expect(recorder.values.first?.phase == .preparing)
        #expect(recorder.values.last?.phase == .finishing)
        #expect(fractions.last == 1)
        #expect(fractions == fractions.sorted())
    }

    @Test func progressIsThrottledWithinAPhase() {
        let recorder = BackupTestRecorder<Int64>()
        var uptime: TimeInterval = 100
        let reporter = BackupProgressReporter(handler: { recorder.append($0.completedBytes) }, uptime: { uptime })
        for step in 0..<10 {
            uptime = 100 + Double(step) * 0.03
            reporter.report(BackupProgress(phase: .copying, completedBytes: Int64(step), totalBytes: 10))
        }
        reporter.report(BackupProgress(phase: .copying, completedBytes: 10, totalBytes: 10), isFinal: true)
        #expect(recorder.values == [0, 4, 8, 10])
    }

    // MARK: Failures

    @Test func notEnoughSpaceWritesNothing() async throws {
        try device.populate()
        let exporter = device.exporter(diskSpace: BackupFakeDiskSpace(bytes: 1_000))
        let error = await backupFailure { try await exporter.export(.everything) { _ in } }
        guard case .notEnoughDiskSpace(let required, let available)? = error else {
            Issue.record("Expected a disk space error, got \(String(describing: error))")
            return
        }
        #expect(required > BackupLimits.diskSpaceMarginBytes)
        #expect(available == 1_000)
        #expect(temporaryNames.isEmpty)
    }

    @Test func aFileTheFormatCannotHoldIsNamedBeforeAnythingIsWritten() async throws {
        try device.populate()
        let object = "Objects/" + BackupTestIDs.object.uuidString
        try device.write("", to: object + "/huge.bin")
        let url = device.locations.documentsURL.appending(path: object + "/huge.bin", directoryHint: .notDirectory)
        let handle = try FileHandle(forWritingTo: url)
        // Sparse: takes no space on disk.
        try handle.truncate(atOffset: UInt64(BackupLimits.maxFileBytes) + 1)
        try handle.close()

        let exporter = device.exporter()
        let error = await backupFailure { try await exporter.export(.everything) { _ in } }
        #expect(error == .fileTooLarge("huge.bin"))
        #expect(temporaryNames.isEmpty)
    }

    @Test func cancellingLeavesNoArchive() async throws {
        try device.populate()
        let before = try device.tree()
        let exporter = device.exporter()
        let canceller = BackupTaskCanceller()
        let task = Task {
            try await exporter.export(.everything) { progress in
                if progress.phase == .copying { canceller.cancelTask() }
            }
        }
        canceller.set { task.cancel() }
        let error = await backupFailure { try await task.value }

        #expect(error == .cancelled)
        #expect(temporaryNames.isEmpty)
        let after = try device.tree()
        #expect(after == before)
    }

    // MARK: Cleaning up

    @Test func removingAnExportDeletesItsFolder() async throws {
        try device.populate()
        let exporter = device.exporter()
        let result = try await exporter.export(.everything) { _ in }
        #expect(temporaryNames.count == 1)
        await exporter.removeExportedArchive(result)
        #expect(temporaryNames.isEmpty)
    }

    @Test func removingNeverTouchesOtherFolders() async throws {
        try device.populate()
        let exporter = device.exporter()
        var result = try await exporter.export(.scan(id: BackupTestIDs.object, kind: .object)) { _ in }
        let before = try device.tree()
        result.archiveURL = device.folder(.object, BackupTestIDs.object).appending(path: "model.usdz")
        await exporter.removeExportedArchive(result)
        let after = try device.tree()
        #expect(after == before)
    }

    @Test func onlyOldExportFoldersAreStale() async throws {
        let old = try await device.exporter().export(.everything) { _ in }
        let recent = try await device.exporter().export(.everything) { _ in }
        let oldFolder = old.archiveURL.deletingLastPathComponent()
        let oldDate = Date().addingTimeInterval(-3_600)
        for url in [old.archiveURL, oldFolder] {
            try FileManager.default.setAttributes(
                [.modificationDate: oldDate], ofItemAtPath: url.path(percentEncoded: false)
            )
        }
        let other = device.locations.temporaryURL.appending(path: "other", directoryHint: .notDirectory)
        try Data().write(to: other)

        device.exporter(now: Date()).removeStaleExports()

        #expect(!BackupFileSystem.exists(oldFolder))
        #expect(BackupFileSystem.exists(recent.archiveURL))
        #expect(BackupFileSystem.exists(other))
    }
}
