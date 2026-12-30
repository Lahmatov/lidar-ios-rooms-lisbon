import Foundation
import Testing
@testable import ScanSpaceKit

/// Dragging: ticks write the preview only, the end commits once.
@MainActor
@Suite("PlanEditorViewModel drags")
struct PlanEditorVMGestureTests {
    private typealias Fixture = PlanEditorVMFixture

    private let harness = PlanEditorVMHarness()
    /// Snaps within 0.05 m.
    private let tolerance = 0.1

    @Test func ticksWriteOnlyThePreviewAndTheEndCommitsOnce() async {
        let model = harness.model()
        let began = model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        #expect(began)
        #expect(model.selection == .wall(Fixture.wall1))
        #expect(model.interaction.isGestureActive)

        let gestureProbe = PerfVMObservationProbe()
        gestureProbe.track { _ = model.interaction.isGestureActive }
        let stateProbe = PerfVMObservationProbe()
        stateProbe.track {
            _ = model.state
            _ = model.current
            _ = model.selection
            _ = model.properties
            _ = model.elements
            _ = model.dimensions
            _ = model.canUndo
            _ = model.statusMessage
            _ = model.errorMessage
        }
        for z in [0.2, 0.4, 0.5] {
            model.drag(toPlanPoint: Fixture.point(3, z))
        }

        #expect(!gestureProbe.didChange)
        #expect(!stateProbe.didChange)
        #expect(!model.canUndo)
        #expect(harness.committed.isEmpty)
        #expect(!model.hasUnsavedChanges)
        #expect(harness.edits.saveCount == 0)
        #expect(harness.engine.operations == [
            .wall(.moveAlongNormal(wallID: Fixture.wall1, meters: 0.2)),
            .wall(.moveAlongNormal(wallID: Fixture.wall1, meters: 0.4)),
            .wall(.moveAlongNormal(wallID: Fixture.wall1, meters: 0.5)),
        ])
        let committedState = PlanEditState(plan: Fixture.plan())
        #expect(harness.engine.states == [committedState, committedState, committedState])

        let preview = model.interaction.preview
        #expect(preview?.changedWallIDs == [Fixture.wall1])
        #expect(preview?.plan.wall(id: Fixture.wall1)?.start == Fixture.point(0, 0.5))
        #expect(preview?.dimensions.map(\.text) == ["400.0 cm"])
        #expect(preview?.refusal == nil)

        model.endDrag()
        #expect(gestureProbe.didChange)
        #expect(!model.interaction.isGestureActive)
        #expect(model.interaction.preview == nil)
        #expect(harness.engine.operations.count == 3)
        #expect(model.state.plan.wall(id: Fixture.wall1)?.start == Fixture.point(0, 0.5))
        #expect(harness.committed.count == 1)
        #expect(model.canUndo)
        #expect(model.statusMessage == "Wall 1 of Living room moved.")

        model.undo()
        #expect(model.state == committedState)
        #expect(!model.canUndo)
        await harness.finish(model)
    }

    @Test func aRefusedPreviewIsNotCommitted() {
        let model = harness.model()
        let failure = PlanEditFailure.lockedLength(wallID: Fixture.wall2, wallName: "Wall 2 of Living room")
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        // An accepted tick before the refused one must not be committed either.
        model.drag(toPlanPoint: Fixture.point(3, 0.3))
        harness.engine.refuse(with: failure)
        model.drag(toPlanPoint: Fixture.point(3, 0.5))

        #expect(model.interaction.preview?.refusal == failure.message)
        #expect(model.interaction.preview?.plan == Fixture.plan())
        #expect(model.errorMessage == nil)

        model.endDrag()
        #expect(model.errorMessage == failure.message)
        #expect(model.state.plan == Fixture.plan())
        #expect(!model.canUndo)
        #expect(harness.committed.isEmpty)
        #expect(!model.hasUnsavedChanges)
        #expect(!model.interaction.isGestureActive)
    }

    @Test func cancelDragDropsThePreview() {
        let model = harness.model()
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        model.drag(toPlanPoint: Fixture.point(3, 0.5))
        model.cancelDrag()
        model.endDrag()

        #expect(model.interaction.preview == nil)
        #expect(model.state.plan == Fixture.plan())
        #expect(harness.committed.isEmpty)
        #expect(PerfVMSupport.spanCount(.planEditDrag, in: harness.monitor) == 1)
        #expect(PerfVMSupport.spanCount(.planEditCommit, in: harness.monitor) == 0)
    }

    @Test func aDragWithoutAMoveIsNotAnEdit() {
        let model = harness.model()
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        model.endDrag()
        #expect(harness.committed.isEmpty)
        #expect(!model.canUndo)
        #expect(model.errorMessage == nil)
    }

    @Test func nothingElseIsEditedWhileADragRuns() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        let accepted = model.setValue("350", for: .wallLength)
        model.setLock(true)
        model.undo()
        let beganAgain = model.beginDrag(atPlanPoint: Fixture.point(1, 0), tolerance: tolerance)

        #expect(!accepted)
        #expect(!beganAgain)
        #expect(harness.engine.operations.isEmpty)
        model.cancelDrag()
    }

    @Test func aCornerIsSnappedAgainstTheOtherEndsOfItsWalls() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let corner = Fixture.point(4, 0)
        // 3 cm beside the upright line through (4, 3), the other end of wall 2. Every
        // corner, every wall and the level line through (0, 0) are further away than the
        // 5 cm threshold, so only that anchor can move the point.
        let finger = Fixture.point(4.03, -0.33)
        let began = model.beginDrag(atPlanPoint: corner, tolerance: tolerance)
        model.drag(toPlanPoint: finger)

        #expect(began)
        #expect(harness.engine.operations.count == 1)
        guard case .wall(.moveCorner(let wallID, let end, let target)) = harness.engine.operations.last else {
            Issue.record("Expected a corner move, got \(harness.engine.operations)")
            return
        }
        #expect(wallID == Fixture.wall1)
        #expect(end == .end)
        #expect(Fixture.isClose(target, Fixture.point(4, -0.33)))
        let guides = model.interaction.preview?.guides ?? []
        #expect(guides.map(\.kind) == [PlanEditGuide.Kind.angle])
        #expect(guides.first.map { Fixture.isClose($0.start, Fixture.point(4, 3)) } == true)
        model.endDrag()
        #expect(harness.committed.count == 1)
    }

    @Test func aFeatureMovesAlongItsWallAndStopsAtTheEnd() throws {
        let model = harness.model()
        model.beginDrag(atPlanPoint: Fixture.point(1, 0), tolerance: tolerance)
        // The sideways part of the move is ignored.
        model.drag(toPlanPoint: Fixture.point(1.6, 0.4))
        let moved = try #require(lastFeatureCenter())
        // From the wall's start to the door and from the door to the wall's end.
        #expect(model.interaction.preview?.dimensions.map(\.text) == ["110.0 cm", "200.0 cm"])
        #expect(model.interaction.preview?.changedFeatureIDs == [Fixture.door])
        model.drag(toPlanPoint: Fixture.point(9, 0))
        let stopped = try #require(lastFeatureCenter())
        model.endDrag()

        // The door's centre starts at 0.95 m.
        #expect(Fixture.isClose(moved, 1.55))
        #expect(Fixture.isClose(stopped, 3.55))
        #expect(harness.committed.count == 1)
        #expect(model.statusMessage == "Door in Wall 1 of Living room moved.")
    }

    private func lastFeatureCenter() -> Double? {
        guard case .feature(.move(let ref, let center))? = harness.engine.operations.last, ref == Fixture.doorRef else {
            return nil
        }
        return center
    }

    @Test func theWallToolDrawsAWall() {
        let model = harness.model()
        model.setTool(.addWall)
        let began = model.beginDrag(atPlanPoint: Fixture.point(2, 0.02), tolerance: tolerance)
        model.drag(toPlanPoint: Fixture.point(2.2, 1))
        model.drag(toPlanPoint: Fixture.point(2.01, 2.98))
        let draftEnd = model.interaction.preview?.draftWall?.end ?? .zero
        model.endDrag()

        #expect(began)
        #expect(Fixture.isClose(draftEnd, Fixture.point(2, 3)))
        #expect(harness.usedIDCount == 2)
        #expect(harness.engine.operations.count == 2)
        #expect(harness.committed.count == 1)
        #expect(model.selection == .wall(harness.newIDs[0]))
        #expect(model.tool == .select)
        #expect(model.state.plan.walls.count == 6)
    }

    @Test func aWallThatIsDrawnTooShortIsRefusedAtTheEnd() {
        let model = harness.model()
        model.setTool(.addWall)
        model.beginDrag(atPlanPoint: Fixture.point(2, 0), tolerance: tolerance)
        model.drag(toPlanPoint: Fixture.point(2, 0.01))
        #expect(model.interaction.preview?.refusal == nil)
        model.endDrag()

        #expect(model.errorMessage != nil)
        #expect(harness.engine.operations.isEmpty)
        #expect(harness.committed.isEmpty)
    }

    @Test func nothingIsDraggedOnEmptyFloorOrWithAnotherTool() {
        let model = harness.model()
        let onFloor = model.beginDrag(atPlanPoint: Fixture.point(2, 1.5), tolerance: tolerance)
        model.setTool(.delete)
        let withDelete = model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)

        #expect(!onFloor)
        #expect(!withDelete)
        #expect(!model.interaction.isGestureActive)
    }

    @Test func oneSpanPerDragCountsTheTicks() {
        let model = harness.model()
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: tolerance)
        for step in 1...7 {
            model.drag(toPlanPoint: Fixture.point(3, 0.1 * Double(step)))
        }
        model.endDrag()

        #expect(PerfVMSupport.spanCount(.planEditDrag, in: harness.monitor) == 1)
        #expect(PerfVMSupport.lastCount(.planEditDrag, in: harness.monitor) == 7)
        #expect(PerfVMSupport.spanCount(.planEditCommit, in: harness.monitor) == 1)
    }

    @Test(arguments: [(0.001, 0.03), (0.2, 0.1), (5.0, 0.3)])
    func theSnapThresholdIsHalfTheToleranceWithinLimits(tolerance: Double, expected: Double) {
        let settings = PlanEditPlacement.snapSettings(tolerance: tolerance)
        #expect(Fixture.isClose(settings.thresholdMeters, expected))
    }
}
