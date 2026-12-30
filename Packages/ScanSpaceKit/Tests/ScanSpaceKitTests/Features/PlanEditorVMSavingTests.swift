import Foundation
import Testing
@testable import ScanSpaceKit

/// Debounced saves, failures, blocked files and reloading.
@MainActor
@Suite("PlanEditorViewModel saving")
struct PlanEditorVMSavingTests {
    private typealias Fixture = PlanEditorVMFixture

    private let harness = PlanEditorVMHarness()

    @Test func rapidEditsAreSavedOnceAfterTheDelay() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.setValue("360", for: .wallLength)
        model.setLock(true)
        // No write was started, so this returns at once.
        await model.waitForPendingWrites()
        #expect(harness.edits.saveCount == 0)
        #expect(model.hasUnsavedChanges)

        harness.gate.open()
        let saved = await PerfVMSupport.waitUntil { harness.edits.saveCount == 1 }
        await model.waitForPendingWrites()

        #expect(saved)
        #expect(harness.edits.saveCount == 1)
        #expect(harness.stored?.state == model.state)
        #expect(harness.stored?.scanFingerprint == PlanFingerprint.make(of: Fixture.plan()))
        #expect(!model.hasUnsavedChanges)
    }

    @Test func endEditingWritesAtOnceAndClearsTheMode() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.setTool(.addDoor)
        model.endEditing()
        await model.waitForPendingWrites()

        #expect(harness.edits.saveCount == 1)
        #expect(!model.isEditing)
        #expect(model.tool == .select)
        #expect(model.selection == nil)
        #expect(model.properties == nil)
        harness.gate.open()
    }

    @Test func endEditingEndsARunningDrag() async {
        let model = harness.model()
        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: 0.1)
        model.drag(toPlanPoint: Fixture.point(3, 0.5))
        model.endEditing()
        await model.waitForPendingWrites()

        #expect(!model.interaction.isGestureActive)
        #expect(harness.committed.count == 1)
        #expect(harness.stored?.plan.wall(id: Fixture.wall1)?.start == Fixture.point(0, 0.5))
        harness.gate.open()
    }

    @Test func aFailedSaveKeepsTheEditAndIsTriedAgain() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        harness.edits.setSaveError(.writeFailed("Disk full."))
        model.setValue("350", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()

        #expect(model.saveError == PlanEditError.writeFailed("Disk full.").errorDescription)
        #expect(model.hasUnsavedChanges)
        #expect(model.isChangedFromScan)
        #expect(harness.stored == nil)

        harness.edits.setSaveError(nil)
        await harness.finish(model)
        #expect(model.saveError == nil)
        #expect(harness.stored?.state == model.state)
        #expect(!model.hasUnsavedChanges)
    }

    @Test func aFileThatBecameUnreadableIsNeverReplaced() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        harness.edits.setUnreadable(.unsupportedSchemaVersion(9), inScanFolder: harness.folder)
        model.setValue("350", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()
        model.undo()
        await harness.finish(model)

        #expect(harness.edits.saveCount == 0)
        #expect(harness.edits.removeCount == 0)
        #expect(!harness.edits.wasSetAside(inScanFolder: harness.folder))
        #expect(model.saveError != nil)
    }

    @Test func aPlanEqualToTheScanRemovesTheFile() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()
        #expect(harness.stored != nil)

        model.undo()
        await harness.finish(model)
        #expect(harness.stored == nil)
        #expect(harness.edits.removeCount == 1)
    }

    @Test func theFileListIsSyncedWhenTheFileAppearsAndWhenItGoes() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()
        model.setValue("360", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()
        #expect(harness.edits.saveCount == 2)
        #expect(harness.scanStore.snapshot.syncCalls.count == 1)
        #expect(harness.scans.count == 1)
        #expect(model.scan.files.contains(RoomScanLayout.planEditFileName))

        harness.scanStore.update { $0.filesOnDisk = ["floorplan.json"] }
        model.requestReset()
        model.confirmPending()
        await harness.finish(model)
        #expect(harness.scanStore.snapshot.syncCalls.count == 2)
        #expect(harness.scans.last?.files == ["floorplan.json"])
    }

    // MARK: An edit during a save

    /// A model whose first save waits for `release()`, with wall 1 selected.
    private func modelWithAGatedSave() -> (model: PlanEditorViewModel, store: PlanEditorVMGatedStore) {
        let store = PlanEditorVMGatedStore(wrapping: harness.edits)
        let model = harness.model(planEditStore: store)
        model.select(.wall(Fixture.wall1))
        return (model, store)
    }

    @Test func anEditMadeDuringASaveIsWrittenAfterThatSave() async {
        let (model, store) = modelWithAGatedSave()
        model.setValue("350", for: .wallLength)
        model.flush()
        let started = await PerfVMSupport.waitUntil { store.hasStartedSaving }
        model.setValue("360", for: .wallLength)
        model.flush()
        store.release()
        await model.waitForPendingWrites()

        #expect(started)
        #expect(!store.firstSaveTimedOut)
        // The older plan never lands last, and the newer one is not skipped.
        #expect(harness.edits.saveCount == 2)
        #expect(harness.stored?.state == model.state)
        #expect(!model.hasUnsavedChanges)
        harness.gate.open()
    }

    @Test func anEditMadeDuringASaveStaysUnsavedUntilItsOwnSave() async {
        let (model, store) = modelWithAGatedSave()
        model.setValue("350", for: .wallLength)
        model.flush()
        let started = await PerfVMSupport.waitUntil { store.hasStartedSaving }
        model.setValue("360", for: .wallLength)
        store.release()
        await model.waitForPendingWrites()

        #expect(started)
        #expect(!store.firstSaveTimedOut)
        // The finished write was the first edit's: the second one still has to be saved.
        #expect(harness.edits.saveCount == 1)
        #expect(harness.stored != nil)
        #expect(harness.stored?.state != model.state)
        #expect(model.hasUnsavedChanges)

        await harness.finish(model)
        #expect(harness.edits.saveCount == 2)
        #expect(harness.stored?.state == model.state)
        #expect(!model.hasUnsavedChanges)
    }

    @Test func flushWithoutAnEditWritesNothing() async {
        let model = harness.model(current: harness.storedEdit())
        await harness.finish(model)
        #expect(harness.edits.saveCount == 0)
        #expect(harness.edits.removeCount == 0)
    }

    // MARK: Blocked

    private func blockedModel(_ notice: PlanEditNotice = .editUnreadable("Damaged.")) -> PlanEditorViewModel {
        harness.edits.setUnreadable(.unreadable("Damaged."), inScanFolder: harness.folder)
        return harness.model(current: CurrentFloorPlan(scanned: Fixture.plan(), notice: notice))
    }

    @Test func nothingIsEditedOrWrittenWhileBlocked() async {
        let model = blockedModel()
        #expect(model.phase == .blocked(.editUnreadable("Damaged.")))
        #expect(!model.canEdit)
        #expect(!model.isEditing)

        model.select(.wall(Fixture.wall1))
        model.setTool(.delete)
        let tapped = model.tap(atPlanPoint: Fixture.point(3, 0), tolerance: 0.1)
        let dragged = model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: 0.1)
        let typed = model.setValue("350", for: .wallLength)
        model.requestReset()
        await harness.finish(model)

        #expect(!tapped)
        #expect(!dragged)
        #expect(!typed)
        #expect(model.selection == nil)
        #expect(model.tool == .select)
        #expect(model.pendingConfirmation == nil)
        #expect(harness.engine.operations.isEmpty)
        #expect(harness.edits.saveCount == 0)
        #expect(!harness.edits.wasSetAside(inScanFolder: harness.folder))
    }

    @Test func settingTheFileAsideStartsAgainFromTheScan() async {
        let model = blockedModel()
        model.requestSetAside()
        #expect(model.pendingConfirmation == .setAsideUnreadableEdit)
        #expect(!harness.edits.wasSetAside(inScanFolder: harness.folder))

        model.confirmPending()
        await model.waitForPendingWrites()
        #expect(harness.edits.wasSetAside(inScanFolder: harness.folder))
        #expect(model.phase == .ready)
        #expect(model.notice == nil)
        #expect(model.state == PlanEditState(plan: Fixture.plan()))
        #expect(harness.committed == [CurrentFloorPlan(scanned: Fixture.plan())])
        #expect(harness.scanStore.snapshot.syncCalls.count == 1)

        model.beginEditing()
        model.select(.wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        await harness.finish(model)
        #expect(harness.edits.saveCount == 1)
    }

    @Test func aFailedSetAsideStaysBlocked() async {
        let model = blockedModel()
        harness.edits.setSaveError(.writeFailed("Disk full."))
        model.requestSetAside()
        model.confirmPending()
        await model.waitForPendingWrites()

        #expect(!model.canEdit)
        #expect(model.saveError != nil)
        #expect(harness.committed.isEmpty)
    }

    @Test func aFileThatIsOnlyUnavailableCannotBeSetAside() {
        let model = blockedModel(.editTemporarilyUnavailable("Busy."))
        model.requestSetAside()
        #expect(model.pendingConfirmation == nil)
    }

    // MARK: Reloading

    @Test func aReloadIsAdoptedWithoutUnsavedEdits() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        model.flush()
        await model.waitForPendingWrites()

        model.currentDidReload(harness.storedEdit())
        #expect(model.state.plan == Fixture.editedPlan())
        #expect(!model.canUndo)
        #expect(model.isChangedFromScan)
        #expect(model.selection == .wall(Fixture.wall1))
        #expect(model.properties?.rows.map(\.text) == ["400.0", "260.0", "10.0"])
        // Only the edit was reported, not the reload.
        #expect(harness.committed.count == 1)
        harness.gate.open()
    }

    @Test func readingTheOwnSaveBackKeepsTheHistory() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        await harness.finish(model)
        model.currentDidReload(CurrentFloorPlan(scanned: Fixture.plan(), edit: harness.stored))
        #expect(model.canUndo)
    }

    @Test func unsavedEditsAndARunningDragWinOverAReload() async {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.setValue("350", for: .wallLength)
        let edited = model.state
        model.currentDidReload(harness.storedEdit())
        #expect(model.state == edited)
        await harness.finish(model)

        model.beginDrag(atPlanPoint: Fixture.point(3, 0), tolerance: 0.1)
        model.currentDidReload(CurrentFloorPlan(scanned: Fixture.plan()))
        #expect(model.state == edited)
        model.cancelDrag()
    }

    @Test func aReloadWithAnUnreadableFileEndsTheEditMode() {
        let model = harness.model(selecting: .wall(Fixture.wall1))
        model.currentDidReload(CurrentFloorPlan(scanned: Fixture.plan(), notice: .editFromNewerVersion(2)))
        #expect(model.phase == .blocked(.editFromNewerVersion(2)))
        #expect(!model.isEditing)
        #expect(model.selection == nil)
    }
}
