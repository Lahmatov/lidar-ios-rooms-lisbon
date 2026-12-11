import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7.1: the autosaved layout draft file, its codec and the three stores.
@Suite("Layout draft store")
struct PolishLayoutDraftStoreTests {
    let temp: TemporaryDirectory

    init() throws {
        temp = try TemporaryDirectory()
    }

    var folder: URL { temp.url }
    var draftURL: URL { RoomScanLayout.layoutDraftURL(in: folder) }

    static let savedAt = Date(timeIntervalSince1970: 1_700_000_000.25)

    static func placement(_ number: UInt8, x: Double = 1) -> FurniturePlacement {
        FurniturePlacement(
            id: RoomTestIDs.id(number),
            itemID: RoomTestIDs.id(200),
            position: PlanPoint(x: x, z: 2),
            rotationDegrees: 15
        )
    }

    static func draft(base: String? = "Plan", placements: [FurniturePlacement]? = nil) -> StoredLayoutDraft {
        let list = placements ?? [placement(1), placement(2, x: 3)]
        return StoredLayoutDraft(
            baseLayoutName: base,
            layout: FurnitureLayout(name: "Plan", placements: list),
            savedAt: savedAt
        )
    }

    func jsonObject(_ data: Data) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: data)
        return try #require(object as? [String: Any])
    }

    // MARK: Codec

    @Test func codecRoundTripsADraft() throws {
        let draft = Self.draft()

        let decoded = try LayoutDraftCodec.decode(LayoutDraftCodec.encode(draft))

        #expect(decoded == draft)
        #expect(decoded.savedAt == Self.savedAt)
    }

    @Test func codecRoundTripsADraftWithoutABaseLayout() throws {
        let draft = Self.draft(base: nil)

        let decoded = try LayoutDraftCodec.decode(LayoutDraftCodec.encode(draft))

        #expect(decoded.baseLayoutName == nil)
        #expect(decoded == draft)
    }

    @Test func topLevelKeysAreExactlyTheDocumentedOnes() throws {
        let object = try jsonObject(LayoutDraftCodec.encode(Self.draft()))

        let keys = Set(object.keys)
        #expect(keys == ["schemaVersion", "baseLayoutName", "layout", "savedAt"])
        let layout = try #require(object["layout"] as? [String: Any])
        #expect(Set(layout.keys) == ["name", "placements", "schemaVersion"])
    }

    @Test func baseLayoutNameIsLeftOutWhenThereIsNone() throws {
        let object = try jsonObject(LayoutDraftCodec.encode(Self.draft(base: nil)))

        #expect(Set(object.keys) == ["schemaVersion", "layout", "savedAt"])
    }

    @Test func encodedTextHasNoSecretsChatOrRequestFields() throws {
        let data = try LayoutDraftCodec.encode(Self.draft())
        let text = String(decoding: data, as: UTF8.self)

        #expect(!text.contains("sk-ant"))
        #expect(!text.contains("messages"))
        #expect(!text.contains("system"))
        #expect(!text.contains("apiKey"))
    }

    @Test func encodeRejectsTooManyPlacements() {
        let many = (0...LayoutLimits.maxPlacements).map { _ in Self.placement(1) }
        let draft = Self.draft(placements: many)

        #expect {
            try LayoutDraftCodec.encode(draft)
        } throws: { error in
            if case LayoutError.writeFailed = error { return true }
            return false
        }
    }

    @Test func decodeRejectsGarbage() {
        #expect {
            try LayoutDraftCodec.decode(Data("not json".utf8))
        } throws: { error in
            if case LayoutError.unreadable = error { return true }
            return false
        }
    }

    @Test func decodeRejectsANewerSchemaVersion() throws {
        var draft = Self.draft()
        draft.schemaVersion = StoredLayoutDraft.currentSchemaVersion + 1
        let data = try LayoutDraftCodec.encode(draft)

        #expect(throws: LayoutError.unsupportedSchemaVersion(StoredLayoutDraft.currentSchemaVersion + 1)) {
            try LayoutDraftCodec.decode(data)
        }
    }

    @Test func decodeRejectsSchemaVersionZero() throws {
        var draft = Self.draft()
        draft.schemaVersion = 0
        let data = try LayoutDraftCodec.encode(draft)

        #expect(throws: LayoutError.unsupportedSchemaVersion(0)) {
            try LayoutDraftCodec.decode(data)
        }
    }

    @Test func decodeRejectsAnOverSizeBlob() {
        let data = Data(count: LayoutLimits.maxFileBytes + 1)

        #expect {
            try LayoutDraftCodec.decode(data)
        } throws: { error in
            if case LayoutError.unreadable = error { return true }
            return false
        }
    }

    // MARK: File store

    @Test func fileStoreWritesTheHiddenFileInTheScanFolder() throws {
        let store = LayoutDraftFileStore()

        try store.saveDraft(Self.draft(), inScanFolder: folder)

        #expect(draftURL.lastPathComponent == ".layout-draft.json")
        #expect(FileManager.default.fileExists(atPath: draftURL.path(percentEncoded: false)))
        #expect(draftURL.lastPathComponent.hasPrefix("."))
        #expect(try store.loadDraft(inScanFolder: folder) == Self.draft())
    }

    @Test func saveReplacesAnEarlierDraft() throws {
        let store = LayoutDraftFileStore()
        try store.saveDraft(Self.draft(), inScanFolder: folder)
        let newer = Self.draft(placements: [Self.placement(9)])

        try store.saveDraft(newer, inScanFolder: folder)

        #expect(try store.loadDraft(inScanFolder: folder) == newer)
    }

    @Test func loadWithoutAFileIsNil() throws {
        #expect(try LayoutDraftFileStore().loadDraft(inScanFolder: folder) == nil)
    }

    @Test func theDraftIsNotListedAsAScanFileNorAsALayout() throws {
        let scans = ScanStore(rootURL: temp.url)
        let room = try scans.create(kind: .room, name: "Flat")
        let scanFolder = scans.folderURL(id: room.id, kind: .room)
        let before = try scans.syncFileList(id: room.id, kind: .room, thumbnailFile: nil)
        let layouts = LayoutFileStore()
        try layouts.saveLayout(FurnitureLayout(name: "Plan"), inScanFolder: scanFolder)
        let withLayouts = try scans.syncFileList(id: room.id, kind: .room, thumbnailFile: nil)

        try LayoutDraftFileStore().saveDraft(Self.draft(), inScanFolder: scanFolder)
        let after = try scans.syncFileList(id: room.id, kind: .room, thumbnailFile: nil)

        #expect(FileManager.default.fileExists(atPath: RoomScanLayout.layoutDraftURL(in: scanFolder).path(percentEncoded: false)))
        #expect(after.files == withLayouts.files)
        #expect(!after.files.contains(RoomScanLayout.layoutDraftFileName))
        #expect(before.files != withLayouts.files)
        #expect(try layouts.layoutNames(inScanFolder: scanFolder) == ["Plan"])
    }

    @Test func savingIntoAMissingScanFolderThrowsAndCreatesNothing() {
        let missing = temp.url.appending(path: "gone", directoryHint: .isDirectory)

        #expect {
            try LayoutDraftFileStore().saveDraft(Self.draft(), inScanFolder: missing)
        } throws: { error in
            if case LayoutError.writeFailed = error { return true }
            return false
        }
        #expect(!FileManager.default.fileExists(atPath: missing.path(percentEncoded: false)))
    }

    @Test func savingOverAFileInsteadOfAFolderThrows() throws {
        let file = temp.url.appending(path: "plain.txt", directoryHint: .notDirectory)
        try Data("x".utf8).write(to: file)

        #expect {
            try LayoutDraftFileStore().saveDraft(Self.draft(), inScanFolder: file)
        } throws: { error in
            if case LayoutError.writeFailed = error { return true }
            return false
        }
    }

    @Test func anOverSizeFileIsUnreadable() throws {
        try Data(count: LayoutLimits.maxFileBytes + 1).write(to: draftURL)

        #expect {
            try LayoutDraftFileStore().loadDraft(inScanFolder: folder)
        } throws: { error in
            if case LayoutError.unreadable = error { return true }
            return false
        }
    }

    @Test func aDamagedFileIsUnreadable() throws {
        try Data("{".utf8).write(to: draftURL)

        #expect {
            try LayoutDraftFileStore().loadDraft(inScanFolder: folder)
        } throws: { error in
            if case LayoutError.unreadable = error { return true }
            return false
        }
    }

    @Test func aFileThatCouldNotBeReadIsNotReportedAsDamaged() throws {
        // A folder where the file should be: it exists, but its bytes cannot be read.
        try FileManager.default.createDirectory(at: draftURL, withIntermediateDirectories: false)
        var thrown: (any Error)?

        do {
            _ = try LayoutDraftFileStore().loadDraft(inScanFolder: folder)
        } catch {
            thrown = error
        }

        // Not `LayoutError.unreadable`: the editor deletes a draft only after that one.
        let failure = try #require(thrown)
        #expect(!(failure is LayoutError))
    }

    @Test func aNewerSchemaVersionOnDiskIsUnsupported() throws {
        var draft = Self.draft()
        draft.schemaVersion = 7
        try LayoutDraftCodec.encode(draft).write(to: draftURL)

        #expect(throws: LayoutError.unsupportedSchemaVersion(7)) {
            try LayoutDraftFileStore().loadDraft(inScanFolder: folder)
        }
    }

    @Test func deleteRemovesTheFileAndIsIdempotent() throws {
        let store = LayoutDraftFileStore()
        try store.saveDraft(Self.draft(), inScanFolder: folder)

        try store.deleteDraft(inScanFolder: folder)
        try store.deleteDraft(inScanFolder: folder)

        #expect(!FileManager.default.fileExists(atPath: draftURL.path(percentEncoded: false)))
        #expect(try store.loadDraft(inScanFolder: folder) == nil)
    }

    @Test func deleteInAMissingFolderIsNotAnError() throws {
        let missing = temp.url.appending(path: "gone", directoryHint: .isDirectory)

        try LayoutDraftFileStore().deleteDraft(inScanFolder: missing)
    }

    // MARK: In-memory and disabled stores

    @Test func inMemoryStoreCountsSavesAndDeletes() throws {
        let store = InMemoryLayoutDraftStore()
        #expect(store.saveCount == 0)
        #expect(store.deleteCount == 0)

        try store.saveDraft(Self.draft(), inScanFolder: folder)
        try store.saveDraft(Self.draft(placements: []), inScanFolder: folder)
        #expect(store.saveCount == 2)
        #expect(try store.loadDraft(inScanFolder: folder) == Self.draft(placements: []))

        try store.deleteDraft(inScanFolder: folder)
        try store.deleteDraft(inScanFolder: folder)
        #expect(store.deleteCount == 2)
        #expect(try store.loadDraft(inScanFolder: folder) == nil)
    }

    @Test func inMemoryStoreKeepsScansApart() throws {
        let store = InMemoryLayoutDraftStore()
        let other = temp.url.appending(path: "other", directoryHint: .isDirectory)

        try store.saveDraft(Self.draft(), inScanFolder: folder)

        #expect(try store.loadDraft(inScanFolder: other) == nil)
        #expect(try store.loadDraft(inScanFolder: folder) != nil)
    }

    @Test func disabledStoreStoresNothing() throws {
        let store = DisabledLayoutDraftStore()

        try store.saveDraft(Self.draft(), inScanFolder: folder)

        #expect(try store.loadDraft(inScanFolder: folder) == nil)
        try store.deleteDraft(inScanFolder: folder)
        #expect(!FileManager.default.fileExists(atPath: draftURL.path(percentEncoded: false)))
    }
}
