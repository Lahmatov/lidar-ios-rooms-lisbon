import Foundation
import Testing
@testable import ScanSpaceKit

/// Undo, redo, reset, callbacks and spans.
@MainActor
@Suite("PlanEditorViewModel history")
struct PlanEditorVMHistoryTests {
    private typealias Fixture = PlanEditorVMFixture

    private let harness = PlanEditorVMHarness()

    @Test func undoAndRedoRestoreThePlanAndTheLocks() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let scanned = model.state
        model.setValue("350", for: .wallLength)
        let shortened = model.state
        model.setLock(true)
        let locked = model.state

        model.undo()
        #expect(model.state == shortened)
        #expect(model.properties?.isLocked == false)
        #expect(model.canRedo)
        model.undo()
        #expect(model.state == scanned)
        #expect(!model.canUndo)
        #expect(!model.isChangedFromScan)
        #expect(model.current.edit == nil)
        #expect(model.changes == PlanChangeSet.none)
        model.redo()
        model.redo()
        #expect(model.state == locked)
        #expect(!model.canRedo)
        #expect(model.isChangedFromScan)

        // Two edits, two undos, two redos.
        #expect(harness.committed.count == 6)
        #expect(harness.committed.last?.editState == locked)
        #expect(harness.committed[3].plan == Fixture.plan())
        // Undo never asks the engine.
        #expect(harness.engine.operations.count == 2)
    }

    @Test func aNewEditClearsRedo() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.undo()
        model.setValue("360", for: .wallLength)
        #expect(!model.canRedo)
        #expect(model.canUndo)
    }

    @Test func undoOfAnAddedDoorClearsItsSelection() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.addFeatureToSelectedWall(.door)
        #expect(model.selection == .feature(PlanFeatureRef(kind: .door, id: harness.newIDs[0])))
        model.undo()
        #expect(model.selection == nil)
        #expect(model.properties == nil)
    }

    @Test func undoStepsAreLimited() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        for step in 1...(PlanEditorViewModel.undoLimit + 5) {
            model.setValue("\(300 + step)", for: .wallLength)
        }
        var undone = 0
        while model.canUndo {
            model.undo()
            undone += 1
        }
        #expect(undone == PlanEditorViewModel.undoLimit)
    }

    @Test func undoWithoutAnEditDoesNothing() {
        let model = harness.model()
        model.undo()
        model.redo()
        #expect(harness.committed.isEmpty)
        #expect(!model.hasUnsavedChanges)
    }

    @Test func finishChangesArriveBeforeThePlanAndAreNotReplayed() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        let change = PlanEditFinishChange.roomSplit(roomID: Fixture.room, newRoomID: Fixture.id(2))
        harness.engine.setScript { _, state in
            var edited = state
            edited.plan.walls[0].height = 2.7
            return .success(PlanEditOutcome(before: state.plan, after: edited, finishChanges: [change]))
        }
        model.addPartitionFromSelectedWall()

        #expect(harness.events == ["finishes", "plan"])
        #expect(harness.finishChanges == [change])
        #expect(model.statusMessage == "Wall added. Living room is now two rooms.")

        model.undo()
        model.redo()
        #expect(harness.events == ["finishes", "plan", "plan", "plan"])
        #expect(harness.finishChanges == [change])
    }

    // MARK: Reset

    @Test func resetAsksFirstAndCanBeUndone() async {
        let model = harness.model(current: harness.storedEdit())
        #expect(model.isChangedFromScan)
        model.requestReset()
        #expect(model.pendingConfirmation == .resetToScan)
        #expect(model.state.plan == Fixture.editedPlan())

        model.confirmPending()
        #expect(model.state == PlanEditState(plan: Fixture.plan()))
        #expect(!model.isChangedFromScan)
        #expect(harness.committed.last?.edit == nil)
        model.flush()
        await model.waitForPendingWrites()
        #expect(harness.stored == nil)
        #expect(harness.edits.removeCount == 1)

        model.undo()
        #expect(model.state.plan == Fixture.editedPlan())
        await harness.finish(model)
        #expect(harness.stored?.plan == Fixture.editedPlan())
        #expect(harness.edits.saveCount == 1)
    }

    @Test func cancelledResetKeepsTheEdits() {
        let model = harness.model(current: harness.storedEdit())
        model.requestReset()
        model.cancelPending()
        #expect(model.pendingConfirmation == nil)
        #expect(model.state.plan == Fixture.editedPlan())
        #expect(harness.committed.isEmpty)
    }

    @Test func thereIsNothingToResetWithoutAnEdit() {
        let model = harness.model()
        model.requestReset()
        #expect(model.pendingConfirmation == nil)
        #expect(model.statusMessage != nil)
        model.dismissStatus()
        #expect(model.statusMessage == nil)
    }

    @Test func theNoticeAboutAChangedScanGoesAwayWithTheNextEdit() {
        var current = harness.storedEdit()
        current.notice = .scanChangedSinceEdit
        let model = harness.model(current: current)
        #expect(model.phase == .ready)
        #expect(model.notice == .scanChangedSinceEdit)

        model.select(.wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        #expect(model.notice == nil)
        #expect(harness.committed.last?.notice == nil)
    }

    @Test func oneCommitIsOneSpan() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        #expect(PerfVMSupport.spanCount(.planEditCommit, in: harness.monitor) == 1)
        await harness.finish(model)
        #expect(PerfVMSupport.spanCount(.planEditSave, in: harness.monitor) == 1)
    }
}
