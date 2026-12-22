import Foundation
import Observation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Set by an observation `onChange` (which may run on any thread).
final class UndoChangeFlag: Sendable {
    private let state = Mutex(false)

    var isSet: Bool { state.withLock { $0 } }

    func set() { state.withLock { $0 = true } }
}

@MainActor
@Suite("LayoutEditorViewModel undo, lock, duplicate and validation")
struct LayoutEditorEditingTests {
    typealias Support = LayoutUITestSupport

    let env = UndoEditorEnvironment()
    var sofa: FurnitureItem { env.sofa }
    var table: FurnitureItem { env.table }
    let sofaID = RoomTestIDs.id(1)

    func undoSofaX(_ editor: LayoutEditorViewModel) -> Double? {
        env.undoSofaPosition(editor)?.x
    }

    func undoIsAt(_ editor: LayoutEditorViewModel, x: Double) -> Bool {
        undoSofaX(editor).map { Support.isClose($0, x) } ?? false
    }

    // MARK: Undo and redo

    @Test func undoAndRedoRestoreAndSaveEachStep() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        #expect(!editor.canUndo && !editor.canRedo)

        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        #expect(undoIsAt(editor, x: 2.2))
        #expect(editor.canUndo)

        editor.undo()
        #expect(undoIsAt(editor, x: 2.1))
        #expect(editor.canUndo && editor.canRedo)
        editor.undo()
        #expect(undoIsAt(editor, x: 2.0))
        #expect(!editor.canUndo)
        editor.undo()
        #expect(undoIsAt(editor, x: 2.0), "Nothing left to undo")
        #expect(editor.selectedPlacementID == sofaID, "The selection survives undo")

        await editor.waitForPendingWrites()
        #expect(env.undoStoredLayout("A") == env.undoSofaLayout())

        editor.redo()
        editor.redo()
        #expect(undoIsAt(editor, x: 2.2))
        #expect(!editor.canRedo)
        await editor.waitForPendingWrites()
        #expect(env.undoSaveCount == 6)
        #expect(env.undoStoredLayout("A") == editor.layout)
    }

    @Test func aNewEditClearsRedo() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.undo()
        #expect(editor.canRedo)

        editor.nudgeSelected(dx: 0, dz: 0.1)

        #expect(!editor.canRedo)
        editor.redo()
        #expect(undoIsAt(editor, x: 2.0))
    }

    @Test func atMostFiftyStepsAreKept() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        for _ in 0..<(LayoutEditorViewModel.undoLimit + 5) {
            editor.nudgeSelected(dx: 0.01, dz: 0)
        }

        var undone = 0
        while editor.canUndo, undone <= LayoutEditorViewModel.undoLimit {
            editor.undo()
            undone += 1
        }

        #expect(undone == LayoutEditorViewModel.undoLimit)
        #expect(undoIsAt(editor, x: 2.05), "The five oldest steps were dropped")
        await editor.waitForPendingWrites()
    }

    @Test func undoOfAnAddRemovesTheItemAndItsSelection() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        #expect(await editor.add(table))
        #expect(editor.layout?.placements.count == 2)

        editor.undo()

        #expect(editor.layout?.placements.map(\.id) == [sofaID])
        #expect(editor.selectedPlacementID == nil)
        editor.redo()
        #expect(editor.layout?.placements.count == 2)
        await editor.waitForPendingWrites()
    }

    @Test func removalsCanBeUndone() async {
        let gone = FurnitureTestSupport.item(name: "Gone")
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(3, item: gone, at: PlanPoint(x: 1, z: 1)),
        ])
        let editor = await env.undoLoadedEditor(layouts: [layout])

        editor.removeMissingPlacements()
        editor.removePlacement(id: sofaID)
        #expect(editor.layout?.placements.isEmpty == true)

        editor.undo()
        #expect(editor.layout?.placements.map(\.id) == [sofaID])
        editor.undo()
        #expect(editor.layout == layout)
        await editor.waitForPendingWrites()
        #expect(env.undoStoredLayout("A") == layout)
    }

    @Test func undoInDraftModeStaysInMemory() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        #expect(editor.canUndo)

        editor.loadDraft([Support.placement(20, item: table, at: PlanPoint(x: 5, z: 1))])
        #expect(!editor.canUndo, "Loading a draft starts a new history")
        editor.select(placementID: RoomTestIDs.id(20))
        editor.nudgeSelected(dx: 0.5, dz: 0)
        #expect(editor.canUndo)
        await editor.waitForPendingWrites()
        let savesBefore = env.undoSaveCount

        editor.undo()
        #expect(editor.layout?.placement(id: RoomTestIDs.id(20))?.position == PlanPoint(x: 5, z: 1))
        editor.redo()
        #expect(editor.layout?.placement(id: RoomTestIDs.id(20)).map { Support.isClose($0.position.x, 5.5) } == true)
        await editor.waitForPendingWrites()
        #expect(env.undoSaveCount == savesBefore, "Draft edits, undo and redo are not saved")
        #expect(editor.hasUnsavedDraft)
        #expect(editor.pendingSaveCount == 0)

        editor.discardDraft()
        #expect(!editor.canUndo && !editor.canRedo)
    }

    @Test func openingAnotherLayoutClearsTheHistoryButRenamingKeepsIt() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout(name: "A"), env.undoSofaLayout(name: "B")])
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)

        #expect(await editor.renameCurrentLayout(to: "Renamed"))
        #expect(editor.canUndo, "A rename keeps the history")
        editor.undo()
        await editor.waitForPendingWrites()
        #expect(editor.layout?.name == "Renamed")
        #expect(env.undoStoredLayout("Renamed")?.placements.first.map { Support.isClose($0.position.x, 2.0) } == true)
        #expect(env.undoStoredLayout("A") == nil, "Undo never writes the old name again")
        #expect(editor.canRedo)

        #expect(await editor.selectLayout(named: "B"))
        #expect(!editor.canUndo && !editor.canRedo)

        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        #expect(await editor.createLayout(named: "C"))
        #expect(!editor.canUndo)
    }

    @Test func undoIsIgnoredDuringAGesture() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2.1, z: 1.5)))
        editor.undo()
        #expect(undoIsAt(editor, x: 2.1))
        #expect(editor.isDragging)
        editor.cancelGesture()

        editor.undo()
        #expect(undoIsAt(editor, x: 2.0))
        await editor.waitForPendingWrites()
    }

    @Test func historyFlagsAreWrittenOnlyWhenTheyChange() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        #expect(editor.canUndo)

        let flag = UndoChangeFlag()
        withObservationTracking {
            _ = editor.canUndo
            _ = editor.canRedo
        } onChange: {
            flag.set()
        }
        editor.nudgeSelected(dx: 0.1, dz: 0)
        #expect(!flag.isSet, "canUndo stayed true and canRedo false")

        editor.undo()
        #expect(flag.isSet, "canRedo became true")
        await editor.waitForPendingWrites()
    }

    // MARK: Duplicate and lock

    @Test func duplicatePlacesAnUnlockedCopyNextToTheOriginal() async {
        var locked = Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))
        locked.isLocked = true
        let editor = await env.undoLoadedEditor(layouts: [FurnitureLayout(name: "A", placements: [locked])])
        #expect(editor.duplicateSelected() == nil, "Nothing selected")
        editor.select(placementID: sofaID)

        let copyID = editor.duplicateSelected()

        #expect(copyID != nil)
        #expect(editor.selectedPlacementID == copyID)
        let copy = copyID.flatMap { editor.layout?.placement(id: $0) }
        let offset = LayoutEditorViewModel.duplicateOffsetMeters
        #expect(copy.map { Support.isClose($0.position, PlanPoint(x: 2 + offset, z: 1.5 + offset)) } == true)
        #expect(copy?.itemID == sofa.id)
        #expect(copy?.isLocked == false)
        #expect(copy?.roomID == RoomTestIDs.room)
        #expect(editor.layout?.placement(id: sofaID)?.isLocked == true)
        await editor.waitForPendingWrites()
        #expect(env.undoStoredLayout("A")?.placements.count == 2)

        editor.undo()
        #expect(editor.layout?.placements.map(\.id) == [sofaID])
        #expect(editor.selectedPlacementID == nil)
        await editor.waitForPendingWrites()
    }

    @Test func aDuplicateStaysWithinThePlan() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout(at: PlanPoint(x: 6.9, z: 2.9))])
        editor.select(placementID: sofaID)

        let copyID = editor.duplicateSelected()

        let copy = copyID.flatMap { editor.layout?.placement(id: $0) }
        #expect(copy.map { Support.isClose($0.position, PlanPoint(x: 7, z: 3)) } == true)
        await editor.waitForPendingWrites()
    }

    @Test func lockingIsSavedListedAndUndoable() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()])
        editor.select(placementID: sofaID)

        editor.toggleLockSelected()
        await editor.waitForPendingWrites()

        #expect(editor.isSelectedLocked)
        #expect(!editor.canTransformSelected)
        #expect(env.undoStoredLayout("A")?.placements.first?.isLocked == true)
        #expect(editor.placedItemRows.first?.detail.hasSuffix("· Locked") == true)
        #expect(editor.accessibilityDescription(forPlacement: sofaID).hasSuffix(", locked"))

        editor.undo()
        #expect(!editor.isSelectedLocked)
        #expect(editor.placedItemRows.first?.detail.contains("Locked") == false)
        await editor.waitForPendingWrites()
    }

    // MARK: Save coalescing

    @Test func quickButtonPressesAreWrittenOnce() async {
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()], saveCoalescingWindow: .milliseconds(400))
        editor.select(placementID: sofaID)

        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.rotateSelected(byDegrees: 15)
        #expect(editor.isSaving)
        #expect(env.undoSaveCount == 0)

        await editor.waitForPendingWrites()

        #expect(!editor.isSaving)
        #expect(env.undoSaveCount == 1)
        #expect(env.undoStoredLayout("A") == editor.layout)
        #expect(undoIsAt(editor, x: 2.2))
        var steps = 0
        while editor.canUndo, steps < 10 {
            editor.undo()
            steps += 1
        }
        #expect(steps == 3, "Every press is its own undo step")
        await editor.waitForPendingWrites()
    }

    @Test func aPendingCoalescedSaveIsWrittenBeforeOtherWrites() async {
        let editor = await env.undoLoadedEditor(
            layouts: [env.undoSofaLayout(name: "A"), env.undoSofaLayout(name: "B")],
            saveCoalescingWindow: .milliseconds(400)
        )
        editor.select(placementID: sofaID)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.toggleLockSelected()
        editor.nudgeSelected(dx: 0.1, dz: 0)

        #expect(await editor.selectLayout(named: "B"))

        let storedA = env.undoStoredLayout("A")
        #expect(storedA?.placements.first?.isLocked == true)
        #expect(storedA?.placements.first.map { Support.isClose($0.position.x, 2.1) } == true, "The locked item did not move")
        #expect(env.undoSaveCount == 2)
    }

    // MARK: Validation

    @Test func validationRunsAfterLoadAndEveryEdit() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 5.5, z: 1.5)),
        ])
        let editor = await env.undoLoadedEditor(layouts: [layout])
        await editor.waitForValidation()
        #expect(editor.validationReport?.violations(of: .itemOverlap).isEmpty == true)

        editor.select(placementID: RoomTestIDs.id(2))
        editor.nudgeSelected(dx: -3, dz: 0)
        await editor.waitForValidation()

        let overlaps = editor.validationReport?.violations(of: .itemOverlap) ?? []
        #expect(overlaps.count == 1)
        #expect(Set(overlaps.first?.placementIDs ?? []) == [sofaID, RoomTestIDs.id(2)])
        #expect(editor.violatingPlacementIDs.isSuperset(of: [sofaID, RoomTestIDs.id(2)]))
        await editor.waitForPendingWrites()
    }

    @Test func noReportWithoutAnOpenLayout() async {
        let editor = await env.undoLoadedEditor()
        await editor.waitForValidation()
        #expect(editor.layout == nil)
        #expect(editor.validationReport == nil)
        #expect(editor.violatingPlacementIDs.isEmpty)
    }

    @Test func aChangeOfTheValidatorSettingsValidatesAgain() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 2.5, z: 1.5)),
        ])
        let editor = await env.undoLoadedEditor(layouts: [layout])
        await editor.waitForValidation()
        #expect(editor.validationReport?.violations(of: .itemOverlap).isEmpty == false)

        editor.validatorSettings = LayoutValidatorSettings(enabledChecks: [])
        await editor.waitForValidation()

        #expect(editor.validationReport?.isValid == true)
    }

    @Test func anOlderValidationNeverOverwritesANewerOne() async {
        let validator = UndoGatedValidator { input in
            input.placements.first.map { abs($0.placement.position.x - 2.1) < 1e-6 } ?? false
        }
        let editor = await env.undoLoadedEditor(layouts: [env.undoSofaLayout()], validator: validator)
        await editor.waitForValidation()
        #expect(editor.validationReport?.violations.first?.message == "x 200")
        editor.select(placementID: sofaID)

        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        let newestLanded = await undoEventually { editor.validationReport?.violations.first?.message == "x 220" }
        #expect(newestLanded)

        validator.release()
        await editor.waitForValidation()

        #expect(validator.gatedCallFinished)
        #expect(!validator.timedOut)
        #expect(editor.validationReport?.violations.first?.message == "x 220", "The stale result was dropped")
        await editor.waitForPendingWrites()
    }

    // MARK: Where new items appear

    @Test func addUsesTheSelectedItemsRoomAndAFreePlace() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 5.5, z: 1.5)),
        ])
        let editor = await env.undoLoadedEditor(layouts: [layout])
        editor.select(placementID: sofaID)

        #expect(await editor.add(table))

        let added = editor.selectedPlacement
        #expect(added?.id != sofaID)
        #expect(added?.roomID == RoomTestIDs.id(2))
        #expect(added?.position != PlanPoint(x: 5.5, z: 1.5))
        await editor.waitForPendingWrites()
    }

    @Test func aTiltedPlanTurnsNewItemsAndRotationStepsAlongItsWalls() async {
        let tilted = FloorPlanAxisAligner.rotated(
            .roomTestStudio(), byRadians: 37 * Double.pi / 180, about: .zero
        )
        let editor = await env.undoLoadedEditor(layouts: [FurnitureLayout(name: "A")], plan: tilted)

        #expect(await editor.add(sofa))
        let initial = editor.selectedPlacement?.rotationDegrees ?? .nan
        #expect(abs(initial - 323) < 1e-6)

        editor.rotateSelected(byDegrees: editor.rotationStepDegrees)
        let turned = editor.selectedPlacement?.rotationDegrees ?? .nan
        #expect(abs(turned - 338) < 1e-6)
        await editor.waitForPendingWrites()
    }
}
