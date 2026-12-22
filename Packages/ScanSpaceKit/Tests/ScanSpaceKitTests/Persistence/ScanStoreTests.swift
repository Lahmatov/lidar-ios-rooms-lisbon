import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ScanStore")
struct ScanStoreTests {
    let temp: TemporaryDirectory
    let fileManager = FileManager.default

    init() throws {
        temp = try TemporaryDirectory()
    }

    private func makeStore(dates: [Date] = [TestDates.jan1], ids: [UUID]? = nil) -> ScanStore {
        let clock = SequenceClock(dates)
        let idQueue = ids.map { IDQueue($0) }
        return ScanStore(
            rootURL: temp.url,
            now: { clock.next() },
            makeID: { idQueue?.next() ?? UUID() }
        )
    }

    private func exists(_ url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path(percentEncoded: false))
    }

    // MARK: prepareDirectories

    @Test func prepareDirectoriesCreatesObjectsAndRooms() throws {
        let store = makeStore()
        try store.prepareDirectories()
        #expect(exists(temp.url.appending(path: "Objects")))
        #expect(exists(temp.url.appending(path: "Rooms")))
    }

    @Test func prepareDirectoriesIsIdempotent() throws {
        let store = makeStore()
        try store.prepareDirectories()
        try store.prepareDirectories()
        #expect(try store.list(.object).isEmpty)
    }

    // MARK: create

    @Test func createWritesMetaJSONIntoKindFolder() throws {
        let id = UUID()
        let store = makeStore(ids: [id])
        let meta = try store.create(kind: .object, name: "Mug")

        #expect(meta.id == id)
        #expect(meta.kind == .object)
        #expect(meta.name == "Mug")
        #expect(meta.createdAt == TestDates.jan1)
        #expect(meta.modifiedAt == TestDates.jan1)
        #expect(meta.files.isEmpty)
        #expect(meta.thumbnailFile == nil)
        #expect(meta.schemaVersion == ScanMeta.currentSchemaVersion)

        let metaURL = temp.url.appending(path: "Objects/\(id.uuidString)/meta.json")
        #expect(exists(metaURL))
        #expect(try store.meta(id: id, kind: .object) == meta)
    }

    @Test func roomScansGoIntoRoomsFolder() throws {
        let id = UUID()
        let store = makeStore(ids: [id])
        _ = try store.create(kind: .room, name: "Living room")
        #expect(exists(temp.url.appending(path: "Rooms/\(id.uuidString)/meta.json")))
        #expect(try store.list(.object).isEmpty)
        #expect(try store.list(.room).count == 1)
    }

    @Test func metaJSONIsHumanReadableWithISODates() throws {
        let id = UUID()
        let store = makeStore(ids: [id])
        _ = try store.create(kind: .object, name: "Mug")
        let data = try Data(contentsOf: temp.url.appending(path: "Objects/\(id.uuidString)/meta.json"))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["name"] as? String == "Mug")
        #expect(object["kind"] as? String == "object")
        #expect(object["createdAt"] as? String == "2026-01-01T00:00:00Z")
        #expect(object["id"] as? String == id.uuidString)
        #expect((object["files"] as? [String])?.isEmpty == true)
    }

    @Test func createTruncatesFractionalSecondsSoRoundTripIsStable() throws {
        let store = makeStore(dates: [TestDates.jan1.addingTimeInterval(0.789)])
        let meta = try store.create(kind: .object, name: "Mug")
        #expect(meta.createdAt == TestDates.jan1)
        #expect(try store.meta(id: meta.id, kind: .object) == meta)
    }

    @Test func createNormalizesName() throws {
        let store = makeStore()
        let meta = try store.create(kind: .object, name: "  Coffee\nmug  ")
        #expect(meta.name == "Coffee mug")
    }

    @Test(arguments: ["", "   ", "\n\t "])
    func createRejectsBlankNames(_ name: String) throws {
        let store = makeStore()
        #expect(throws: ScanStoreError.invalidName) {
            try store.create(kind: .object, name: name)
        }
        #expect(try store.list(.object).isEmpty)
    }

    // MARK: list

    @Test func listIsEmptyWhenFolderDoesNotExist() throws {
        #expect(try makeStore().list(.object).isEmpty)
        #expect(try makeStore().list(.room).isEmpty)
    }

    @Test func listReturnsNewestFirst() throws {
        let store = makeStore(dates: [TestDates.jan1, TestDates.jan3, TestDates.jan2])
        _ = try store.create(kind: .object, name: "Old")
        _ = try store.create(kind: .object, name: "Newest")
        _ = try store.create(kind: .object, name: "Middle")
        #expect(try store.list(.object).map(\.name) == ["Newest", "Middle", "Old"])
    }

    @Test func listBreaksDateTiesByName() throws {
        let store = makeStore(dates: [TestDates.jan1])
        _ = try store.create(kind: .object, name: "b")
        _ = try store.create(kind: .object, name: "a")
        _ = try store.create(kind: .object, name: "c")
        #expect(try store.list(.object).map(\.name) == ["a", "b", "c"])
    }

    @Test func listSkipsBrokenAndForeignEntries() throws {
        let store = makeStore()
        let good = try store.create(kind: .object, name: "Good")
        let objects = temp.url.appending(path: "Objects")

        // Folder with a UUID name but no meta.json.
        try fileManager.createDirectory(at: objects.appending(path: UUID().uuidString), withIntermediateDirectories: true)
        // Folder with corrupted meta.json.
        let corrupted = objects.appending(path: UUID().uuidString)
        try fileManager.createDirectory(at: corrupted, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: corrupted.appending(path: "meta.json"))
        // Folder whose name is not a UUID.
        try fileManager.createDirectory(at: objects.appending(path: "Notes"), withIntermediateDirectories: true)
        // Loose file.
        try Data("x".utf8).write(to: objects.appending(path: "readme.txt"))
        // Folder whose meta.json belongs to another scan (copied folder).
        let copy = objects.appending(path: UUID().uuidString)
        try fileManager.copyItem(at: objects.appending(path: good.id.uuidString), to: copy)

        #expect(try store.list(.object) == [good])
    }

    @Test func identicalNamesAndDatesAreOrderedById() throws {
        let low = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let high = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let store = makeStore(dates: [TestDates.jan1], ids: [high, low])
        _ = try store.create(kind: .object, name: "Mug")
        _ = try store.create(kind: .object, name: "Mug")
        #expect(try store.list(.object).map(\.id) == [low, high])
    }

    @Test(arguments: [("Mug", "mug"), ("Cafe", "Café"), ("Mug", "Mug")])
    func comparatorIsAStrictTotalOrder(first: String, second: String) {
        let a = ScanMeta.fixture(first, createdAt: TestDates.jan1)
        let b = ScanMeta.fixture(second, createdAt: TestDates.jan1)
        // Exactly one direction must be "before" for distinct scans, otherwise the
        // unstable sort may swap them between loads.
        #expect(ScanStore.newestFirst(a, b) != ScanStore.newestFirst(b, a))
        #expect(!ScanStore.newestFirst(a, a))
    }

    @Test func caseOnlyNameDifferencesKeepTheSameOrderAcrossLoads() throws {
        let store = makeStore(dates: [TestDates.jan1])
        for name in ["mug", "Mug", "MUG", "Café", "Cafe"] {
            _ = try store.create(kind: .object, name: name)
        }
        let first = try store.list(.object).map(\.id)
        for _ in 0..<10 {
            #expect(try store.list(.object).map(\.id) == first)
        }
    }

    @Test func listSkipsMetaOfWrongKind() throws {
        let id = UUID()
        let store = makeStore(ids: [id])
        _ = try store.create(kind: .room, name: "Room")
        try fileManager.createDirectory(at: temp.url.appending(path: "Objects"), withIntermediateDirectories: true)
        try fileManager.copyItem(
            at: temp.url.appending(path: "Rooms/\(id.uuidString)"),
            to: temp.url.appending(path: "Objects/\(id.uuidString)")
        )
        #expect(try store.list(.object).isEmpty)
    }

    // MARK: rename

    @Test func renameUpdatesNameAndModifiedDateAndPersists() throws {
        let store = makeStore(dates: [TestDates.jan1, TestDates.jan2])
        let created = try store.create(kind: .object, name: "Mug")
        let renamed = try store.rename(id: created.id, kind: .object, to: "  Big mug ")

        #expect(renamed.name == "Big mug")
        #expect(renamed.createdAt == TestDates.jan1)
        #expect(renamed.modifiedAt == TestDates.jan2)
        #expect(try store.meta(id: created.id, kind: .object) == renamed)
    }

    @Test func renameWithBlankNameThrowsAndKeepsOldName() throws {
        let store = makeStore()
        let created = try store.create(kind: .object, name: "Mug")
        #expect(throws: ScanStoreError.invalidName) {
            try store.rename(id: created.id, kind: .object, to: "  ")
        }
        #expect(try store.meta(id: created.id, kind: .object).name == "Mug")
    }

    @Test func renameMissingScanThrowsNotFound() throws {
        let id = UUID()
        #expect(throws: ScanStoreError.scanNotFound(id)) {
            try makeStore().rename(id: id, kind: .object, to: "X")
        }
    }

    @Test func renameOfFolderCopiedInFilesAppDoesNotTouchTheOriginal() throws {
        let store = makeStore()
        let original = try store.create(kind: .object, name: "Original")
        let copyID = UUID()
        try fileManager.copyItem(
            at: store.folderURL(id: original.id, kind: .object),
            to: store.folderURL(id: copyID, kind: .object)
        )

        #expect(throws: ScanStoreError.corruptedMetadata(copyID)) {
            try store.rename(id: copyID, kind: .object, to: "Hijacked")
        }
        #expect(throws: ScanStoreError.corruptedMetadata(copyID)) {
            try store.meta(id: copyID, kind: .object)
        }
        #expect(try store.meta(id: original.id, kind: .object).name == "Original")
    }

    @Test func renameWithCorruptedMetaThrowsCorrupted() throws {
        let store = makeStore()
        let created = try store.create(kind: .object, name: "Mug")
        try Data("garbage".utf8).write(to: store.metaURL(id: created.id, kind: .object))
        #expect(throws: ScanStoreError.corruptedMetadata(created.id)) {
            try store.rename(id: created.id, kind: .object, to: "X")
        }
    }

    // MARK: delete

    @Test func deleteRemovesWholeFolder() throws {
        let store = makeStore()
        let keep = try store.create(kind: .object, name: "Keep")
        let remove = try store.create(kind: .object, name: "Remove")
        try Data("img".utf8).write(to: store.folderURL(id: remove.id, kind: .object).appending(path: "image.heic"))

        try store.delete(id: remove.id, kind: .object)

        #expect(!exists(store.folderURL(id: remove.id, kind: .object)))
        #expect(try store.list(.object) == [keep])
    }

    @Test func deleteMissingScanThrowsNotFound() throws {
        let id = UUID()
        #expect(throws: ScanStoreError.scanNotFound(id)) {
            try makeStore().delete(id: id, kind: .object)
        }
    }

    @Test func deleteOnlyAffectsGivenKind() throws {
        let id = UUID()
        let store = makeStore(ids: [id])
        _ = try store.create(kind: .room, name: "Room")
        #expect(throws: ScanStoreError.scanNotFound(id)) {
            try store.delete(id: id, kind: .object)
        }
        #expect(try store.list(.room).count == 1)
    }

    // MARK: syncFileList

    @Test func syncFileListListsTopLevelFilesExceptMetaAndHidden() throws {
        let store = makeStore(dates: [TestDates.jan1, TestDates.jan2])
        let meta = try store.create(kind: .object, name: "Mug")
        let folder = store.folderURL(id: meta.id, kind: .object)
        try Data("usdz".utf8).write(to: folder.appending(path: "model.usdz"))
        try Data("png".utf8).write(to: folder.appending(path: "thumbnail.png"))
        try Data("x".utf8).write(to: folder.appending(path: ".DS_Store"))
        try fileManager.createDirectory(at: folder.appending(path: "Images"), withIntermediateDirectories: true)

        let synced = try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: "thumbnail.png")

        #expect(synced.files == ["Images", "model.usdz", "thumbnail.png"])
        #expect(synced.thumbnailFile == "thumbnail.png")
        #expect(synced.modifiedAt == TestDates.jan2)
        #expect(try store.meta(id: meta.id, kind: .object) == synced)
    }

    @Test func syncFileListSkipsPartialModelLeftByKilledReconstruction() throws {
        let store = makeStore()
        let meta = try store.create(kind: .object, name: "Mug")
        let folder = store.folderURL(id: meta.id, kind: .object)
        try Data("usdz".utf8).write(to: folder.appending(path: "model.usdz"))
        try Data("half".utf8).write(to: folder.appending(path: "model.partial.usdz"))

        let synced = try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: nil)

        #expect(synced.files == ["model.usdz"])
        #expect(try store.meta(id: meta.id, kind: .object).files == ["model.usdz"])
    }

    @Test func syncFileListClearsThumbnailThatNoLongerExists() throws {
        let store = makeStore()
        let meta = try store.create(kind: .object, name: "Mug")
        let folder = store.folderURL(id: meta.id, kind: .object)
        let thumb = folder.appending(path: "thumbnail.png")
        try Data("png".utf8).write(to: thumb)
        _ = try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: "thumbnail.png")

        try fileManager.removeItem(at: thumb)
        let synced = try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: nil)

        #expect(synced.thumbnailFile == nil)
        #expect(synced.files.isEmpty)
    }

    @Test func syncFileListRejectsThumbnailThatDoesNotExist() throws {
        let store = makeStore()
        let meta = try store.create(kind: .object, name: "Mug")
        #expect(throws: ScanStoreError.missingFile("thumbnail.png")) {
            try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: "thumbnail.png")
        }
        #expect(try store.meta(id: meta.id, kind: .object).thumbnailFile == nil)
    }

    @Test(arguments: ["thumbnail.png", "model.usdz", "a b.txt", "..hidden-ish"])
    func safeRelativeFileNames(_ name: String) {
        #expect(ScanStore.isSafeRelativeFileName(name))
    }

    @Test(arguments: ["", ".", "..", "../escape.png", "sub/thumb.png", "a\\b.png"])
    func syncFileListRejectsUnsafeThumbnailNames(_ name: String) throws {
        let store = makeStore()
        let meta = try store.create(kind: .object, name: "Mug")
        #expect(throws: ScanStoreError.invalidFileName(name)) {
            try store.syncFileList(id: meta.id, kind: .object, thumbnailFile: name)
        }
    }

    @Test func syncFileListForMissingScanThrowsNotFound() throws {
        let id = UUID()
        #expect(throws: ScanStoreError.scanNotFound(id)) {
            try makeStore().syncFileList(id: id, kind: .object, thumbnailFile: nil)
        }
    }

    // MARK: paths

    @Test func folderURLUsesUppercaseUUIDUnderKindDirectory() {
        let id = UUID()
        let url = makeStore().folderURL(id: id, kind: .room)
        #expect(url.lastPathComponent == id.uuidString)
        #expect(url.deletingLastPathComponent().lastPathComponent == "Rooms")
    }
}

/// Hands out predefined UUIDs in order.
private final class IDQueue: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [UUID]

    init(_ ids: [UUID]) { self.ids = ids }

    func next() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        return ids.isEmpty ? UUID() : ids.removeFirst()
    }
}
