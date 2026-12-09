import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7: `LayoutFileStore` keeps the decoded layouts of a room by file name,
/// modification date and size, decodes a file again only when it changed, and forgets a
/// room's files on every write, rename and delete through the store.
@Suite("LayoutFileStore cache")
struct CacheLayoutFileStoreTests {
    let temp: TemporaryDirectory
    let store = LayoutFileStore()

    init() throws {
        temp = try TemporaryDirectory()
    }

    var folder: URL { temp.url }
    var layoutsDirectory: URL { RoomScanLayout.layoutsDirectory(in: folder) }

    func placement(_ x: Double) -> FurniturePlacement {
        FurniturePlacement(id: RoomTestIDs.id(1), itemID: RoomTestIDs.id(2), position: PlanPoint(x: x, z: 2), rotationDegrees: 0)
    }

    /// The only layout file of the room.
    func onlyFile() throws -> URL {
        let names = try FileManager.default.contentsOfDirectory(atPath: layoutsDirectory.path(percentEncoded: false))
        let jsonNames = names.filter { $0.hasSuffix(".json") }
        try #require(jsonNames.count == 1)
        return layoutsDirectory.appending(path: jsonNames[0], directoryHint: .notDirectory)
    }

    /// Rewrites the file behind the store's back with `layout` and gives it `date`.
    func replaceBehindTheStore(_ url: URL, with layout: FurnitureLayout, date: Date) throws {
        try LayoutCodec.encode(layout).write(to: url)
        try PerfVMSupport.setModificationDate(date, of: url)
    }

    /// One stored layout "Plan A", aged, and listed once (so it is cached).
    func cachedPlanA() throws -> URL {
        try store.saveLayout(FurnitureLayout(name: "Plan A", placements: [placement(1)]), inScanFolder: folder)
        let url = try onlyFile()
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)
        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A"])
        return url
    }

    @Test func unchangedFileIsNotDecodedAgain() throws {
        let url = try cachedPlanA()

        // Same size, same date: only a re-read would show the new name.
        try replaceBehindTheStore(url, with: FurnitureLayout(name: "Plan B", placements: [placement(1)]), date: PerfVMSupport.oldDate)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A"])
        #expect(try store.loadLayout(named: "Plan A", inScanFolder: folder).placements == [placement(1)])
    }

    @Test func fileEditedInTheFilesAppIsReRead() throws {
        let url = try cachedPlanA()

        let edited = FurnitureLayout(name: "Plan B", placements: [placement(3)])
        try replaceBehindTheStore(url, with: edited, date: PerfVMSupport.oldDate.addingTimeInterval(60))

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan B"])
        #expect(try store.loadLayout(named: "Plan B", inScanFolder: folder).placements == [placement(3)])
    }

    @Test func fileAddedInTheFilesAppIsListed() throws {
        _ = try cachedPlanA()

        let other = layoutsDirectory.appending(path: "Other.json", directoryHint: .notDirectory)
        try LayoutCodec.encode(FurnitureLayout(name: "Other")).write(to: other)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Other", "Plan A"])
    }

    @Test func fileRemovedInTheFilesAppDisappears() throws {
        let url = try cachedPlanA()

        try FileManager.default.removeItem(at: url)

        #expect(try store.layoutNames(inScanFolder: folder).isEmpty)
        #expect(throws: LayoutError.notFound("Plan A")) {
            try store.loadLayout(named: "Plan A", inScanFolder: folder)
        }
    }

    @Test func saveThroughTheStoreIsSeenAtOnce() throws {
        _ = try cachedPlanA()

        try store.saveLayout(FurnitureLayout(name: "Plan A", placements: [placement(2)]), inScanFolder: folder)

        #expect(try store.loadLayout(named: "Plan A", inScanFolder: folder).placements == [placement(2)])
    }

    /// The date is put back after the save and the new position encodes to the same
    /// size, so only the store forgetting the room's files on a write can show it.
    @Test func saveThroughTheStoreForgetsTheDecodedFile() throws {
        let url = try cachedPlanA()

        try store.saveLayout(FurnitureLayout(name: "Plan A", placements: [placement(2)]), inScanFolder: folder)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)

        #expect(try store.loadLayout(named: "Plan A", inScanFolder: folder).placements == [placement(2)])
    }

    @Test func renameAndDeleteThroughTheStoreAreSeenAtOnce() throws {
        _ = try cachedPlanA()

        _ = try store.renameLayout(named: "Plan A", to: "Living", inScanFolder: folder)
        #expect(try store.layoutNames(inScanFolder: folder) == ["Living"])

        _ = try store.duplicateLayout(named: "Living", as: "Living copy", inScanFolder: folder)
        #expect(try store.layoutNames(inScanFolder: folder) == ["Living", "Living copy"])

        try store.deleteLayout(named: "Living", inScanFolder: folder)
        #expect(try store.layoutNames(inScanFolder: folder) == ["Living copy"])
    }

    @Test func roomsAreCachedSeparately() throws {
        let otherRoom = try TemporaryDirectory()
        _ = try cachedPlanA()
        _ = try store.createLayout(named: "Bedroom plan", inScanFolder: otherRoom.url)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A"])
        #expect(try store.layoutNames(inScanFolder: otherRoom.url) == ["Bedroom plan"])
    }

    @Test func copiesOfTheStoreShareNothingButStayCorrect() throws {
        _ = try cachedPlanA()
        let other = LayoutFileStore()

        try other.saveLayout(FurnitureLayout(name: "Plan A", placements: [placement(5)]), inScanFolder: folder)

        #expect(try store.loadLayout(named: "Plan A", inScanFolder: folder).placements == [placement(5)])
    }
}
