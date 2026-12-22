import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutFileStore")
struct LayoutFileStoreTests {
    let temp: TemporaryDirectory
    let store = LayoutFileStore()

    init() throws {
        temp = try TemporaryDirectory()
    }

    private var folder: URL { temp.url }
    private var layoutsDirectory: URL { RoomScanLayout.layoutsDirectory(in: folder) }

    private func placement(_ x: Double = 1) -> FurniturePlacement {
        FurniturePlacement(itemID: UUID(), position: PlanPoint(x: x, z: 2), rotationDegrees: 15)
    }

    private func fileNames() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: layoutsDirectory.path(percentEncoded: false)).sorted()
    }

    // MARK: Listing

    @Test("a scan without layouts lists nothing and creates no folder")
    func listEmpty() throws {
        #expect(try store.layoutNames(inScanFolder: folder).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: layoutsDirectory.path(percentEncoded: false)))
    }

    @Test("names are sorted like the Files app")
    func sorted() throws {
        for name in ["Layout 10", "Layout 2", "Layout 1"] {
            _ = try store.createLayout(named: name, inScanFolder: folder)
        }

        #expect(try store.layoutNames(inScanFolder: folder) == ["Layout 1", "Layout 2", "Layout 10"])
    }

    @Test("hidden, non-json and damaged files are skipped")
    func skipsJunk() throws {
        _ = try store.createLayout(named: "Good", inScanFolder: folder)
        try Data("x".utf8).write(to: layoutsDirectory.appending(path: ".hidden.json"))
        try Data("x".utf8).write(to: layoutsDirectory.appending(path: "notes.txt"))
        try Data("garbage".utf8).write(to: layoutsDirectory.appending(path: "Broken.json"))

        #expect(try store.layoutNames(inScanFolder: folder) == ["Good"])
    }

    // MARK: Save / load

    @Test("save then load returns an equal layout")
    func saveLoad() throws {
        let layout = FurnitureLayout(name: "Plan", placements: [placement(), placement(3)])

        try store.saveLayout(layout, inScanFolder: folder)

        #expect(try store.loadLayout(named: "Plan", inScanFolder: folder) == layout)
        #expect(try fileNames() == ["Plan.json"])
    }

    @Test("save normalises the name and replaces the layout of that name")
    func saveReplaces() throws {
        try store.saveLayout(FurnitureLayout(name: " Plan "), inScanFolder: folder)
        try store.saveLayout(FurnitureLayout(name: "plan", placements: [placement()]), inScanFolder: folder)

        #expect(try store.layoutNames(inScanFolder: folder) == ["plan"])
        #expect(try fileNames().count == 1)
        #expect(try store.loadLayout(named: "PLAN", inScanFolder: folder).placements.count == 1)
    }

    @Test("a name with slashes is stored safely inside the layouts folder")
    func unsafeName() throws {
        let layout = FurnitureLayout(name: "../../escape/me")

        try store.saveLayout(layout, inScanFolder: folder)

        #expect(try store.layoutNames(inScanFolder: folder) == ["../../escape/me"])
        #expect(try fileNames().count == 1)
        #expect(!FileManager.default.fileExists(atPath: temp.url.deletingLastPathComponent().appending(path: "escape").path(percentEncoded: false)))
    }

    @Test("invalid names are rejected on save")
    func invalidNames() {
        #expect(throws: LayoutError.invalidName) {
            try store.saveLayout(FurnitureLayout(name: "  "), inScanFolder: folder)
        }
        #expect(throws: LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength)) {
            try store.saveLayout(FurnitureLayout(name: String(repeating: "a", count: 61)), inScanFolder: folder)
        }
    }

    @Test("loading an unknown layout throws notFound")
    func loadMissing() {
        #expect(throws: LayoutError.notFound("Nope")) { try store.loadLayout(named: "Nope", inScanFolder: folder) }
    }

    @Test("loading a damaged file reports why")
    func loadDamaged() throws {
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\":9}".utf8).write(to: layoutsDirectory.appending(path: "Future.json"))

        #expect(throws: LayoutError.unsupportedSchemaVersion(9)) {
            try store.loadLayout(named: "Future", inScanFolder: folder)
        }
    }

    @Test("the number of layouts per scan is capped for new names only")
    func cap() throws {
        for index in 0..<LayoutLimits.maxLayoutsPerScan {
            try store.saveLayout(FurnitureLayout(name: "L\(index)"), inScanFolder: folder)
        }

        #expect(throws: LayoutError.tooManyLayouts) {
            try store.saveLayout(FurnitureLayout(name: "One more"), inScanFolder: folder)
        }
        try store.saveLayout(FurnitureLayout(name: "L0", placements: [placement()]), inScanFolder: folder)
    }

    @Test("save does not overwrite a damaged or newer-version file of that name")
    func saveOverUnreadable() throws {
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        let damaged = layoutsDirectory.appending(path: "Old.json")
        let newer = layoutsDirectory.appending(path: "Future.json")
        try Data("garbage".utf8).write(to: damaged)
        try Data("{\"schemaVersion\":9}".utf8).write(to: newer)

        #expect(throws: LayoutError.nameTaken("Old")) {
            try store.saveLayout(FurnitureLayout(name: "Old", placements: [placement()]), inScanFolder: folder)
        }
        #expect(throws: LayoutError.nameTaken("Future")) {
            try store.saveLayout(FurnitureLayout(name: "Future"), inScanFolder: folder)
        }
        #expect(try Data(contentsOf: damaged) == Data("garbage".utf8))
        #expect(try Data(contentsOf: newer) == Data("{\"schemaVersion\":9}".utf8))
    }

    @Test("save does not overwrite a file that holds a layout of another name")
    func saveOverRenamedFile() throws {
        try store.saveLayout(FurnitureLayout(name: "B", placements: [placement()]), inScanFolder: folder)
        // As if the user renamed B.json to A.json in the Files app: the layout is still "B".
        try FileManager.default.moveItem(
            at: layoutsDirectory.appending(path: "B.json"), to: layoutsDirectory.appending(path: "A.json")
        )

        #expect(throws: LayoutError.nameTaken("A")) {
            try store.saveLayout(FurnitureLayout(name: "A"), inScanFolder: folder)
        }
        #expect(try store.loadLayout(named: "B", inScanFolder: folder).placements.count == 1)
    }

    @Test("saving a layout never touches meta.json")
    func leavesMeta() throws {
        let meta = folder.appending(path: "meta.json")
        try Data("meta".utf8).write(to: meta)

        try store.saveLayout(FurnitureLayout(name: "A"), inScanFolder: folder)

        #expect(try Data(contentsOf: meta) == Data("meta".utf8))
    }

    // MARK: Create

    @Test("create makes an empty layout and refuses a taken name in any case")
    func create() throws {
        let layout = try store.createLayout(named: " Layout 1 ", inScanFolder: folder)

        #expect(layout.name == "Layout 1")
        #expect(layout.placements.isEmpty)
        #expect(throws: LayoutError.nameTaken("layout 1")) {
            try store.createLayout(named: "layout 1", inScanFolder: folder)
        }
    }

    @Test("create refuses a name that maps to the same file name")
    func createSameFile() throws {
        _ = try store.createLayout(named: "a/b", inScanFolder: folder)

        #expect(throws: LayoutError.nameTaken("a:b")) { try store.createLayout(named: "a:b", inScanFolder: folder) }
    }

    @Test("create does not overwrite a damaged file of that name")
    func createOverDamaged() throws {
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: layoutsDirectory.appending(path: "Old.json"))

        #expect(throws: LayoutError.nameTaken("Old")) { try store.createLayout(named: "Old", inScanFolder: folder) }
        #expect(try Data(contentsOf: layoutsDirectory.appending(path: "Old.json")) == Data("garbage".utf8))
    }

    // MARK: Rename

    @Test("rename moves the layout to the new name")
    func rename() throws {
        let layout = FurnitureLayout(name: "Old", placements: [placement()])
        try store.saveLayout(layout, inScanFolder: folder)

        let renamed = try store.renameLayout(named: "Old", to: "New", inScanFolder: folder)

        #expect(renamed.name == "New")
        #expect(renamed.placements == layout.placements)
        #expect(try store.layoutNames(inScanFolder: folder) == ["New"])
        #expect(try fileNames() == ["New.json"])
    }

    @Test("a case-only rename is allowed and keeps one file")
    func renameCase() throws {
        try store.saveLayout(FurnitureLayout(name: "plan", placements: [placement()]), inScanFolder: folder)

        let renamed = try store.renameLayout(named: "plan", to: "Plan", inScanFolder: folder)

        #expect(renamed.name == "Plan")
        #expect(try store.layoutNames(inScanFolder: folder) == ["Plan"])
        #expect(try fileNames().count == 1)
    }

    @Test("rename onto another layout is refused and nothing changes")
    func renameTaken() throws {
        _ = try store.createLayout(named: "A", inScanFolder: folder)
        _ = try store.createLayout(named: "B", inScanFolder: folder)

        #expect(throws: LayoutError.nameTaken("b")) { try store.renameLayout(named: "A", to: "b", inScanFolder: folder) }
        #expect(try store.layoutNames(inScanFolder: folder) == ["A", "B"])
    }

    @Test("rename of an unknown layout throws notFound; an invalid new name throws")
    func renameErrors() throws {
        #expect(throws: LayoutError.notFound("Ghost")) {
            try store.renameLayout(named: "Ghost", to: "X", inScanFolder: folder)
        }
        _ = try store.createLayout(named: "A", inScanFolder: folder)
        #expect(throws: LayoutError.invalidName) { try store.renameLayout(named: "A", to: " ", inScanFolder: folder) }
        #expect(try store.layoutNames(inScanFolder: folder) == ["A"])
    }

    // MARK: Duplicate

    @Test("duplicate copies the placements with new ids and keeps the original")
    func duplicate() throws {
        let original = FurnitureLayout(name: "A", placements: [placement(), placement(5)])
        try store.saveLayout(original, inScanFolder: folder)

        let copy = try store.duplicateLayout(named: "A", as: "A copy", inScanFolder: folder)

        #expect(copy.name == "A copy")
        #expect(copy.placements.map(\.itemID) == original.placements.map(\.itemID))
        #expect(Set(copy.placements.map(\.id)).isDisjoint(with: original.placements.map(\.id)))
        #expect(try store.loadLayout(named: "A", inScanFolder: folder) == original)
        #expect(try store.loadLayout(named: "A copy", inScanFolder: folder) == copy)
    }

    @Test("duplicate refuses a taken name and an unknown source")
    func duplicateErrors() throws {
        _ = try store.createLayout(named: "A", inScanFolder: folder)

        #expect(throws: LayoutError.nameTaken("a")) { try store.duplicateLayout(named: "A", as: "a", inScanFolder: folder) }
        #expect(throws: LayoutError.notFound("Z")) { try store.duplicateLayout(named: "Z", as: "Y", inScanFolder: folder) }
    }

    // MARK: Delete

    @Test("delete removes the layout")
    func delete() throws {
        _ = try store.createLayout(named: "A", inScanFolder: folder)
        _ = try store.createLayout(named: "B", inScanFolder: folder)

        try store.deleteLayout(named: "a", inScanFolder: folder)

        #expect(try store.layoutNames(inScanFolder: folder) == ["B"])
    }

    @Test("delete of a missing layout throws notFound")
    func deleteMissing() {
        #expect(throws: LayoutError.notFound("Nope")) { try store.deleteLayout(named: "Nope", inScanFolder: folder) }
    }

    @Test("a damaged layout file can still be deleted")
    func deleteDamaged() throws {
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: layoutsDirectory.appending(path: "Broken.json"))

        try store.deleteLayout(named: "Broken", inScanFolder: folder)

        #expect(try fileNames().isEmpty)
    }
}
