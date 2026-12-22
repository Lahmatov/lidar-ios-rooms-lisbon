import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: `CatalogFileStore` decodes `catalog.json` again only when its modification
/// date or size changed, forgets the decoded items on every write through the store and
/// records `.catalogSave`. `IKEAStarterCatalog` decodes the bundled file once.
@Suite("CatalogFileStore cache")
struct CacheCatalogFileStoreTests {
    let temp: TemporaryDirectory
    let catalog: URL
    let monitor = PerformanceMonitor()
    let store: CatalogFileStore

    init() throws {
        temp = try TemporaryDirectory()
        catalog = temp.url.appending(path: "Catalog", directoryHint: .isDirectory)
        store = CatalogFileStore(catalogDirectory: catalog, performance: monitor)
    }

    var catalogFile: URL { CatalogLayout.catalogFileURL(inCatalog: catalog) }

    func item(_ name: String) -> FurnitureItem {
        FurnitureTestSupport.item(id: RoomTestIDs.id(7), name: name)
    }

    /// The stored items with every name replaced (same length keeps the file size).
    func renamed(_ items: [FurnitureItem], to name: String) -> [FurnitureItem] {
        items.map { item in
            var copy = item
            copy.name = name
            return copy
        }
    }

    /// Replaces `catalog.json` behind the store's back (like the Files app) without
    /// changing its size, then gives it `date`.
    func replaceBehindTheStore(with items: [FurnitureItem], date: Date) throws {
        try CatalogCodec.encode(items).write(to: catalogFile)
        try PerfVMSupport.setModificationDate(date, of: catalogFile)
    }

    @Test func unchangedFileIsNotDecodedAgain() throws {
        try store.save(item("Sofa A"))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)
        let stored = try store.loadItems()
        #expect(stored.map(\.name) == ["Sofa A"])

        // Same size, same date: only a re-read would show the new name.
        try replaceBehindTheStore(with: renamed(stored, to: "Sofa B"), date: PerfVMSupport.oldDate)

        #expect(try store.loadItems().map(\.name) == ["Sofa A"])
    }

    @Test func fileEditedInTheFilesAppIsReRead() throws {
        try store.save(item("Sofa A"))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)
        let stored = try store.loadItems()

        try replaceBehindTheStore(with: renamed(stored, to: "Sofa B"), date: PerfVMSupport.oldDate.addingTimeInterval(60))

        #expect(try store.loadItems().map(\.name) == ["Sofa B"])
    }

    @Test func fileOfAnotherSizeIsReRead() throws {
        try store.save(item("Sofa A"))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)
        let stored = try store.loadItems()

        try replaceBehindTheStore(with: renamed(stored, to: "A much longer sofa name"), date: PerfVMSupport.oldDate)

        #expect(try store.loadItems().map(\.name) == ["A much longer sofa name"])
    }

    @Test func writesThroughTheStoreAreSeenAtOnce() throws {
        let first = FurnitureTestSupport.item(name: "Chair")
        let second = FurnitureTestSupport.item(name: "Desk")
        try store.save(first)
        _ = try store.loadItems()

        try store.save(second)
        #expect(try store.loadItems().map(\.name) == ["Chair", "Desk"])

        try store.delete(id: first.id)
        #expect(try store.loadItems().map(\.name) == ["Desk"])
    }

    /// The date is put back after the write and the name has the same length, so only
    /// the store forgetting its decoded items on a write can show the new name.
    @Test func writeThroughTheStoreForgetsTheDecodedItems() throws {
        try store.save(item("Sofa A"))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)
        #expect(try store.loadItems().map(\.name) == ["Sofa A"])

        try store.save(item("Sofa B"))
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)

        #expect(try store.loadItems().map(\.name) == ["Sofa B"])
    }

    @Test func deletedFileReadsAsEmpty() throws {
        try store.save(item("Sofa A"))
        _ = try store.loadItems()

        try FileManager.default.removeItem(at: catalogFile)

        #expect(try store.loadItems().isEmpty)
    }

    @Test func damagedFileStillFails() throws {
        try store.save(item("Sofa A"))
        _ = try store.loadItems()

        try Data("not json".utf8).write(to: catalogFile)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: catalogFile)

        #expect(throws: CatalogError.self) { try store.loadItems() }
    }

    @Test func savesAreRecordedWithTheItemCount() throws {
        try store.save(FurnitureTestSupport.item(name: "Chair"))
        try store.save(FurnitureTestSupport.item(name: "Desk"))

        #expect(PerfVMSupport.spanCount(.catalogSave, in: monitor) == 2)
        #expect(PerfVMSupport.lastCount(.catalogSave, in: monitor) == 2)
    }

    @Test func concurrentLoadsAgree() async throws {
        try store.save(item("Sofa A"))
        let store = self.store
        let names = try await withThrowingTaskGroup(of: [String].self) { group in
            for _ in 0..<8 {
                group.addTask { try await BlockingWork.run { try store.loadItems().map(\.name) } }
            }
            var collected: [[String]] = []
            for try await result in group { collected.append(result) }
            return collected
        }
        #expect(Set(names) == [["Sofa A"]])
    }

    // MARK: Built-in catalog

    @Test func starterCatalogLoadEqualsAFreshDecode() throws {
        let fresh = try IKEAStarterCatalog.decodeBundled()

        #expect(try IKEAStarterCatalog.load() == fresh)
        #expect(try IKEAStarterCatalog.load() == fresh)
        #expect(!fresh.isEmpty)
    }

    @Test func builtInItemsAreGenericThenIKEA() throws {
        let expected = GenericFurnitureCatalog.items + (try IKEAStarterCatalog.decodeBundled())

        #expect(BuiltInFurnitureCatalog().builtInItems() == expected)
        #expect(BuiltInFurnitureCatalog().builtInItems() == expected)
    }
}
