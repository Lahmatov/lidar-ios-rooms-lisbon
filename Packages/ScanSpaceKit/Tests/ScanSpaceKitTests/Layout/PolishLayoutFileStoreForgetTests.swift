import Foundation
import Testing
@testable import ScanSpaceKit

/// Phase 7.1: rename, duplicate and delete through `LayoutFileStore` forget the decoded
/// files of the room. Each test lists the room once (so "Plan A" is cached), changes it
/// through the store, then puts a different file of the same name, date and size on disk
/// behind the store's back. Only a store that forgot the cached file can show it.
@Suite("LayoutFileStore forgets after rename, duplicate and delete")
struct PolishLayoutFileStoreForgetTests {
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

    func onlyFile() throws -> URL {
        let names = try FileManager.default.contentsOfDirectory(atPath: layoutsDirectory.path(percentEncoded: false))
        let jsonNames = names.filter { $0.hasSuffix(".json") }
        try #require(jsonNames.count == 1)
        return layoutsDirectory.appending(path: jsonNames[0], directoryHint: .notDirectory)
    }

    /// "Plan A", aged, listed once so it is cached; returns its file.
    func cachedPlanA() throws -> URL {
        try store.saveLayout(FurnitureLayout(name: "Plan A", placements: [placement(1)]), inScanFolder: folder)
        let url = try onlyFile()
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)
        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A"])
        return url
    }

    /// Writes "Plan B" (same size as "Plan A") at `url` and ages it to the same date.
    func putPlanB(at url: URL) throws {
        try LayoutCodec.encode(FurnitureLayout(name: "Plan B", placements: [placement(1)])).write(to: url)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)
    }

    @Test func deleteForgetsTheDecodedFile() throws {
        let url = try cachedPlanA()

        try store.deleteLayout(named: "Plan A", inScanFolder: folder)
        try putPlanB(at: url)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan B"])
    }

    @Test func renameToANewFileForgetsTheOldDecodedFile() throws {
        let url = try cachedPlanA()

        _ = try store.renameLayout(named: "Plan A", to: "Living", inScanFolder: folder)
        try putPlanB(at: url)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Living", "Plan B"])
    }

    @Test func aCaseOnlyRenameRewritesInPlaceAndForgets() throws {
        let url = try cachedPlanA()

        _ = try store.renameLayout(named: "Plan A", to: "PLAN A", inScanFolder: folder)
        try PerfVMSupport.setModificationDate(PerfVMSupport.oldDate, of: url)

        #expect(try store.layoutNames(inScanFolder: folder) == ["PLAN A"])
    }

    @Test func duplicateForgetsTheDecodedFiles() throws {
        let url = try cachedPlanA()

        _ = try store.duplicateLayout(named: "Plan A", as: "Plan C", inScanFolder: folder)
        try putPlanB(at: url)

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan B", "Plan C"])
    }

    @Test func aFailedDeleteOfAnUnknownLayoutKeepsTheCache() throws {
        _ = try cachedPlanA()

        #expect(throws: LayoutError.notFound("Nope")) {
            try store.deleteLayout(named: "Nope", inScanFolder: folder)
        }

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A"])
    }

    @Test func aRenameToATakenNameChangesNothing() throws {
        _ = try cachedPlanA()
        _ = try store.duplicateLayout(named: "Plan A", as: "Plan C", inScanFolder: folder)

        #expect(throws: LayoutError.nameTaken("Plan C")) {
            try store.renameLayout(named: "Plan A", to: "Plan C", inScanFolder: folder)
        }

        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan A", "Plan C"])
    }
}
