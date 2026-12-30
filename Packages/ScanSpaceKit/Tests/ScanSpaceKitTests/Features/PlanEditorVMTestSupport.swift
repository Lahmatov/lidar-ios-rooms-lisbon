import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `PlanEditing` that records what it was asked and answers with a script. Without a
/// script, walls follow simple rules (only the named wall changes) and features go
/// through the real engine, so a test can predict every result by hand.
final class PlanEditorVMScriptedEngine: PlanEditing {
    typealias Answer = Result<PlanEditOutcome, PlanEditFailure>
    typealias Script = @Sendable (PlanEditOperation, PlanEditState) -> Answer

    private struct Log {
        var operations: [PlanEditOperation] = []
        var states: [PlanEditState] = []
        var script: Script?
    }

    private let log = Mutex(Log())

    var operations: [PlanEditOperation] { log.withLock { $0.operations } }
    /// The state every operation was applied to.
    var states: [PlanEditState] { log.withLock { $0.states } }

    func setScript(_ script: Script?) {
        log.withLock { $0.script = script }
    }

    func refuse(with failure: PlanEditFailure) {
        setScript { _, _ in .failure(failure) }
    }

    func apply(_ operation: PlanEditOperation, to state: PlanEditState) -> Answer {
        let script = log.withLock { log -> Script? in
            log.operations.append(operation)
            log.states.append(state)
            return log.script
        }
        if let script { return script(operation, state) }
        return Self.simpleAnswer(operation, state)
    }

    static func simpleAnswer(_ operation: PlanEditOperation, _ state: PlanEditState) -> Answer {
        switch operation {
        case .feature:
            return PlanEditEngine().apply(operation, to: state)
        case .wall(let wallOperation):
            if case .deleteWall(let wallID, false) = wallOperation, state.plan.wall(id: wallID)?.roomID != nil {
                let name = PlanElementNaming.wallName(wallID, in: state.plan)
                return .failure(.outerWallNeedsConfirmation(wallID: wallID, wallName: name))
            }
            return .success(PlanEditOutcome(before: state.plan, after: edited(state, by: wallOperation)))
        }
    }

    private static func edited(_ state: PlanEditState, by operation: PlanWallOperation) -> PlanEditState {
        switch operation {
        case .setLength(let wallID, let meters, let movingEnd, let lock):
            let changed = changingWalls([wallID], in: state) { wall in
                let fixed = movingEnd == .end ? wall.start : wall.end
                let moving = movingEnd == .end ? wall.end : wall.start
                let direction = PlanGeometry.direction(from: fixed, to: moving) ?? PlanPoint(x: 1, z: 0)
                let target = fixed + direction * meters
                if movingEnd == .end { wall.end = target } else { wall.start = target }
            }
            return changed.settingLock(lock ? WallLengthLock(wallID: wallID, lengthMeters: meters) : nil, forWall: wallID)
        case .setLock(let wallID, let isLocked):
            let length = state.plan.wall(id: wallID)?.length ?? 0
            return state.settingLock(
                isLocked ? WallLengthLock(wallID: wallID, lengthMeters: length) : nil, forWall: wallID
            )
        case .moveAlongNormal(let wallID, let meters):
            return changingWalls([wallID], in: state) { wall in
                let direction = PlanGeometry.direction(from: wall.start, to: wall.end) ?? PlanPoint(x: 1, z: 0)
                let shift = PlanGeometry.normal(of: direction, side: .right) * meters
                wall.start = wall.start + shift
                wall.end = wall.end + shift
            }
        case .moveCorner(let wallID, let end, let position):
            return changingWalls([wallID], in: state) { wall in
                if end == .end { wall.end = position } else { wall.start = position }
            }
        case .setHeight(let wallIDs, let meters):
            return changingWalls(wallIDs, in: state) { $0.height = meters }
        case .setThickness(let wallIDs, let meters):
            return changingWalls(wallIDs, in: state) { $0.thickness = meters }
        case .addWall(let id, let start, let end, let thickness, let height, _):
            var copy = state
            copy.plan.walls.append(
                FloorPlan.Wall(id: id, start: start, end: end, thickness: thickness, height: height)
            )
            return copy
        case .deleteWall(let wallID, _):
            var copy = state
            copy.plan.walls.removeAll { $0.id == wallID }
            copy.plan.doors.removeAll { $0.wallID == wallID }
            copy.plan.windows.removeAll { $0.wallID == wallID }
            copy.plan.openings.removeAll { $0.wallID == wallID }
            return copy.settingLock(nil, forWall: wallID)
        }
    }

    private static func changingWalls(
        _ wallIDs: [UUID],
        in state: PlanEditState,
        _ change: (inout FloorPlan.Wall) -> Void
    ) -> PlanEditState {
        var copy = state
        copy.plan.walls = state.plan.walls.map { wall in
            guard wallIDs.contains(wall.id) else { return wall }
            var changed = wall
            change(&changed)
            return changed
        }
        return copy
    }
}

/// A 4 x 3 m living room and one wall that belongs to no room:
///
///     (0,0) --- wall 1, door at 0.5...1.4 m --- (4,0)      (6,0)
///       |                                         |          |
///     wall 4                                    wall 2     shared wall
///       |                                         |          |
///     (0,3) --- wall 3, window at x 1.8...3 --- (4,3)      (6,3)
///
/// The walls run clockwise as drawn, so the `.right` side of each is inside the room.
enum PlanEditorVMFixture {
    static let room = id(1)
    static let wall1 = id(11)
    static let wall2 = id(12)
    static let wall3 = id(13)
    static let wall4 = id(14)
    static let sharedWall = id(15)
    static let door = id(21)
    static let window = id(22)
    static let doorRef = PlanFeatureRef(kind: .door, id: door)
    static let windowRef = PlanFeatureRef(kind: .window, id: window)

    static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }

    static func point(_ x: Double, _ z: Double) -> PlanPoint { PlanPoint(x: x, z: z) }

    static func plan() -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(
                    id: room, name: "Living room", polygon: [point(0, 0), point(4, 0), point(4, 3), point(0, 3)]
                ),
            ],
            walls: [
                wall(wall1, from: point(0, 0), to: point(4, 0), roomID: room),
                wall(wall2, from: point(4, 0), to: point(4, 3), roomID: room),
                wall(wall3, from: point(4, 3), to: point(0, 3), roomID: room),
                wall(wall4, from: point(0, 3), to: point(0, 0), roomID: room),
                wall(sharedWall, from: point(6, 0), to: point(6, 3), roomID: nil),
            ],
            doors: [
                FloorPlan.Door(id: door, wallID: wall1, start: point(0.5, 0), end: point(1.4, 0), height: 2.1),
            ],
            windows: [
                FloorPlan.Window(
                    id: window, wallID: wall3, start: point(3, 3), end: point(1.8, 3), height: 1.4, sillHeight: 0.9
                ),
            ]
        )
    }

    private static func wall(
        _ id: UUID, from start: PlanPoint, to end: PlanPoint, roomID: UUID?
    ) -> FloorPlan.Wall {
        FloorPlan.Wall(id: id, roomID: roomID, start: start, end: end, thickness: 0.1, height: 2.5)
    }

    /// The fixture with wall 1 changed to 260 cm height: a plan that was edited before.
    static func editedPlan() -> FloorPlan {
        var edited = plan()
        edited.walls[0].height = 2.6
        return edited
    }

    static func isClose(_ first: Double, _ second: Double) -> Bool {
        abs(first - second) < 1e-6
    }

    static func isClose(_ first: PlanPoint, _ second: PlanPoint) -> Bool {
        PlanGeometry.distance(first, second) < 1e-6
    }
}

/// `PlanEditStoring` whose first save waits until the test lets it go on, so a test can
/// edit while a write is running. Everything is kept in the wrapped store.
///
/// `savePlanEdit` runs on a GCD thread inside `BlockingWork.run`, so a bounded semaphore
/// wait there is fine (the pattern of `RoomGatedFloorPlanStore`).
final class PlanEditorVMGatedStore: PlanEditStoring {
    private struct State {
        var hasStartedSaving = false
        var firstSaveTimedOut = false
    }

    /// How long the first save waits for `release()` before it gives up.
    private static let gateTimeoutSeconds = 30

    private let inner: InMemoryPlanEditStore
    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    init(wrapping inner: InMemoryPlanEditStore) {
        self.inner = inner
    }

    /// The first save was asked for (it may still be waiting).
    var hasStartedSaving: Bool { state.withLock { $0.hasStartedSaving } }

    /// `true` when the first save gave up waiting, so it was not held back by the gate.
    var firstSaveTimedOut: Bool { state.withLock { $0.firstSaveTimedOut } }

    /// Lets the first save go on.
    func release() {
        gate.signal()
    }

    func loadPlanEdit(inScanFolder folder: URL) throws -> PlanEditDocument? {
        try inner.loadPlanEdit(inScanFolder: folder)
    }

    func savePlanEdit(_ document: PlanEditDocument, inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws {
        let isFirstSave = state.withLock { state -> Bool in
            let isFirst = !state.hasStartedSaving
            state.hasStartedSaving = true
            return isFirst
        }
        if isFirstSave, gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds)) == .timedOut {
            state.withLock { $0.firstSaveTimedOut = true }
        }
        try inner.savePlanEdit(document, inScanFolder: folder, overwrite: overwrite)
    }

    func removePlanEdit(inScanFolder folder: URL, overwrite: PlanEditOverwrite) throws {
        try inner.removePlanEdit(inScanFolder: folder, overwrite: overwrite)
    }
}

/// Fakes around a `PlanEditorViewModel`, and a log of its callbacks.
@MainActor
final class PlanEditorVMHarness {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let edits = InMemoryPlanEditStore()
    let settings = InMemorySettingsStore()
    let engine = PlanEditorVMScriptedEngine()
    let gate = FinishesSleepGate()
    let monitor = PerformanceMonitor()

    /// The ids the model gets for new elements, in this order.
    let newIDs: [UUID] = (101...120).map { PlanEditorVMFixture.id($0) }
    private(set) var usedIDCount = 0
    private(set) var committed: [CurrentFloorPlan] = []
    private(set) var finishChanges: [PlanEditFinishChange] = []
    private(set) var scans: [ScanMeta] = []
    /// "finishes" and "plan", in the order of the callbacks.
    private(set) var events: [String] = []

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "plan-edit.json"] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }
    var stored: PlanEditDocument? { edits.storedDocument(inScanFolder: folder) }

    func setUnit(_ unit: LengthUnit) {
        var changed = settings.load()
        changed.lengthUnit = unit
        settings.save(changed)
    }

    /// A model in edit mode (unless `current` blocks it).
    /// - Parameter planEditStore: stands in for `edits`, e.g. a store that wraps it.
    func model(
        current: CurrentFloorPlan? = nil,
        engine: (any PlanEditing)? = nil,
        planEditStore: (any PlanEditStoring)? = nil,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> PlanEditorViewModel {
        let model = PlanEditorViewModel(
            scan: scan,
            current: current ?? CurrentFloorPlan(scanned: PlanEditorVMFixture.plan()),
            store: scanStore,
            planEditStore: planEditStore ?? edits,
            settingsStore: settings,
            engine: engine ?? self.engine,
            locale: locale,
            debounceSleep: gate.sleep,
            performance: monitor,
            makeID: { self.nextID() },
            onPlanCommitted: { plan in
                self.committed.append(plan)
                self.events.append("plan")
            },
            onFinishChanges: { changes in
                self.finishChanges.append(contentsOf: changes)
                self.events.append("finishes")
            },
            onScanChanged: { meta in self.scans.append(meta) }
        )
        model.beginEditing()
        return model
    }

    /// A model with the wall, door or window already selected.
    func model(selecting selection: PlanEditSelection) -> PlanEditorViewModel {
        let model = self.model()
        model.select(selection)
        return model
    }

    /// What a stored edit of the fixture loads as.
    func storedEdit() -> CurrentFloorPlan {
        let document = PlanEditDocument(
            plan: PlanEditorVMFixture.editedPlan(),
            scanFingerprint: PlanFingerprint.make(of: PlanEditorVMFixture.plan())
        )
        edits.setDocument(document, inScanFolder: folder)
        return CurrentFloorPlan(scanned: PlanEditorVMFixture.plan(), edit: document)
    }

    /// Flushes, waits for the writes and releases the sleeping debounce timers.
    func finish(_ model: PlanEditorViewModel) async {
        model.flush()
        await model.waitForPendingWrites()
        gate.open()
    }

    private func nextID() -> UUID {
        let id = newIDs[usedIDCount % newIDs.count]
        usedIDCount += 1
        return id
    }
}
