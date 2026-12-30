import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Plans and items for the Phase 6 editing tests (snapping, wall distances, live
/// collisions). Geometry is compared with a tolerance, never exactly.
enum SnapTestSupport {
    static let tolerance = 1e-6

    static func snapIsClose(_ a: Double, _ b: Double, tolerance: Double = SnapTestSupport.tolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func snapIsClose(_ a: PlanPoint, _ b: PlanPoint, tolerance: Double = SnapTestSupport.tolerance) -> Bool {
        snapIsClose(a.x, b.x, tolerance: tolerance) && snapIsClose(a.z, b.z, tolerance: tolerance)
    }

    /// A 1.0 × 0.5 m item.
    static let snapItemSize = SIMD2<Double>(1.0, 0.5)

    static func snapPoints(_ coordinates: [(Double, Double)]) -> [PlanPoint] {
        coordinates.map { PlanPoint(x: $0.0, z: $0.1) }
    }

    /// One 4 × 3 m room (0…4 × 0…3) with a wall on every side of its outline.
    static func snapRectanglePlan() -> FloorPlan {
        let corners = snapPoints([(0, 0), (4, 0), (4, 3), (0, 3)])
        return snapPlan(corners: corners)
    }

    /// An L-shaped room: (0,0) (4,0) (4,2) (2,2) (2,4) (0,4), walls along the outline.
    static func snapLShapedPlan() -> FloorPlan {
        let corners = snapPoints([(0, 0), (4, 0), (4, 2), (2, 2), (2, 4), (0, 4)])
        return snapPlan(corners: corners)
    }

    /// A 4 × 4 m room with its south-east corner cut off by a diagonal wall from (4, 2)
    /// to (2, 4).
    static func snapDiagonalPlan() -> FloorPlan {
        let corners = snapPoints([(0, 0), (4, 0), (4, 2), (2, 4), (0, 4)])
        return snapPlan(corners: corners)
    }

    /// The 4 × 3 m room with an interior wall from (2, 0) to (2, 1.5), 10 cm thick, and
    /// a sink (fixed object, 0.6 × 0.5 m) centred at (3.5, 2.7).
    static func snapInteriorWallPlan() -> FloorPlan {
        var plan = snapRectanglePlan()
        plan.walls.append(FloorPlan.Wall(
            id: RoomTestIDs.id(60),
            start: PlanPoint(x: 2, z: 0),
            end: PlanPoint(x: 2, z: 1.5),
            thickness: 0.1,
            height: 2.5
        ))
        plan.objects.append(FloorPlan.ExistingObject(
            id: RoomTestIDs.id(61),
            category: PlanObjectCategory.sink,
            roomID: RoomTestIDs.room,
            center: PlanPoint(x: 3.5, z: 2.7),
            width: 0.6,
            depth: 0.5,
            height: 0.9
        ))
        return plan
    }

    static func snapPlan(corners: [PlanPoint]) -> FloorPlan {
        var walls: [FloorPlan.Wall] = []
        for index in corners.indices {
            let next = corners[(index + 1) % corners.count]
            walls.append(FloorPlan.Wall(
                id: RoomTestIDs.id(UInt8(70 + index)),
                roomID: RoomTestIDs.room,
                start: corners[index],
                end: next,
                thickness: 0.1,
                height: 2.5
            ))
        }
        return FloorPlan(rooms: [FloorPlan.Room(id: RoomTestIDs.room, name: "Room", polygon: corners)], walls: walls)
    }

    static func snapItem(
        _ number: UInt8,
        category: FurnitureCategory = .storage,
        widthCm: Double = 100,
        depthCm: Double = 50
    ) -> FurnitureItem {
        FurnitureTestSupport.item(
            id: RoomTestIDs.id(number), name: "Item \(number)", category: category, widthCm: widthCm, depthCm: depthCm
        )
    }

    static func snapResolved(
        _ number: UInt8,
        item: FurnitureItem,
        at position: PlanPoint,
        rotation: Double = 0
    ) -> ResolvedPlacement {
        LayoutUITestSupport.resolved(number, item: item, at: position, rotation: rotation)
    }
}

/// A validator for the editor tests: answers with one violation (on every placement)
/// whose message names the first placement's x position in centimetres ("x 210"), and
/// can hold back the first call matching `gateWhen` until the test releases it. Calls
/// run on GCD threads inside `BlockingWork.run` in any order, so the gate looks at the
/// input, never at the call order. A bounded semaphore wait there is fine; test code
/// never waits on the semaphore.
final class UndoGatedValidator: LayoutValidating {
    private struct State {
        var calls = 0
        var hasGated = false
        var gatedCallFinished = false
        var timedOut = false
    }

    private static let gateTimeoutSeconds = 10
    private let gateWhen: (@Sendable (LayoutValidationInput) -> Bool)?
    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    init(gateWhen: (@Sendable (LayoutValidationInput) -> Bool)? = nil) {
        self.gateWhen = gateWhen
    }

    var callCount: Int { state.withLock { $0.calls } }
    var timedOut: Bool { state.withLock { $0.timedOut } }
    var gatedCallFinished: Bool { state.withLock { $0.gatedCallFinished } }

    func release() { gate.signal() }

    func validate(_ input: LayoutValidationInput) -> LayoutValidationReport {
        let matches = gateWhen?(input) ?? false
        let isGated = state.withLock { state -> Bool in
            state.calls += 1
            guard matches, !state.hasGated else { return false }
            state.hasGated = true
            return true
        }
        if isGated {
            let outcome = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
            state.withLock { state in
                state.gatedCallFinished = true
                if outcome == .timedOut { state.timedOut = true }
            }
        }
        return Self.report(for: input)
    }

    /// "x <cm>" of the first placement, or "empty".
    static func message(for input: LayoutValidationInput) -> String {
        guard let first = input.placements.first else { return "empty" }
        let centimetres = Int((first.placement.position.x * 100).rounded())
        return "x \(centimetres)"
    }

    static func report(for input: LayoutValidationInput) -> LayoutValidationReport {
        let text = message(for: input)
        let violation = LayoutViolation(
            kind: .itemOverlap,
            placementIDs: input.placementOrder,
            message: text,
            userDescription: text
        )
        return LayoutValidationReport(violations: [violation], placementOrder: input.placementOrder)
    }
}

/// An editor and the fakes behind it, for the Phase 6 editor tests. Snapping is off and
/// saves are not coalesced unless a test asks for it.
@MainActor
struct UndoEditorEnvironment {
    let scan = ScanMeta.fixture("Flat", kind: .room)
    let scanStore: FakeScanStore
    let layoutStore = FurnitureFakeLayoutStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let sofa = LayoutUITestSupport.sofa()
    let table = LayoutUITestSupport.table()

    init() {
        scanStore = FakeScanStore(scans: [scan])
        scanStore.update { $0.filesOnDisk = ["floorplan.json", "layouts"] }
        let sofa = self.sofa
        catalogStore.update { $0.items = [sofa] }
    }

    var folder: URL { scanStore.folderURL(id: scan.id, kind: .room) }

    func undoMakeEditor(
        plan: FloorPlan = LayoutUITestSupport.twoRoomPlan(),
        validator: any LayoutValidating = LayoutValidator(),
        saveCoalescingWindow: Duration = .zero
    ) -> LayoutEditorViewModel {
        let editor = LayoutEditorViewModel(
            scan: scan,
            plan: plan,
            store: scanStore,
            furniture: FurnitureTestSupport.services(
                catalogStore: catalogStore,
                builtInCatalog: FurnitureFakeBuiltInCatalog(items: [table]),
                layoutStore: layoutStore
            ),
            locale: LayoutUITestSupport.posix,
            lengthUnit: .cm,
            validator: validator,
            saveCoalescingWindow: saveCoalescingWindow
        )
        editor.snapSettings = .off
        return editor
    }

    /// A loaded editor whose scan has `layouts` stored (the first one is open).
    func undoLoadedEditor(
        layouts: [FurnitureLayout] = [],
        plan: FloorPlan = LayoutUITestSupport.twoRoomPlan(),
        validator: any LayoutValidating = LayoutValidator(),
        saveCoalescingWindow: Duration = .zero
    ) async -> LayoutEditorViewModel {
        let folder = self.folder
        if !layouts.isEmpty { layoutStore.update { $0.layouts[folder] = layouts } }
        let editor = undoMakeEditor(plan: plan, validator: validator, saveCoalescingWindow: saveCoalescingWindow)
        await editor.load()
        return editor
    }

    func undoStoredLayout(_ name: String) -> FurnitureLayout? {
        layoutStore.snapshot.layouts[folder]?.first { $0.name == name }
    }

    var undoSaveCount: Int { layoutStore.snapshot.savedLayouts.count }

    /// "A" with the sofa at (2, 1.5) in the studio.
    func undoSofaLayout(name: String = "A", at position: PlanPoint = PlanPoint(x: 2, z: 1.5)) -> FurnitureLayout {
        FurnitureLayout(name: name, placements: [LayoutUITestSupport.placement(1, item: sofa, at: position)])
    }

    /// The sofa's position in the open layout.
    func undoSofaPosition(_ editor: LayoutEditorViewModel) -> PlanPoint? {
        editor.layout?.placement(id: RoomTestIDs.id(1))?.position
    }
}

/// Polls `condition` (yielding, never blocking) until it holds or 10 s passed.
@MainActor
func undoEventually(_ condition: @MainActor () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(10)
    while !condition() {
        guard clock.now < deadline else { return false }
        try? await Task.sleep(for: .milliseconds(2))
    }
    return true
}
