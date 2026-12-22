import Foundation
import Testing
@testable import ScanSpaceKit

/// Helpers for the catalog store tests.
enum CatalogStoreTestSupport {
    static func writeFile(_ bytes: Int, named name: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: name, directoryHint: .notDirectory)
        try Data(count: bytes).write(to: url)
        return url
    }

    static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
    }
}

@Suite("CatalogFileStore")
struct CatalogFileStoreTests {
    let temp: TemporaryDirectory
    let catalog: URL
    let store: CatalogFileStore

    init() throws {
        temp = try TemporaryDirectory()
        catalog = temp.url.appending(path: "Catalog", directoryHint: .isDirectory)
        store = CatalogFileStore(catalogDirectory: catalog)
    }

    private var sources: URL { temp.url }

    // MARK: Items

    @Test("loading without a catalog file returns no items and creates nothing")
    func loadEmpty() throws {
        #expect(try store.loadItems().isEmpty)
        #expect(!CatalogStoreTestSupport.exists(catalog))
    }

    @Test("prepareDirectory creates the folder")
    func prepare() throws {
        try store.prepareDirectory()

        #expect(CatalogStoreTestSupport.exists(catalog))
    }

    @Test("save creates the folder and the file, load returns the item")
    func saveLoad() throws {
        let item = FurnitureTestSupport.item(name: "Sofa")

        try store.save(item)

        #expect(try store.loadItems() == [item])
        #expect(CatalogStoreTestSupport.exists(CatalogLayout.catalogFileURL(inCatalog: catalog)))
    }

    @Test("save returns the tidied item")
    func saveReturnsValidated() throws {
        let stored = try store.save(FurnitureTestSupport.item(name: "  Padded "))

        #expect(stored.name == "Padded")
        #expect(try store.loadItems().first?.name == "Padded")
    }

    @Test("save of an existing id replaces it and keeps its position")
    func upsert() throws {
        let first = FurnitureTestSupport.item(name: "First")
        let second = FurnitureTestSupport.item(name: "Second")
        try store.save(first)
        try store.save(second)

        var edited = first
        edited.name = "Edited"
        try store.save(edited)

        #expect(try store.loadItems().map(\.name) == ["Edited", "Second"])
    }

    @Test("save rejects an invalid item and leaves the file alone")
    func invalid() throws {
        #expect(throws: CatalogError.self) { try store.save(FurnitureTestSupport.item(name: "")) }
        #expect(!CatalogStoreTestSupport.exists(CatalogLayout.catalogFileURL(inCatalog: catalog)))
    }

    @Test("a damaged catalog file makes save fail instead of overwriting it")
    func damagedBlocksSave() throws {
        try store.prepareDirectory()
        try Data("garbage".utf8).write(to: CatalogLayout.catalogFileURL(inCatalog: catalog))

        #expect(throws: CatalogError.self) { try store.save(FurnitureTestSupport.item()) }
        #expect(throws: CatalogError.self) { try store.loadItems() }
    }

    /// One item from a newer version (unknown source) and one edited to width 0.
    private func writeCatalogWithUnreadableItems(unknownID: UUID, brokenID: UUID) throws {
        try store.save(FurnitureTestSupport.item(name: "Good"))
        let url = CatalogLayout.catalogFileURL(inCatalog: catalog)
        let good = try #require(try ClaudeJSONValue.parse(Data(contentsOf: url))["items"]?[0])
        var unknown = try #require(good.objectValue)
        unknown["id"] = .string(unknownID.uuidString)
        unknown["source"] = "hologram"
        unknown["futureField"] = ["nested": [1, 2.5]]
        var broken = try #require(good.objectValue)
        broken["id"] = .string(brokenID.uuidString)
        broken["widthCm"] = 0
        let file: ClaudeJSONValue = .object([
            "schemaVersion": 1, "items": .array([.object(unknown), good, .object(broken)]),
        ])
        try file.jsonData().write(to: url)
    }

    private func storedEntries() throws -> [ClaudeJSONValue] {
        let data = try Data(contentsOf: CatalogLayout.catalogFileURL(inCatalog: catalog))
        return try ClaudeJSONValue.parse(data)["items"]?.arrayValue ?? []
    }

    @Test("items this version can't read are hidden but survive a save and a delete unchanged")
    func unreadableItemsSurvive() throws {
        let unknownID = UUID()
        try writeCatalogWithUnreadableItems(unknownID: unknownID, brokenID: UUID())
        let before = try storedEntries()
        try #require(before.count == 3)
        let good = try #require(try store.loadItems().first)
        #expect(try store.loadItems().count == 1)

        try store.save(FurnitureTestSupport.item(name: "New"))
        try store.delete(id: good.id)

        let after = try storedEntries()
        #expect(try store.loadItems().map(\.name) == ["New"])
        #expect(after.count == 3)
        #expect(after.contains(before[0]))
        #expect(after.contains(before[2]))
    }

    @Test("saving or deleting an item drops its own unreadable entry")
    func unreadableItemIsReplacedByItsID() throws {
        let unknownID = UUID()
        let brokenID = UUID()
        try writeCatalogWithUnreadableItems(unknownID: unknownID, brokenID: brokenID)

        try store.save(FurnitureTestSupport.item(id: brokenID, name: "Repaired"))
        try store.delete(id: unknownID)

        #expect(try store.loadItems().map(\.name) == ["Good", "Repaired"])
        #expect(try storedEntries().count == 2)
    }

    @Test("a catalog file above the size limit is unreadable")
    func tooLargeFile() throws {
        try store.prepareDirectory()
        _ = try CatalogStoreTestSupport.writeFile(
            CatalogLimits.maxCatalogFileBytes + 1, named: CatalogLayout.catalogFileName, in: catalog
        )

        #expect(throws: CatalogError.unreadable("The file is too large.")) { try store.loadItems() }
    }

    @Test("delete removes the entry and its folder")
    func delete() throws {
        let keep = FurnitureTestSupport.item(name: "Keep")
        let drop = FurnitureTestSupport.item(name: "Drop")
        try store.save(keep)
        try store.save(drop)
        let model = try CatalogStoreTestSupport.writeFile(10, named: "m.usdz", in: sources)
        _ = try store.installModel(from: model, forItemID: drop.id)

        try store.delete(id: drop.id)

        #expect(try store.loadItems() == [keep])
        #expect(!CatalogStoreTestSupport.exists(CatalogLayout.itemDirectory(for: drop.id, inCatalog: catalog)))
    }

    @Test("deleting an unknown id only removes a leftover folder")
    func deleteUnknown() throws {
        let id = UUID()
        let model = try CatalogStoreTestSupport.writeFile(10, named: "m.usdz", in: sources)
        _ = try store.installModel(from: model, forItemID: id)

        try store.delete(id: id)

        #expect(!CatalogStoreTestSupport.exists(CatalogLayout.itemDirectory(for: id, inCatalog: catalog)))
        try store.delete(id: UUID())
    }

    @Test("concurrent saves do not lose updates")
    func concurrentSaves() async throws {
        let items = (0..<40).map { FurnitureTestSupport.item(name: "Item \($0)") }
        let store = self.store

        await withTaskGroup(of: Void.self) { group in
            for item in items {
                group.addTask { _ = try? store.save(item) }
            }
        }

        let stored = try store.loadItems()
        #expect(Set(stored.map(\.id)) == Set(items.map(\.id)))
    }

    // MARK: Files

    @Test("installModel copies the file and returns the relative path")
    func installModel() throws {
        let id = UUID()
        let source = sources.appending(path: "in.usdz")
        try Data("model".utf8).write(to: source)

        let path = try store.installModel(from: source, forItemID: id)

        #expect(path == "\(id.uuidString)/model.usdz")
        let installed = try #require(CatalogLayout.resolve(relativePath: path, inCatalog: catalog))
        #expect(try Data(contentsOf: installed) == Data("model".utf8))
        #expect(CatalogStoreTestSupport.exists(source))
    }

    @Test("installModel replaces an older model and leaves no temporary file")
    func replaceModel() throws {
        let id = UUID()
        let first = sources.appending(path: "a.usdz")
        let second = sources.appending(path: "b.usdz")
        try Data("old".utf8).write(to: first)
        try Data("new".utf8).write(to: second)
        _ = try store.installModel(from: first, forItemID: id)

        let path = try store.installModel(from: second, forItemID: id)

        let installed = try #require(CatalogLayout.resolve(relativePath: path, inCatalog: catalog))
        #expect(try Data(contentsOf: installed) == Data("new".utf8))
        let folder = CatalogLayout.itemDirectory(for: id, inCatalog: catalog)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        #expect(names == ["model.usdz"])
    }

    @Test("installThumbnail returns the thumbnail path")
    func installThumbnail() throws {
        let id = UUID()
        let source = try CatalogStoreTestSupport.writeFile(5, named: "t.jpg", in: sources)

        let path = try store.installThumbnail(from: source, forItemID: id)

        #expect(path == "\(id.uuidString)/thumbnail.jpg")
    }

    @Test("installing a missing file or a directory throws missingFile")
    func missingSource() {
        let missing = sources.appending(path: "nope.usdz")

        #expect(throws: CatalogError.missingFile("nope.usdz")) {
            try store.installModel(from: missing, forItemID: UUID())
        }
        #expect(throws: CatalogError.self) { try store.installModel(from: sources, forItemID: UUID()) }
    }

    @Test("a thumbnail above its limit is refused before copying")
    func thumbnailTooLarge() throws {
        let id = UUID()
        let source = try CatalogStoreTestSupport.writeFile(
            CatalogLimits.maxThumbnailFileBytes + 1, named: "big.jpg", in: sources
        )

        #expect(throws: CatalogError.fileTooLarge("big.jpg")) {
            try store.installThumbnail(from: source, forItemID: id)
        }
        #expect(!CatalogStoreTestSupport.exists(CatalogLayout.itemDirectory(for: id, inCatalog: catalog)))
    }

    @Test("removeFiles deletes the item folder but not the catalog entry")
    func removeFiles() throws {
        let item = FurnitureTestSupport.item()
        try store.save(item)
        let source = try CatalogStoreTestSupport.writeFile(5, named: "t.jpg", in: sources)
        _ = try store.installThumbnail(from: source, forItemID: item.id)

        try store.removeFiles(forItemID: item.id)

        #expect(!CatalogStoreTestSupport.exists(CatalogLayout.itemDirectory(for: item.id, inCatalog: catalog)))
        #expect(try store.loadItems().count == 1)
        try store.removeFiles(forItemID: UUID())
    }

    @Test("modelURL resolves a stored path and refuses an unsafe one")
    func modelURL() {
        let safe = FurnitureTestSupport.item(modelPath: "abc/model.usdz")
        let unsafe = FurnitureTestSupport.item(modelPath: "../outside.usdz")

        #expect(store.modelURL(for: safe)?.path(percentEncoded: false) == catalog.appending(path: "abc/model.usdz").path(percentEncoded: false))
        #expect(store.modelURL(for: unsafe) == nil)
    }
}
