import Foundation
import Testing
@testable import ScanSpaceKit

struct FinishesFileStoreTests {
    private let temp: TemporaryDirectory
    private let store = FinishesFileStore()

    init() throws {
        temp = try TemporaryDirectory()
    }

    private var folder: URL { temp.url }
    private var fileURL: URL { RoomScanLayout.finishesURL(in: temp.url) }
    private var backupURL: URL { RoomScanLayout.finishesBackupURL(in: temp.url) }

    private var document: FinishesDocument {
        FinishesDocument(rooms: [RoomFinishes(roomID: UUID(), floor: FinishSpec(kind: .plank))])
    }

    private let damaged = Data("damaged".utf8)
    private let newer = Data(#"{"schemaVersion":99}"#.utf8)

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }

    @Test func aMissingFileLoadsAsNil() throws {
        let loaded = try store.loadFinishes(inScanFolder: folder)
        #expect(loaded == nil)
    }

    @Test func roundTrips() throws {
        let saved = document
        try store.saveFinishes(saved, inScanFolder: folder)
        let loaded = try store.loadFinishes(inScanFolder: folder)
        #expect(loaded == saved)

        let replaced = document
        try store.saveFinishes(replaced, inScanFolder: folder)
        let reloaded = try store.loadFinishes(inScanFolder: folder)
        #expect(reloaded == replaced)
    }

    @Test func neverCreatesTheScanFolder() {
        let missing = temp.url.appending(path: "deleted", directoryHint: .isDirectory)
        #expect(throws: FinishesError.writeFailed("The room scan no longer exists.")) {
            try store.saveFinishes(document, inScanFolder: missing)
        }
        let created = exists(missing)
        #expect(!created)
    }

    @Test func aDamagedFileIsNotReplaced() throws {
        try damaged.write(to: fileURL)
        #expect(throws: FinishesError.self) {
            try store.loadFinishes(inScanFolder: folder)
        }
        #expect(throws: FinishesError.existingFileNotReadable) {
            try store.saveFinishes(document, inScanFolder: folder)
        }
        let bytes = try Data(contentsOf: fileURL)
        #expect(bytes == damaged)
    }

    @Test func aNewerFileIsNotReplaced() throws {
        try newer.write(to: fileURL)
        #expect(throws: FinishesError.unsupportedSchemaVersion(99)) {
            try store.loadFinishes(inScanFolder: folder)
        }
        #expect(throws: FinishesError.existingFileNotReadable) {
            try store.saveFinishes(document, inScanFolder: folder)
        }
        let bytes = try Data(contentsOf: fileURL)
        #expect(bytes == newer)
    }

    @Test func aConfirmedResetKeepsTheOldBytesAsBackup() throws {
        // An older backup is replaced.
        try Data("older".utf8).write(to: backupURL)
        try damaged.write(to: fileURL)
        let saved = document

        try store.saveFinishes(saved, inScanFolder: folder, overwrite: .replacingUnreadable)

        let loaded = try store.loadFinishes(inScanFolder: folder)
        #expect(loaded == saved)
        let backup = try Data(contentsOf: backupURL)
        #expect(backup == damaged)
    }

    // The reset is only offered for a file that could not be read. When the file was
    // repaired or replaced in the meantime, the reset must not lose it either.
    @Test func aConfirmedResetAlsoKeepsAFileThatBecameReadable() throws {
        try store.saveFinishes(document, inScanFolder: folder)
        let oldBytes = try Data(contentsOf: fileURL)
        let saved = FinishesDocument.empty

        try store.saveFinishes(saved, inScanFolder: folder, overwrite: .replacingUnreadable)

        let loaded = try store.loadFinishes(inScanFolder: folder)
        #expect(loaded == saved)
        let backup = try Data(contentsOf: backupURL)
        #expect(backup == oldBytes)
    }

    @Test func anOrdinarySaveMakesNoBackup() throws {
        try store.saveFinishes(document, inScanFolder: folder)
        try store.saveFinishes(document, inScanFolder: folder)
        let hasBackup = exists(backupURL)
        #expect(!hasBackup)
    }

    @Test func aConfirmedResetWithoutAFileMakesNoBackup() throws {
        try store.saveFinishes(document, inScanFolder: folder, overwrite: .replacingUnreadable)
        let hasBackup = exists(backupURL)
        let hasFile = exists(fileURL)
        #expect(!hasBackup)
        #expect(hasFile)
    }

    @Test func leavesTheFloorPlanAlone() throws {
        let planURL = temp.url.appending(path: RoomScanLayout.floorPlanFileName, directoryHint: .notDirectory)
        let planBytes = Data("plan".utf8)
        try planBytes.write(to: planURL)

        try store.saveFinishes(document, inScanFolder: folder)

        let bytes = try Data(contentsOf: planURL)
        #expect(bytes == planBytes)
    }

    @Test func theMemoryStoreCountsSavesAndLoads() throws {
        let memory = InMemoryFinishesStore()
        let missing = try memory.loadFinishes(inScanFolder: folder)
        #expect(missing == nil)
        let saved = document
        try memory.saveFinishes(saved, inScanFolder: folder)
        let loaded = try memory.loadFinishes(inScanFolder: folder)
        #expect(loaded == saved)
        #expect(memory.saveCount == 1)
        #expect(memory.loadCount == 2)
        #expect(memory.storedDocument(inScanFolder: folder) == saved)
    }

    @Test func theMemoryStoreRefusesToReplaceAnUnreadableFile() throws {
        let memory = InMemoryFinishesStore()
        memory.setUnreadable(.unsupportedSchemaVersion(99), inScanFolder: folder)
        #expect(throws: FinishesError.unsupportedSchemaVersion(99)) {
            try memory.loadFinishes(inScanFolder: folder)
        }
        #expect(throws: FinishesError.existingFileNotReadable) {
            try memory.saveFinishes(document, inScanFolder: folder)
        }
        #expect(memory.saveCount == 0)

        let saved = document
        try memory.saveFinishes(saved, inScanFolder: folder, overwrite: .replacingUnreadable)
        let loaded = try memory.loadFinishes(inScanFolder: folder)
        #expect(loaded == saved)
        #expect(memory.saveCount == 1)
    }

    @Test func theMemoryStoreFailsSavesOnRequestAndValidates() {
        let memory = InMemoryFinishesStore()
        memory.setSaveError(.writeFailed("disk full"))
        #expect(throws: FinishesError.writeFailed("disk full")) {
            try memory.saveFinishes(document, inScanFolder: folder)
        }
        memory.setSaveError(nil)
        #expect(throws: FinishesError.self) {
            try memory.saveFinishes(FinishesDocument(assumedWallHeight: 100), inScanFolder: folder)
        }
        #expect(memory.saveCount == 0)
    }
}
