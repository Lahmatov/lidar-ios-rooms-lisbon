import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Backup round trip")
struct BackupRoundTripTests {
    @Test(arguments: BackupImportMode.allCases)
    func anEmptyDeviceGetsTheSameFiles(mode: BackupImportMode) async throws {
        let source = try BackupTestDevice(settings: BackupTestDevice.customSettings)
        try source.populate()
        let archive = try await source.backup()
        let target = try BackupTestDevice()
        let importer = target.importer()

        let summary = try await importer.inspect(archiveAt: archive)
        #expect(summary.objectScanCount == 1)
        #expect(summary.roomScanCount == 1)
        #expect(summary.catalogItemCount == 3)

        let prepared = try await importer.prepareImport(archiveAt: archive, mode: mode) { _ in }
        let untouched = try target.tree()
        #expect(untouched.isEmpty)
        #expect(prepared.summary == summary)
        #expect(prepared.plan.scansAdded == 2)
        #expect(prepared.plan.catalogItemsAdded == 3)
        #expect(prepared.plan.filesSkipped == 0)

        let done = try await importer.commit(prepared)
        #expect(done == prepared.plan)
        let expected = try source.tree()
        let restored = try target.tree()
        #expect(restored == expected)
        #expect(target.isWorkFolderClean)
        #expect(!importer.hasInterruptedImport)

        let settings = target.settings.load()
        let wanted = mode == .replaceAll ? BackupTestDevice.customSettings : AppSettings.default
        #expect(settings == wanted)
        #expect(prepared.plan.replacesSettings == (mode == .replaceAll))
    }

    @Test func theDatesOfTheFilesAreRestored() async throws {
        let source = try BackupTestDevice()
        try source.addRoom(changedAt: TestDates.jan1)
        let archive = try await source.backup()
        let target = try BackupTestDevice()
        let importer = target.importer()
        _ = try await importer.commit(try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in })

        let dates = try BackupTestTree.dates(in: target.folder(.room, BackupTestIDs.room))
        #expect(dates.count == 6)
        #expect(Set(dates.values) == [TestDates.jan1])
    }

    @Test func theAppOpensWhatWasRestored() async throws {
        let source = try BackupTestDevice()
        try source.populate()
        let archive = try await source.backup()
        let target = try BackupTestDevice()
        let importer = target.importer()
        _ = try await importer.commit(try await importer.prepareImport(archiveAt: archive, mode: .replaceAll) { _ in })

        let rooms = try target.scans.list(.room)
        let objects = try target.scans.list(.object)
        #expect(rooms.map(\.id) == [BackupTestIDs.room])
        #expect(objects.map(\.id) == [BackupTestIDs.object])
        let folder = target.folder(.room, BackupTestIDs.room)
        let names = try LayoutFileStore().layoutNames(inScanFolder: folder)
        #expect(names == ["Cosy"])
        let draft = try LayoutDraftFileStore().loadDraft(inScanFolder: folder)
        #expect(draft?.savedAt == TestDates.jan1)
        let items = try target.catalog.loadItems()
        #expect(items.map(\.name) == ["Sofa", "Lamp", "Table"])
    }

    @Test func aSingleRoomBringsItsFurniture() async throws {
        let source = try BackupTestDevice()
        try source.populate()
        let archive = try await source.backup(.scan(id: BackupTestIDs.room, kind: .room))
        let target = try BackupTestDevice()
        let importer = target.importer()
        let plan = try await importer.commit(
            try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in }
        )

        #expect(plan.scansAdded == 1)
        #expect(plan.catalogItemsAdded == 2)
        let items = try target.catalog.loadItems()
        #expect(Set(items.map(\.id)) == [BackupTestIDs.sofa, BackupTestIDs.lamp])
        let sofa = try #require(items.first { $0.id == BackupTestIDs.sofa })
        let modelURL = try #require(target.catalog.modelURL(for: sofa))
        let model = try Data(contentsOf: modelURL)
        #expect(model == Data("sofa model".utf8))
    }

    @Test func recordsInspectPrepareAndCommit() async throws {
        let source = try BackupTestDevice()
        try source.populate()
        let archive = try await source.backup()
        let target = try BackupTestDevice()
        let monitor = PerformanceMonitor()
        let importer = target.importer(performance: monitor)
        let summary = try await importer.inspect(archiveAt: archive)
        _ = try await importer.commit(try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in })

        let samples = monitor.snapshot().recent
        #expect(samples.map(\.name) == [.backupInspect, .backupPrepare, .backupCommit])
        #expect(samples.first { $0.name == .backupPrepare }?.count == summary.fileCount)
    }

    @Test func prepareReportsProgressUpToOneHundredPercent() async throws {
        let source = try BackupTestDevice()
        try source.populate()
        let archive = try await source.backup()
        let target = try BackupTestDevice()
        let recorder = BackupTestRecorder<BackupProgress>()
        _ = try await target.importer().prepareImport(archiveAt: archive, mode: .merge) { recorder.append($0) }

        #expect(recorder.values.first?.phase == .preparing)
        #expect(recorder.values.last?.phase == .validating)
        #expect(recorder.values.last?.fraction == 1)
    }
}
