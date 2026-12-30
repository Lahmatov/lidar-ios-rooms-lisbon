import Foundation
import Testing
@testable import ScanSpaceKit

/// What a tap does with each tool, and deleting.
@MainActor
@Suite("PlanEditorViewModel taps")
struct PlanEditorVMSelectionTests {
    private typealias Fixture = PlanEditorVMFixture

    private let harness = PlanEditorVMHarness()
    private let tolerance = 0.1

    @Test func theFixtureIsASoundPlan() {
        #expect(FloorPlanValidator.issues(in: Fixture.plan()) == [])
        #expect(FloorPlanValidator.issues(in: Fixture.editedPlan()) == [])
    }

    // MARK: Mode and select tool

    @Test func tapsAreIgnoredOutsideTheEditModeAndWhileTheScanIsShown() {
        let model = harness.model()
        model.showsScannedPlan = true
        let hitScan = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        let draggedScan = model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        model.showsScannedPlan = false
        model.endEditing()
        let hitAfterEnd = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)

        #expect(!hitScan)
        #expect(!draggedScan)
        #expect(!hitAfterEnd)
        #expect(model.selection == nil)
    }

    @Test func theSwitchShowsTheScannedPlan() {
        let model = harness.model(current: harness.storedEdit())
        #expect(model.displayedPlan == Fixture.editedPlan())
        model.showsScannedPlan = true
        #expect(model.displayedPlan == Fixture.plan())
    }

    @Test func selectToolSelectsWallsThenTheirCornersAndFeatures() {
        let model = harness.model()

        let hitWall = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        #expect(hitWall)
        #expect(model.selection == .wall(Fixture.wall1))

        let hitCorner = model.tap(atPlanPoint: Fixture.point(4, 0), tolerance: tolerance)
        #expect(hitCorner)
        #expect(model.selection == .corner(wallID: Fixture.wall1, end: .end))

        let hitDoor = model.tap(atPlanPoint: Fixture.point(1, 0), tolerance: tolerance)
        #expect(hitDoor)
        #expect(model.selection == .feature(Fixture.doorRef))
        #expect(harness.engine.operations.isEmpty)
    }

    @Test func tappingEmptyFloorDeselects() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let first = model.tap(atPlanPoint: Fixture.point(2, 1.5), tolerance: tolerance)
        let second = model.tap(atPlanPoint: Fixture.point(2, 1.5), tolerance: tolerance)

        #expect(first)
        #expect(!second)
        #expect(model.selection == nil)
        #expect(model.properties == nil)
    }

    @Test func anElementThatIsNotInThePlanCannotBeSelected() {
        let model = harness.model()
        model.select(.wall(Fixture.id(99)))
        #expect(model.selection == nil)
    }

    @Test func aPointThatIsNotFiniteIsIgnored() {
        let model = harness.model()
        let hit = model.tap(atPlanPoint: Fixture.point(.nan, 0), tolerance: tolerance)
        #expect(!hit)
    }

    // MARK: Adding features

    @Test(arguments: [PlanEditTool.addDoor, .addWindow, .addOpening])
    func featureToolsAddADefaultFeatureWhereTheWallWasTapped(tool: PlanEditTool) throws {
        let model = harness.model()
        model.setTool(tool)
        let added = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)

        let kind = try #require(tool.featureKind)
        let expected = PlanFeatureOperation.add(
            kind: kind,
            id: harness.newIDs[0],
            wallID: Fixture.wall1,
            centerOffset: 3,
            width: PlanFeatureDefaults.width(of: kind),
            height: PlanFeatureDefaults.height(of: kind),
            sillHeight: PlanFeatureDefaults.sillHeight(of: kind)
        )
        #expect(added)
        #expect(harness.engine.operations == [.feature(expected)])
        #expect(model.selection == .feature(PlanFeatureRef(kind: kind, id: harness.newIDs[0])))
        #expect(model.tool == .select)
        #expect(harness.committed.count == 1)
    }

    @Test func aFeatureTappedNearTheEndOfAWallIsMovedInside() throws {
        let model = harness.model()
        model.setTool(.addDoor)
        model.tap(atPlanPoint: Fixture.point(3.9, 0), tolerance: tolerance)

        guard case .feature(.add(_, _, _, let center, _, _, _))? = harness.engine.operations.last else {
            Issue.record("No feature was added.")
            return
        }
        // 4 m wall, 0.9 m door: the centre stays 0.45 m from the end.
        #expect(Fixture.isClose(center, 3.55))
    }

    @Test func aFeatureToolThatMissesEveryWallKeepsTheToolAndSaysWhatToDo() {
        let model = harness.model()
        model.setTool(.addWindow)
        let hit = model.tap(atPlanPoint: Fixture.point(2, 1.5), tolerance: tolerance)

        #expect(!hit)
        #expect(model.tool == .addWindow)
        #expect(model.statusMessage == PlanEditTool.addWindow.hint)
        #expect(harness.engine.operations.isEmpty)
    }

    // MARK: Adding a wall

    @Test func twoTapsAddAWall() {
        let model = harness.model()
        model.setTool(.addWall)

        let started = model.tap(atPlanPoint: Fixture.point(2, 0.02), tolerance: tolerance)
        #expect(started)
        #expect(harness.engine.operations.isEmpty)
        #expect(model.interaction.preview?.draftWall != nil)
        #expect(!model.interaction.isGestureActive)

        let ended = model.tap(atPlanPoint: Fixture.point(2.01, 2.98), tolerance: tolerance)
        #expect(ended)
        guard case .wall(.addWall(let id, let start, let end, let thickness, let height, let newRoomID))?
            = harness.engine.operations.last
        else {
            Issue.record("No wall was added.")
            return
        }
        #expect(id == harness.newIDs[0])
        #expect(newRoomID == harness.newIDs[1])
        #expect(Fixture.isClose(start, Fixture.point(2, 0)))
        #expect(Fixture.isClose(end, Fixture.point(2, 3)))
        #expect(thickness == PlanFeatureDefaults.partitionThickness)
        #expect(height == 2.5)
        #expect(model.selection == .wall(harness.newIDs[0]))
        #expect(model.tool == .select)
        #expect(model.interaction.preview == nil)
    }

    @Test func aWallEndTooCloseToItsStartIsRefusedAndTheStartStays() {
        let model = harness.model()
        model.setTool(.addWall)
        model.tap(atPlanPoint: Fixture.point(2, 0), tolerance: tolerance)
        let tooShort = model.tap(atPlanPoint: Fixture.point(2.01, 0), tolerance: tolerance)

        #expect(!tooShort)
        #expect(model.errorMessage != nil)
        #expect(harness.engine.operations.isEmpty)

        let ended = model.tap(atPlanPoint: Fixture.point(2, 3), tolerance: tolerance)
        #expect(ended)
        #expect(harness.engine.operations.count == 1)
    }

    @Test func anotherToolDropsAStartedWall() {
        let model = harness.model()
        model.setTool(.addWall)
        model.tap(atPlanPoint: Fixture.point(2, 0), tolerance: tolerance)
        model.setTool(.select)
        #expect(model.interaction.preview == nil)

        model.setTool(.addWall)
        model.tap(atPlanPoint: Fixture.point(2, 3), tolerance: tolerance)
        #expect(harness.engine.operations.isEmpty)
    }

    // MARK: Deleting

    @Test func deleteToolDeletesAFeatureAndAWallWithoutARoom() {
        let model = harness.model()
        model.setTool(.delete)
        let hitDoor = model.tap(atPlanPoint: Fixture.point(1, 0), tolerance: tolerance)
        let hitWall = model.tap(atPlanPoint: Fixture.point(6, 1), tolerance: tolerance)

        #expect(hitDoor)
        #expect(hitWall)
        #expect(harness.engine.operations == [
            .feature(.delete(Fixture.doorRef)),
            .wall(.deleteWall(wallID: Fixture.sharedWall, confirmsOuterWall: false)),
        ])
        #expect(model.state.plan.doors.isEmpty)
        #expect(model.state.plan.walls.count == 4)
        #expect(model.statusMessage == "Shared wall 1 deleted.")
    }

    @Test func anOuterWallIsDeletedOnlyAfterTheConfirmation() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.deleteSelection()

        #expect(model.pendingConfirmation
            == .deleteOuterWall(wallID: Fixture.wall1, wallName: "Wall 1 of Living room"))
        #expect(model.errorMessage == nil)
        #expect(model.state.plan == Fixture.plan())
        #expect(harness.committed.isEmpty)

        model.confirmPending()
        #expect(harness.engine.operations.last
            == .wall(.deleteWall(wallID: Fixture.wall1, confirmsOuterWall: true)))
        #expect(model.pendingConfirmation == nil)
        #expect(model.state.plan.wall(id: Fixture.wall1) == nil)
        #expect(model.selection == nil)
        #expect(model.changes.demolishedWallIDs == [Fixture.wall1])
        #expect(harness.committed.count == 1)
    }

    @Test func cancellingTheConfirmationKeepsTheWall() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.deleteSelection()
        model.cancelPending()
        model.confirmPending()

        #expect(model.pendingConfirmation == nil)
        #expect(model.state.plan == Fixture.plan())
    }

    @Test func aCornerCannotBeDeleted() {
        let model = harness.model(selecting: .corner(wallID: Fixture.wall1, end: .end))
        model.deleteSelection()
        #expect(model.errorMessage != nil)
        #expect(harness.engine.operations.isEmpty)
    }
}
