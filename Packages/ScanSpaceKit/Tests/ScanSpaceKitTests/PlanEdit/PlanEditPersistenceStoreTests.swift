import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanEditFileStore")
struct PlanEditPersistenceStoreTests {
    typealias Fixtures = PlanEditPersistenceFixtures

    private let temp: TemporaryDirectory
    private let store = PlanEditFileStore()
    private let damaged = Data("damaged".utf8)
    private let newer = Data(#"{"schemaVersion":99}"#.utf8)

    init() throws {
        temp = try TemporaryDirectory()
    }

    private var folder: URL { temp.url }
    private var fileURL: URL { RoomScanLayout.planEditURL(in: temp.url) }
    private var backupURL: URL { RoomScanLayout.planEditBackupURL(in: temp.url) }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func aMissingFileLoadsAsNil() throws {
        let loaded = try store.loadPlanEdit(inScanFolder: folder)
        #expect(loaded == nil)
    }

    @Test func roundTripsAndOverwrites() throws {
        try store.savePlanEdit(Fixtures.document, inScanFolder: folder)
        let first = try store.loadPlanEdit(inScanFolder: folder)
        #expect(first == Fixtures.document)

        var replacement = Fixtures.document
        replacement.locks = []
        try store.savePlanEdit(replacement, inScanFolder: folder)
        let second = try store.loadPlanEdit(inScanFolder: folder)
        #expect(second == replacement)
        let hasBackup = exists(backupURL)
        #expect(!hasBackup)
    }

    @Test func saveAndRemoveLeaveTheScanFileUntouched() throws {
        let scanURL = RoomScanLayout.floorPlanURL(in: folder)
        let scanBytes = try FloorPlanCodec.encode(Fixtures.scan)
        try scanBytes.write(to: scanURL)

        try store.savePlanEdit(Fixtures.document, inScanFolder: folder)
        try store.removePlanEdit(inScanFolder: folder, overwrite: .onlyReadable)

        let after = try Data(contentsOf: scanURL)
        let hasEdit = exists(fileURL)
        #expect(after == scanBytes)
        #expect(!hasEdit)
    }

    @Test func neverCreatesTheScanFolder() {
        let missing = temp.url.appending(path: "deleted", directoryHint: .isDirectory)
        #expect(throws: PlanEditError.writeFailed("The room scan no longer exists.")) {
            try store.savePlanEdit(Fixtures.document, inScanFolder: missing)
        }
        let created = exists(missing)
        #expect(!created)
    }

    @Test func aDamagedFileIsNeitherReplacedNorRemoved() throws {
        try damaged.write(to: fileURL)
        #expect(throws: PlanEditError.self) {
            try store.loadPlanEdit(inScanFolder: folder)
        }
        #expect(throws: PlanEditError.existingFileNotReadable) {
            try store.savePlanEdit(Fixtures.document, inScanFolder: folder)
        }
        #expect(throws: PlanEditError.existingFileNotReadable) {
            try store.removePlanEdit(inScanFolder: folder, overwrite: .onlyReadable)
        }
        let bytes = try Data(contentsOf: fileURL)
        #expect(bytes == damaged)
    }

    @Test func aNewerFileIsNotReplaced() throws {
        try newer.write(to: fileURL)
        #expect(throws: PlanEditError.unsupportedSchemaVersion(99)) {
            try store.loadPlanEdit(inScanFolder: folder)
        }
        #expect(throws: PlanEditError.existingFileNotReadable) {
            try store.savePlanEdit(Fixtures.document, inScanFolder: folder)
        }
        let bytes = try Data(contentsOf: fileURL)
        #expect(bytes == newer)
    }

    @Test func replacingAnUnreadableFileKeepsItAsBackup() throws {
        let older = Data("older".utf8)
        try older.write(to: backupURL)
        try damaged.write(to: fileURL)

        try store.savePlanEdit(Fixtures.document, inScanFolder: folder, overwrite: .replacingUnreadable)

        let backup = try Data(contentsOf: backupURL)
        let keptOlder = try Data(contentsOf: PlanEditFileStore.olderBackupURL(2, in: folder))
        let loaded = try store.loadPlanEdit(inScanFolder: folder)
        #expect(backup == damaged)
        #expect(keptOlder == older, "An earlier set-aside file is renamed, never deleted")
        #expect(loaded == Fixtures.document)
    }

    @Test func settingAsideSeveralFilesKeepsEveryOne() throws {
        let files = [damaged, newer, Data("third".utf8)]
        for file in files {
            try file.write(to: fileURL)
            try store.removePlanEdit(inScanFolder: folder, overwrite: .replacingUnreadable)
        }

        // The newest has the name the app tells the user; the older ones are numbered in
        // the order they were set aside.
        let newest = try Data(contentsOf: backupURL)
        let first = try Data(contentsOf: PlanEditFileStore.olderBackupURL(2, in: folder))
        let second = try Data(contentsOf: PlanEditFileStore.olderBackupURL(3, in: folder))
        let remains = exists(fileURL)
        #expect(newest == files[2])
        #expect(first == files[0])
        #expect(second == files[1])
        #expect(!remains)
    }

    @Test func settingAsideIsRefusedWhenNoBackupNameIsFree() throws {
        try Data("older".utf8).write(to: backupURL)
        for number in 2...(PlanEditFileStore.maxOlderBackups + 1) {
            try Data("kept".utf8).write(to: PlanEditFileStore.olderBackupURL(number, in: folder))
        }
        try damaged.write(to: fileURL)

        #expect(throws: PlanEditError.self) {
            try store.removePlanEdit(inScanFolder: folder, overwrite: .replacingUnreadable)
        }

        let bytes = try Data(contentsOf: fileURL)
        let backup = try Data(contentsOf: backupURL)
        #expect(bytes == damaged)
        #expect(backup == Data("older".utf8))
    }

    @Test func removingAnUnreadableFileMovesItToTheBackup() throws {
        try newer.write(to: fileURL)

        try store.removePlanEdit(inScanFolder: folder, overwrite: .replacingUnreadable)

        let backup = try Data(contentsOf: backupURL)
        let remains = exists(fileURL)
        #expect(backup == newer)
        #expect(!remains)
    }

    @Test func removingWithoutAFileDoesNothing() throws {
        try store.removePlanEdit(inScanFolder: folder, overwrite: .onlyReadable)
        let hasBackup = exists(backupURL)
        #expect(!hasBackup)
    }

    // MARK: In-memory store

    @Test func theInMemoryStoreCountsAndRefusesLikeTheFileStore() throws {
        let memory = InMemoryPlanEditStore()
        try memory.savePlanEdit(Fixtures.document, inScanFolder: folder)
        #expect(memory.saveCount == 1)
        #expect(memory.storedDocument(inScanFolder: folder) == Fixtures.document)

        memory.setUnreadable(.unreadable("Damaged."), inScanFolder: folder)
        #expect(throws: PlanEditError.unreadable("Damaged.")) {
            try memory.loadPlanEdit(inScanFolder: folder)
        }
        #expect(throws: PlanEditError.existingFileNotReadable) {
            try memory.removePlanEdit(inScanFolder: folder, overwrite: .onlyReadable)
        }
        try memory.removePlanEdit(inScanFolder: folder, overwrite: .replacingUnreadable)

        #expect(memory.loadCount == 1)
        #expect(memory.removeCount == 1)
        #expect(memory.wasSetAside(inScanFolder: folder))
        #expect(memory.storedDocument(inScanFolder: folder) == nil)
    }
}
