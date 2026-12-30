import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A debounce sleep that suspends until the test opens it, so no test depends on time.
final class FinishesSleepGate: Sendable {
    private struct State {
        var isOpen = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let state = Mutex(State())

    var sleep: Debouncer.Sleep {
        { [self] _ in await wait() }
    }

    /// Ends every running and every later sleep.
    func open() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isOpen = true
            let waiting = state.waiters
            state.waiters = []
            return waiting
        }
        for waiter in waiters { waiter.resume() }
    }

    private func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumesNow = state.withLock { state -> Bool in
                if state.isOpen { return true }
                state.waiters.append(continuation)
                return false
            }
            if resumesNow { continuation.resume() }
        }
    }
}

/// Fakes and hand-built measurements: the real area engine and 3D mapping have their own tests.
@MainActor
struct FinishesHarness {
    static let roomA = UUID()
    static let roomB = UUID()
    static let wall1 = WallFaceRef.wall(id: UUID(), side: .left)
    static let wall2 = WallFaceRef.wall(id: UUID(), side: .right)

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let finishes = InMemoryFinishesStore()
    let gate = FinishesSleepGate()
    let monitor = PerformanceMonitor()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["finishes.json", "floorplan.json"] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    var stored: FinishesDocument? { finishes.storedDocument(inScanFolder: folder) }

    static func face(_ ref: WallFaceRef, roomID: UUID, length: Double, height: Double) -> WallFaceMeasurement {
        WallFaceMeasurement(
            face: ref,
            roomID: roomID,
            start: .zero,
            end: PlanPoint(x: length, z: 0),
            length: length,
            height: height
        )
    }

    /// Two rooms (the first with two walls) and the group of walls without a room.
    static func report(height: Double) -> PlanSurfaceReport {
        PlanSurfaceReport(rooms: [
            RoomSurfaceMeasurement(
                roomID: roomA,
                name: "Living room",
                floorArea: 12,
                perimeter: 14,
                faces: [
                    face(wall1, roomID: roomA, length: 4, height: height),
                    face(wall2, roomID: roomA, length: 3, height: height),
                ],
                usesAssumedHeight: true
            ),
            RoomSurfaceMeasurement(roomID: roomB, name: "Bedroom", floorArea: 9, perimeter: 12, faces: []),
            RoomSurfaceMeasurement(roomID: nil, name: "Other walls", floorArea: 0, perimeter: 0, faces: []),
        ])
    }

    /// One floor look per room with a floor finish.
    static func scene(_ document: FinishesDocument) -> Scene3DFinishes {
        var floors: [UUID: Scene3DSurfaceLook] = [:]
        for room in document.rooms {
            if let floor = room.floor { floors[room.roomID] = Scene3DSurfaceLook(color: floor.color) }
        }
        return Scene3DFinishes(floors: floors)
    }

    /// - Parameters:
    ///   - finishesStore: another store than `finishes` (a gated one, for example).
    ///   - measure: the default returns `report(height:)` for every plan.
    func model(
        finishesStore: (any FinishesStoring)? = nil,
        measure: @escaping @MainActor (FloorPlan, SurfaceMeasureOptions) -> PlanSurfaceReport = { _, options in
            FinishesHarness.report(height: options.assumedWallHeight)
        },
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) -> FinishesEditorViewModel {
        FinishesEditorViewModel(
            scan: scan,
            plan: FloorPlan(),
            store: scanStore,
            finishesStore: finishesStore ?? finishes,
            settingsStore: InMemorySettingsStore(),
            locale: Locale(identifier: "en_US_POSIX"),
            debounceSleep: gate.sleep,
            performance: monitor,
            measure: measure,
            makeSceneFinishes: { document, _ in FinishesHarness.scene(document) },
            onScanChanged: onScanChanged
        )
    }

    func loaded() async -> FinishesEditorViewModel {
        let model = model()
        await model.load()
        return model
    }

    /// Flushes, waits for the writes and releases the sleeping debounce timers.
    func finish(_ model: FinishesEditorViewModel) async {
        model.flush()
        await model.waitForPendingWrites()
        gate.open()
    }
}

@MainActor
@Suite("FinishesEditorViewModel")
struct FinishesEditorViewModelTests {
    let harness = FinishesHarness()

    @Test func loadWithoutAFileWritesNothing() async {
        let model = await harness.loaded()
        await harness.finish(model)

        #expect(model.phase == .ready)
        #expect(model.document == .empty)
        #expect(model.selectedRoomID == FinishesHarness.roomA)
        #expect(model.rooms.count == 2)
        #expect(harness.finishes.saveCount == 0)
        #expect(PerfVMSupport.spanCount(.finishesLoad, in: harness.monitor) == 1)
    }

    @Test(arguments: [FinishesError.unreadable("Damaged."), FinishesError.unsupportedSchemaVersion(9)])
    func unreadableFileBlocksEditingAndSaving(error: FinishesError) async {
        harness.finishes.setUnreadable(error, inScanFolder: harness.folder)
        let model = await harness.loaded()

        model.setKind(.paint, for: .wallDefault)
        model.resetAll()
        await harness.finish(model)

        let isBlocked = model.phase == .blocked(error.errorDescription ?? "")
        #expect(isBlocked)
        #expect(!model.canEdit)
        #expect(model.document == .empty)
        #expect(harness.finishes.saveCount == 0)
    }

    @Test func startOverReplacesOnlyAfterConfirmation() async {
        harness.finishes.setUnreadable(.unsupportedSchemaVersion(9), inScanFolder: harness.folder)
        let model = await harness.loaded()

        let unconfirmed = await model.startOver(confirmed: false)
        #expect(!unconfirmed)
        #expect(harness.finishes.saveCount == 0)

        let confirmed = await model.startOver(confirmed: true)
        await harness.finish(model)

        #expect(confirmed)
        #expect(model.phase == .ready)
        #expect(harness.stored == .empty)
        #expect(harness.finishes.saveCount == 1)
    }

    // A read that failed just now is not a damaged file: nothing may be edited, saved or
    // reset, and the next `load()` tries again.
    @Test func aReadFailureBlocksEditingUntilLoadSucceeds() async {
        harness.finishes.setUnreadable(.writeFailed("Busy."), inScanFolder: harness.folder)
        let model = await harness.loaded()

        let isFailed = model.phase == .failed(FinishesError.writeFailed("Busy.").errorDescription ?? "")
        #expect(isFailed)
        #expect(!model.canEdit)
        model.setKind(.paint, for: .wallDefault)
        #expect(model.document == .empty)
        let reset = await model.startOver(confirmed: true)
        #expect(!reset)

        harness.finishes.setUnreadable(nil, inScanFolder: harness.folder)
        await model.load()

        #expect(model.phase == .ready)
        #expect(model.selectedRoomID == FinishesHarness.roomA)
        await harness.finish(model)
        #expect(harness.finishes.loadCount == 2)
        #expect(harness.finishes.saveCount == 0)
    }

    @Test func aRoomThatLeftThePlanIsNoLongerSelected() async {
        let onlyBedroom = PlanSurfaceReport(rooms: [
            RoomSurfaceMeasurement(roomID: FinishesHarness.roomB, name: "Bedroom", floorArea: 9, perimeter: 12, faces: []),
        ])
        let model = harness.model(measure: { plan, options in
            plan.rooms.isEmpty ? FinishesHarness.report(height: options.assumedWallHeight) : onlyBedroom
        })
        await model.load()
        model.select(.wallFace(FinishesHarness.wall1))

        // The same plan again changes nothing.
        model.planDidChange(FloorPlan())
        #expect(model.selectedSurface == .wallFace(FinishesHarness.wall1))

        model.planDidChange(FloorPlan(rooms: [FloorPlan.Room(name: "Bedroom", polygon: [])]))

        #expect(model.report == onlyBedroom)
        #expect(model.rooms.count == 1)
        #expect(model.selectedRoomID == FinishesHarness.roomB)
        #expect(model.selectedSurface == .wallDefault)
        await harness.finish(model)
        #expect(harness.finishes.saveCount == 0)
    }

    @Test func aWallThatLeftThePlanIsNoLongerSelected() async {
        let withoutWall1 = PlanSurfaceReport(rooms: [
            RoomSurfaceMeasurement(
                roomID: FinishesHarness.roomA,
                name: "Living room",
                floorArea: 12,
                perimeter: 14,
                faces: [FinishesHarness.face(FinishesHarness.wall2, roomID: FinishesHarness.roomA, length: 3, height: 2.5)]
            ),
        ])
        let model = harness.model(measure: { plan, options in
            plan.rooms.isEmpty ? FinishesHarness.report(height: options.assumedWallHeight) : withoutWall1
        })
        await model.load()
        model.select(.wallFace(FinishesHarness.wall2))
        model.planDidChange(FloorPlan(rooms: [FloorPlan.Room(name: "Living room", polygon: [])]))

        // A wall that is still there stays selected.
        #expect(model.selectedSurface == .wallFace(FinishesHarness.wall2))

        model.select(.wallFace(FinishesHarness.wall1))
        model.planDidChange(FloorPlan(rooms: [FloorPlan.Room(name: "Living", polygon: [])]))

        #expect(model.selectedRoomID == FinishesHarness.roomA)
        #expect(model.selectedSurface == .wallDefault)
        await harness.finish(model)
        #expect(harness.finishes.saveCount == 0)
    }

    @Test func surfaceRowsListWallsFloorCeilingAndSkirting() async {
        let model = await harness.loaded()
        let titles = model.surfaceRows.map { $0.title }

        #expect(titles == ["All walls", "Wall 1", "Wall 2", "Floor", "Ceiling", "Skirting"])
        await harness.finish(model)
    }

    @Test func wallOverrideCanBeSetAndCleared() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        model.overrideWall(FinishesHarness.wall1)
        model.setKind(.tile, for: .wallFace(FinishesHarness.wall1))

        #expect(model.finish(for: .wallFace(FinishesHarness.wall1))?.kind == .tile)
        #expect(model.surfaceRows[1].isOverride)
        #expect(!model.surfaceRows[2].isOverride)

        model.clearOverride(FinishesHarness.wall1)

        #expect(model.finish(for: .wallFace(FinishesHarness.wall1)) == nil)
        #expect(model.surfaceRows[1].finishText == "Paint")
        await harness.finish(model)
    }

    @Test func kindThatTheSurfaceDoesNotAllowIsIgnored() async {
        let model = await harness.loaded()
        model.setKind(.plank, for: .ceiling)

        #expect(model.document == .empty)
        #expect(!model.canUndo)
        await harness.finish(model)
    }

    @Test func changingTheKindMovesADefaultColourAndKeepsACustomOne() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        model.setKind(.tile, for: .wallDefault)
        #expect(model.finish(for: .wallDefault)?.color == FinishSpec.defaultColor(for: .tile))

        let red = FurnitureColor(red: 1, green: 0, blue: 0)
        model.setColor(red, for: .wallDefault)
        model.setKind(.paint, for: .wallDefault)

        #expect(model.finish(for: .wallDefault)?.kind == .paint)
        #expect(model.finish(for: .wallDefault)?.color == red)
        await harness.finish(model)
    }

    @Test func aProductOfAnotherKindIsIgnored() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        let painted = model.document

        model.setProduct(.tile(TileParameters(piecesPerBox: 3)), for: .wallDefault)
        #expect(model.document == painted)

        model.setProduct(.paint(PaintParameters(coats: 3)), for: .wallDefault)
        #expect(model.finish(for: .wallDefault)?.paint?.coats == 3)
        await harness.finish(model)
    }

    @Test func storedFinishesAreClamped() async {
        let model = await harness.loaded()
        var spec = FinishSpec(kind: .paint)
        spec.paint = PaintParameters(coats: 99)
        model.setFinish(spec, for: .wallDefault)

        #expect(model.finish(for: .wallDefault)?.paint?.coats == 5)
        await harness.finish(model)
    }

    @Test func applyToAllRoomsCopiesTheFinish() async {
        let model = await harness.loaded()
        model.setKind(.plank, for: .floor)
        model.applyToAllRooms(.floor)

        #expect(model.document.finishes(forRoom: FinishesHarness.roomB).floor?.kind == .plank)
        #expect(model.document.rooms.count == 2)
        await harness.finish(model)
    }

    @Test func undoAndRedoRestoreTheDocument() async {
        let model = await harness.loaded()
        model.setKind(.plank, for: .floor)
        let withFloor = model.document

        model.undo()
        #expect(model.document == .empty)
        #expect(model.canRedo)

        model.redo()
        #expect(model.document == withFloor)
        #expect(!model.canRedo)
        await harness.finish(model)
    }

    @Test func typingAName_isOneUndoStep() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        model.setName("M", for: .wallDefault)
        model.setName("Ma", for: .wallDefault)
        model.setName("Matt", for: .wallDefault)

        model.undo()

        #expect(model.finish(for: .wallDefault)?.name == "Paint")
        await harness.finish(model)
    }

    @Test func leavingAFieldStartsANewUndoStep() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        model.setName("A", for: .wallDefault)
        model.endEditingStep()
        model.setName("AB", for: .wallDefault)

        model.undo()

        #expect(model.finish(for: .wallDefault)?.name == "A")
        await harness.finish(model)
    }

    @Test func draggingAColourIsOneUndoStepUntilThePickerPauses() async {
        let model = await harness.loaded()
        model.setKind(.paint, for: .wallDefault)
        let red = FurnitureColor(red: 1, green: 0, blue: 0)
        let green = FurnitureColor(red: 0, green: 1, blue: 0)
        let blue = FurnitureColor(red: 0, green: 0, blue: 1)
        model.setColor(red, for: .wallDefault, isContinuous: true)
        model.setColor(green, for: .wallDefault, isContinuous: true)
        // The save delay passed (here: a flush): the picker paused or was closed.
        model.flush()
        model.setColor(blue, for: .wallDefault, isContinuous: true)

        model.undo()
        #expect(model.finish(for: .wallDefault)?.color == green)
        model.undo()
        #expect(model.finish(for: .wallDefault)?.color == FinishSpec.defaultColor(for: .paint))
        await harness.finish(model)
    }

    @Test func resetRoomAndResetAll() async {
        let model = await harness.loaded()
        model.setKind(.plank, for: .floor)
        model.applyToAllRooms(.floor)

        model.resetRoom()
        #expect(model.document.room(id: FinishesHarness.roomA) == nil)
        #expect(model.document.room(id: FinishesHarness.roomB) != nil)

        model.resetAll()
        #expect(model.document.rooms.isEmpty)
        await harness.finish(model)
    }

    @Test func danglingIDsSurviveASave() async {
        let dangling = RoomFinishes(roomID: UUID(), floor: FinishSpec(kind: .plank))
        harness.finishes.setDocument(FinishesDocument(rooms: [dangling]), inScanFolder: harness.folder)
        let model = await harness.loaded()

        model.setKind(.paint, for: .ceiling)
        await harness.finish(model)

        #expect(harness.stored?.room(id: dangling.roomID) == dangling)
        #expect(harness.stored?.rooms.count == 2)
    }

    @Test func sceneFinishesFollowEveryEdit() async {
        let model = await harness.loaded()
        #expect(model.sceneFinishes.isEmpty)

        model.setKind(.plank, for: .floor)
        #expect(model.sceneFinishes.floors[FinishesHarness.roomA] != nil)

        model.undo()
        #expect(model.sceneFinishes.isEmpty)
        await harness.finish(model)
    }

    @Test func assumedWallHeightRemeasures() async {
        let model = await harness.loaded()
        #expect(model.report.face(FinishesHarness.wall1)?.height == 2.5)

        model.setAssumedWallHeight(3)
        #expect(model.report.face(FinishesHarness.wall1)?.height == 3.0)

        model.setAssumedWallHeight(100)
        #expect(model.document.assumedWallHeight == 3.0)
        await harness.finish(model)
    }
}
