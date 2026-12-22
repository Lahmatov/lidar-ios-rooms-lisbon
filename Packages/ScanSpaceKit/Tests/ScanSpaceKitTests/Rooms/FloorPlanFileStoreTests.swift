import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlanFileStore")
struct FloorPlanFileStoreTests {
    let temp: TemporaryDirectory
    let store = FloorPlanFileStore()

    init() throws {
        temp = try TemporaryDirectory()
    }

    @Test("save then load returns an equal plan")
    func saveThenLoad() throws {
        let plan = FloorPlan.roomTestStudio()

        try store.saveFloorPlan(plan, inScanFolder: temp.url)
        let loaded = try store.loadFloorPlan(inScanFolder: temp.url)

        #expect(loaded == plan)
    }

    @Test("writes floorplan.json into the scan folder")
    func writesFileName() throws {
        try store.saveFloorPlan(.roomTestStudio(), inScanFolder: temp.url)

        let path = temp.url.appending(path: "floorplan.json").path(percentEncoded: false)

        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test("loading from a folder without a plan throws missing")
    func loadMissing() {
        #expect(throws: FloorPlanError.missing) {
            try store.loadFloorPlan(inScanFolder: temp.url)
        }
    }

    @Test("a garbage file is unreadable")
    func loadGarbage() throws {
        try Data("garbage".utf8).write(to: RoomScanLayout.floorPlanURL(in: temp.url))

        do {
            _ = try store.loadFloorPlan(inScanFolder: temp.url)
            Issue.record("Loading should have thrown")
        } catch let error as FloorPlanError {
            if case .unreadable = error { return }
            Issue.record("Unexpected error \(error)")
        }
    }

    @Test("saving into a missing folder throws writeFailed")
    func saveIntoMissingFolder() {
        let folder = temp.url.appending(path: "does-not-exist", directoryHint: .isDirectory)

        do {
            try store.saveFloorPlan(.roomTestStudio(), inScanFolder: folder)
            Issue.record("Saving should have thrown")
        } catch let error as FloorPlanError {
            if case .writeFailed = error { return }
            Issue.record("Unexpected error \(error)")
        } catch {
            Issue.record("Unexpected error \(error)")
        }
    }

    @Test("saving replaces an older plan")
    func saveReplaces() throws {
        var newer = FloorPlan.roomTestStudio()
        newer.objects.removeAll()
        try store.saveFloorPlan(.roomTestStudio(), inScanFolder: temp.url)

        try store.saveFloorPlan(newer, inScanFolder: temp.url)
        let loaded = try store.loadFloorPlan(inScanFolder: temp.url)

        #expect(loaded == newer)
        #expect(loaded.objects.isEmpty)
    }
}
