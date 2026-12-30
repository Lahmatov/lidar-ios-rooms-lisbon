import Foundation
import Testing
import simd
@testable import ScanSpaceKit

/// "Whole layout": choosing and marking corners, solving, and adjusting the alignment.
@MainActor
@Suite("AR try-on alignment")
struct ARTryOnViewModelAlignmentTests {
    private typealias Support = ARTryOnTestSupport

    private func readyModel(
        session: FakeARTryOnSession,
        plan: FloorPlan = ARTryOnTestSupport.plan(),
        locked: Set<UUID> = [],
        performance: any PerformanceRecording = NoopPerformanceRecorder()
    ) async -> ARTryOnViewModel {
        let model = Support.makeModel(session: session, plan: plan, locked: locked, performance: performance)
        let isReady = await Support.becomeReady(model, session)
        #expect(isReady)
        return model
    }

    private func cornerID(_ index: Int) -> PlanAlignmentCorner.ID {
        PlanAlignmentCorner.ID(roomID: ARTryOnTestSupport.roomID, index: index)
    }

    private func solution(of model: ARTryOnViewModel) -> PlanAlignmentSolution? {
        guard case .aligned(let solution) = model.alignmentStep else { return nil }
        return solution
    }

    // MARK: Choosing corners

    @Test("the longest wall's corners are suggested and the first is marked first")
    func suggestion() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        #expect(model.mode == .wholeLayout)
        #expect(model.alignmentStep == .notStarted)
        #expect(session.interaction == .none)

        model.beginAlignment()

        #expect(model.corners.count == 4)
        #expect(model.firstCorner?.id == cornerID(0))
        #expect(model.secondCorner?.id == cornerID(1))
        #expect(model.alignmentStep == .markFirst)
        #expect(session.interaction == .markFloor)
        #expect(session.items.isEmpty)
    }

    @Test("other corners can be chosen, unusable pairs are refused with the solver's words")
    func choosingCorners() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()

        model.selectCorner(cornerID(2), slot: .second)
        #expect(model.secondCorner?.id == cornerID(2))
        #expect(model.notice == nil)

        model.selectCorner(cornerID(2), slot: .first)
        #expect(model.firstCorner?.id == cornerID(0))
        #expect(model.notice?.text == PlanAlignmentFailure.planPointsTooClose.message)

        model.selectCorner(cornerID(3), slot: .first)
        #expect(model.firstCorner?.id == cornerID(3))
        #expect(model.notice == nil)
    }

    @Test("changing corner 1 after it was marked starts the marking again")
    func changingMarkedCorner() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()
        session.centerHit = Support.hit(Support.firstWorldMark)
        model.markAtScreenCenter()
        #expect(model.alignmentStep == .markSecond)

        // The same corner again, and corner 2, keep the mark.
        model.selectCorner(cornerID(0), slot: .first)
        model.selectCorner(cornerID(2), slot: .second)
        #expect(model.alignmentStep == .markSecond)

        model.selectCorner(cornerID(3), slot: .first)
        #expect(model.alignmentStep == .markFirst)
        #expect(session.markers.isEmpty)
    }

    @Test("a plan without a usable wall cannot be aligned")
    func planWithoutCorners() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, plan: .empty)

        model.beginAlignment()

        #expect(model.alignmentStep == .notStarted)
        #expect(model.notice?.text == ARTryOnTexts.noUsableCorners)
        #expect(session.interaction == .none)
    }

    @Test("choosing a room limits the corners and suggests that room's longest wall")
    func choosingARoom() async {
        let kitchenID = UUID()
        var plan = Support.plan()
        plan.rooms.append(FloorPlan.Room(id: kitchenID, name: "Kitchen", polygon: [
            PlanPoint(x: 5, z: 0), PlanPoint(x: 6, z: 0), PlanPoint(x: 6, z: 1.5), PlanPoint(x: 5, z: 1.5),
        ]))
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session, plan: plan)
        #expect(model.alignmentRooms.map(\.name) == ["Living room", "Kitchen"])
        model.beginAlignment()
        #expect(model.corners.count == 8)

        model.selectAlignmentRoom(kitchenID)

        #expect(model.alignmentRoomID == kitchenID)
        #expect(model.corners.count == 4)
        #expect(model.firstCorner?.id == PlanAlignmentCorner.ID(roomID: kitchenID, index: 1))
        #expect(model.secondCorner?.id == PlanAlignmentCorner.ID(roomID: kitchenID, index: 2))
        #expect(model.alignmentStep == .markFirst)
    }

    // MARK: Solving

    @Test("two marks give the worked example and the items at their world poses")
    func workedExample() async {
        let session = FakeARTryOnSession()
        let monitor = PerformanceMonitor()
        let model = await readyModel(session: session, locked: [Support.tableID], performance: monitor)

        model.beginAlignment()
        session.send(.floorTapped(Support.hit(Support.firstWorldMark)))
        let isFirstMarked = await PerfVMSupport.waitUntil { model.alignmentStep == .markSecond }
        #expect(isFirstMarked)
        #expect(session.markers == [ARTryOnMarker(id: 1, position: Support.firstWorldMark)])

        session.centerHit = Support.hit(Support.secondWorldMark)
        model.markAtScreenCenter()

        // Plan +X points along world -Z: a turn of pi / 2. The middle (1, 0) of the
        // corners turns to (0, -1) and must land on (1, 0): a shift of (1, 1).
        let alignment = solution(of: model)?.alignment
        #expect(abs((alignment?.rotationRadians ?? 0) - Double.pi / 2) < Support.tolerance)
        #expect(abs((alignment?.translation.x ?? 0) - 1) < Support.tolerance)
        #expect(abs((alignment?.translation.y ?? 0) - 1) < Support.tolerance)
        #expect(model.alignment == alignment)
        #expect(session.markers.map(\.id) == [1, 2])

        // Sofa: plan (1, 0.5) -> (0.5, -1) + (1, 1). Table: plan (0.5, 0.5) -> (0.5, -0.5) + (1, 1).
        #expect(session.items.map(\.id) == [Support.sofaID, Support.tableID])
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.5, y: 0, z: 0, yaw: .pi / 2))
        #expect(Support.isClose(session.item(Support.tableID)?.pose, x: 1.5, y: 0, z: 0.5, yaw: .pi / 2))
        #expect(session.item(Support.sofaID)?.name == "Sofa")
        #expect(session.item(Support.sofaID)?.isMovable == true)
        #expect(session.item(Support.tableID)?.isMovable == false)
        #expect(session.interaction == .moveItems)
        #expect(PerfVMSupport.spanCount(.arAlignment, in: monitor) == 1)
        #expect(PerfVMSupport.lastCount(.arAlignment, in: monitor) == 2)
    }

    @Test("marks too close together fail with the message, show no items and can be repeated")
    func marksTooClose() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)

        Support.align(model, session, second: SIMD3<Double>(1, 0, 0.8))

        #expect(model.alignmentStep == .failed(.marksTooClose))
        #expect(model.alignment == nil)
        #expect(session.items.isEmpty)
        #expect(session.interaction == .none)
        let text = model.stepText(unit: .cm)
        #expect(text?.contains(PlanAlignmentFailure.marksTooClose.message) == true)

        model.markAgain()
        #expect(model.alignmentStep == .markFirst)
        #expect(session.markers.isEmpty)
        #expect(session.interaction == .markFloor)
    }

    @Test("a mismatch over the limit advises to mark again")
    func mismatchWarning() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)

        // 2.3 m between the marks, 2 m in the plan.
        Support.align(model, session, second: SIMD3<Double>(1, 0, -1.3))

        #expect(solution(of: model)?.needsWarning == true)
        let text = model.stepText(unit: .cm, locale: Locale(identifier: "en_US_POSIX"))
        #expect(text?.contains("About 230 cm measured, 200 cm in the plan.") == true)
        #expect(text?.contains(ARTryOnTexts.mismatchAdvice) == true)
    }

    @Test("the button says so when there is no floor under the reticle")
    func noFloorUnderReticle() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()

        model.markAtScreenCenter()
        let firstNotice = model.notice
        model.markAtScreenCenter()

        #expect(firstNotice?.text == ARTryOnTexts.noFloorAtCenter)
        // Told again, not swallowed as the same value.
        #expect(model.notice != firstNotice)
        #expect(model.alignmentStep == .markFirst)
    }

    // MARK: Wall direction

    @Test("one corner and a point along its wall pin the corner on its mark")
    func wallDirection() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()
        #expect(model.highlightedWall == nil)

        model.useWallDirection(true)
        #expect(model.highlightedWall?.start == PlanPoint(x: 0, z: 0))
        #expect(model.highlightedWall?.end == PlanPoint(x: 2, z: 0))
        session.centerHit = Support.hit(Support.firstWorldMark)
        model.markAtScreenCenter()
        // Only 0.7 m along the 2 m wall: any point on it will do.
        session.centerHit = Support.hit(SIMD3<Double>(1, 0, 0.3))
        model.markAtScreenCenter()

        let solved = solution(of: model)
        #expect(solved?.mismatch == nil)
        #expect(abs((solved?.alignment.rotationRadians ?? 0) - Double.pi / 2) < Support.tolerance)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.5, y: 0, z: 0, yaw: .pi / 2))
    }

    @Test("switching the wall direction off picks a usable second corner")
    func wallDirectionOff() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()
        model.useWallDirection(true)
        // Allowed now: corner 2 is not used.
        model.selectCorner(cornerID(1), slot: .first)
        #expect(model.firstCorner?.id == cornerID(1))

        model.useWallDirection(false)

        // The corner furthest from (2, 0) is (0, 1).
        #expect(model.secondCorner?.id == cornerID(3))
    }

    // MARK: Fine adjustment

    @Test("nudging, turning and raising move every item with the plan")
    func fineAdjustment() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)

        // Without a camera pose, right is world +X.
        model.nudgeAlignment(right: ARTryOnViewModel.alignmentNudgeStepMeters, forward: 0)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.52, y: 0, z: 0, yaw: .pi / 2))

        // A camera turned by pi / 2 looks along world -X.
        session.currentCameraPose = ARCameraPose(position: SIMD3<Double>(0, 1.5, 0), yawRadians: .pi / 2)
        model.nudgeAlignment(right: 0, forward: ARTryOnViewModel.alignmentNudgeStepMeters)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 1.5, y: 0, z: 0, yaw: .pi / 2))

        // A quarter turn about the phone at the origin takes (1.5, 0) to (0, -1.5).
        model.turnAlignment(byDegrees: 90)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 0, y: 0, z: -1.5, yaw: .pi))

        model.raiseAlignment(by: ARTryOnViewModel.alignmentRaiseStepMeters)
        #expect(Support.isClose(session.item(Support.sofaID)?.pose, x: 0, y: 0.01, z: -1.5, yaw: .pi))
    }

    @Test("adjusting keeps a moved item where the user put it in the plan")
    func adjustmentKeepsMovedItems() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        Support.align(model, session)
        model.select(itemID: Support.sofaID)
        model.nudgeSelected(right: 0.05, forward: 0)
        let before = model.movedPlacementPoses().first

        model.nudgeAlignment(right: 0.02, forward: 0)
        model.turnAlignment(byDegrees: 1)

        let after = model.movedPlacementPoses().first
        #expect(before != nil)
        #expect(after == before)
        #expect(model.movedPlacementPoses().count == 1)
        // The table was not moved by the user: it follows the plan.
        let table = FurniturePose3D(solid: Support.solid(id: Support.tableID, x: 0.5, z: 0.5))
        let expected = model.alignment.map { table.inWorld($0) }
        #expect(session.item(Support.tableID)?.pose == expected)
    }

    @Test("adjusting does nothing before the plan is aligned")
    func adjustmentNeedsAlignment() async {
        let session = FakeARTryOnSession()
        let model = await readyModel(session: session)
        model.beginAlignment()

        model.nudgeAlignment(right: 1, forward: 1)
        model.turnAlignment(byDegrees: 10)
        model.raiseAlignment(by: 1)

        #expect(model.alignment == nil)
        #expect(session.items.isEmpty)
    }
}
