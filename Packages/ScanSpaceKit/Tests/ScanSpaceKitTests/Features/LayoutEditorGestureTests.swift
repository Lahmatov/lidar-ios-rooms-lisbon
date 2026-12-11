import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutEditorViewModel live gestures")
struct LayoutEditorGestureTests {
    typealias Support = LayoutUITestSupport

    let env = UndoEditorEnvironment()
    var sofa: FurnitureItem { env.sofa }
    var table: FurnitureItem { env.table }
    let sofaID = RoomTestIDs.id(1)
    let tableID = RoomTestIDs.id(2)
    /// 100 points per metre, plan origin at the view origin.
    let transform = PlanLayout.ViewTransform(scale: 100, offset: .zero)

    /// The sofa at (2, 1.5) in the studio and the table at (5.5, 1.5) in the bedroom.
    func undoTwoItemLayout() -> FurnitureLayout {
        FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 5.5, z: 1.5)),
        ])
    }

    // MARK: Live pose

    @Test func dragWritesOnlyTheInteractionUntilItEnds() async {
        let layout = undoTwoItemLayout()
        let editor = await env.undoLoadedEditor(layouts: [layout])
        let resolution = editor.resolution
        let prices = editor.priceSummary
        let solids = editor.solids
        let overlay = editor.overlayPlacements

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        #expect(editor.interaction.isActive)
        editor.drag(byViewTranslation: CGSize(width: 30, height: 0), transform: transform)
        editor.drag(byViewTranslation: CGSize(width: 50, height: 0), transform: transform)

        #expect(editor.layout == layout)
        #expect(editor.resolution == resolution)
        #expect(editor.priceSummary == prices)
        #expect(editor.solids == solids)
        #expect(editor.overlayPlacements == overlay)
        #expect(editor.interaction.livePose.map { Support.isClose($0.position, PlanPoint(x: 2.5, z: 1.5)) } == true)
        #expect(editor.displayedPlacement(id: sofaID).map { Support.isClose($0.position, PlanPoint(x: 2.5, z: 1.5)) } == true)
        #expect(editor.displayedPlacement(id: tableID)?.position == PlanPoint(x: 5.5, z: 1.5))
        #expect(editor.liveResolvedPlacement?.item == sofa)
        #expect(editor.liveResolvedPlacement.map { Support.isClose($0.placement.position, PlanPoint(x: 2.5, z: 1.5)) } == true)
        #expect(env.undoSaveCount == 0)
        #expect(!editor.canUndo)

        editor.endDrag()
        await editor.waitForPendingWrites()

        #expect(!editor.interaction.isActive)
        #expect(editor.interaction.feedback == LayoutDragFeedback.empty)
        #expect(editor.liveResolvedPlacement == nil)
        #expect(env.undoSaveCount == 1)
        #expect(editor.canUndo)
        #expect(env.undoStoredLayout("A")?.placement(id: sofaID).map { Support.isClose($0.position, PlanPoint(x: 2.5, z: 1.5)) } == true)
    }

    @Test func aGestureIsOneSaveAndOneUndoStep() async {
        let layout = undoTwoItemLayout()
        let editor = await env.undoLoadedEditor(layouts: [layout])

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        for step in 1...20 {
            editor.drag(byViewTranslation: CGSize(width: Double(step), height: Double(step) / 2), transform: transform)
        }
        editor.endDrag()
        await editor.waitForPendingWrites()
        #expect(env.undoSaveCount == 1)

        editor.undo()
        await editor.waitForPendingWrites()
        #expect(editor.layout == layout)
        #expect(!editor.canUndo, "The whole drag was one step")
        #expect(editor.canRedo)
        #expect(env.undoStoredLayout("A") == layout)
    }

    @Test func rotationWritesOnlyTheInteractionUntilItEnds() async {
        let layout = undoTwoItemLayout()
        let editor = await env.undoLoadedEditor(layouts: [layout])
        editor.select(placementID: sofaID)
        editor.snap = .fine

        #expect(editor.beginRotation())
        editor.rotation(byDegrees: 40)
        #expect(editor.layout == layout)
        #expect(editor.interaction.livePose?.rotationDegrees == 45)
        #expect(editor.displayedPlacement(id: sofaID)?.rotationDegrees == 45)
        #expect(env.undoSaveCount == 0)

        editor.endRotation()
        await editor.waitForPendingWrites()
        #expect(editor.selectedPlacement?.rotationDegrees == 45)
        #expect(env.undoSaveCount == 1)
        #expect(!editor.interaction.isActive)

        editor.undo()
        #expect(editor.selectedPlacement?.rotationDegrees == 0)
    }

    @Test func cancelLeavesTheLayoutAndWritesNothing() async {
        let layout = undoTwoItemLayout()
        let editor = await env.undoLoadedEditor(layouts: [layout])

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        editor.drag(byViewTranslation: CGSize(width: 80, height: 40), transform: transform)
        editor.cancelGesture()
        editor.endDrag()
        await editor.waitForPendingWrites()

        #expect(editor.layout == layout)
        #expect(!editor.interaction.isActive)
        #expect(editor.interaction.feedback == LayoutDragFeedback.empty)
        #expect(env.undoSaveCount == 0)
        #expect(!editor.canUndo)
    }

    @Test func aGestureEndsWhenItsPlacementDisappears() async {
        let editor = await env.undoLoadedEditor(layouts: [undoTwoItemLayout()])
        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        editor.drag(byViewTranslation: CGSize(width: 30, height: 0), transform: transform)

        editor.removePlacement(id: sofaID)

        #expect(!editor.isDragging)
        #expect(!editor.interaction.isActive)
        editor.endDrag()
        await editor.waitForPendingWrites()
        #expect(env.undoSaveCount == 1, "Only the removal was saved")
        #expect(editor.layout?.placements.map(\.id) == [tableID])
    }

    // MARK: Feedback

    @Test func dragSnapsToAWallAndCommitsTheSnappedPosition() async {
        let editor = await env.undoLoadedEditor(layouts: [undoTwoItemLayout()])
        editor.snapSettings = .default

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        // The sofa (90 cm deep) ends 6 cm from the studio's north wall.
        editor.drag(byViewTranslation: CGSize(width: 0, height: -99), transform: transform)

        let pose = editor.interaction.livePose
        #expect(pose.map { Support.isClose($0.position, PlanPoint(x: 2, z: 0.45), tolerance: 1e-6) } == true)
        #expect(editor.interaction.feedback.guides.map(\.kind) == [.wall])
        let dimensions = editor.interaction.feedback.dimensions
        #expect(dimensions.count == 4)
        #expect(dimensions.map(\.distanceMeters).min().map { Support.isClose($0, 0, tolerance: 1e-6) } == true)

        editor.endDrag()
        await editor.waitForPendingWrites()
        let stored = env.undoStoredLayout("A")?.placement(id: sofaID)
        #expect(stored.map { Support.isClose($0.position, PlanPoint(x: 2, z: 0.45), tolerance: 1e-6) } == true)
    }

    @Test func dimensionsFollowTheSetting() async {
        let editor = await env.undoLoadedEditor(layouts: [undoTwoItemLayout()])
        editor.snapSettings = LayoutSnapSettings(snapsToWalls: false, snapsToItems: false, showsDimensions: true)
        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        editor.drag(byViewTranslation: CGSize(width: 10, height: 0), transform: transform)
        // Sofa x 1.1…3.1, z 1.05…1.95 in the 4 × 3 m studio.
        let distances = editor.interaction.feedback.dimensions.map(\.distanceMeters)
        let expected: [Double] = [1.05, 0.9, 1.05, 1.1]
        #expect(distances.count == 4)
        #expect(zip(distances, expected).allSatisfy { Support.isClose($0, $1, tolerance: 1e-6) })
        editor.cancelGesture()

        editor.snapSettings = .off
        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        editor.drag(byViewTranslation: CGSize(width: 10, height: 0), transform: transform)
        #expect(editor.interaction.feedback.dimensions.isEmpty)
        #expect(editor.interaction.feedback.guides.isEmpty)
    }

    @Test func overlappingItemsAreReportedWhileDragging() async {
        let layout = FurnitureLayout(name: "A", placements: [
            Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)),
            Support.placement(2, item: table, at: PlanPoint(x: 2, z: 0.5)),
        ])
        let editor = await env.undoLoadedEditor(layouts: [layout])

        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 0.4)))
        #expect(editor.selectedPlacementID == tableID)
        editor.drag(byViewTranslation: CGSize(width: 0, height: 50), transform: transform)
        #expect(editor.interaction.feedback.collidingPlacementIDs == [sofaID, tableID])

        editor.drag(byViewTranslation: .zero, transform: transform)
        #expect(editor.interaction.feedback.collidingPlacementIDs.isEmpty)

        editor.validatorSettings = LayoutValidatorSettings(enabledChecks: [])
        editor.cancelGesture()
        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 0.4)))
        editor.drag(byViewTranslation: CGSize(width: 0, height: 50), transform: transform)
        #expect(editor.interaction.feedback.collidingPlacementIDs.isEmpty, "The overlap check is switched off")
    }

    @Test func nudgingNeverSnaps() async {
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 0.52))])
        let editor = await env.undoLoadedEditor(layouts: [layout])
        editor.snapSettings = .default
        editor.select(placementID: sofaID)

        editor.nudgeSelected(dx: 0, dz: -0.01)

        #expect(editor.selectedPlacement.map { Support.isClose($0.position, PlanPoint(x: 2, z: 0.51)) } == true)
    }

    // MARK: Locked items

    @Test func aLockedItemCannotBeMovedTurnedOrRemoved() async {
        var locked = Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5))
        locked.isLocked = true
        let layout = FurnitureLayout(name: "A", placements: [locked])
        let editor = await env.undoLoadedEditor(layouts: [layout])

        #expect(!editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        #expect(editor.selectedPlacementID == sofaID, "A locked item can still be selected")
        #expect(!editor.interaction.isActive)
        #expect(editor.isSelectedLocked)
        #expect(!editor.canTransformSelected)
        #expect(!editor.beginRotation())

        editor.rotateSelected(byDegrees: 90)
        editor.setRotation(degrees: 45)
        editor.nudgeSelected(dx: 0.1, dz: 0)
        editor.deleteSelected()
        editor.removePlacement(id: sofaID)
        await editor.waitForPendingWrites()

        #expect(editor.layout == layout)
        #expect(env.undoSaveCount == 0)
        #expect(!editor.canUndo)

        editor.toggleLockSelected()
        #expect(!editor.isSelectedLocked)
        #expect(editor.canTransformSelected)
        #expect(editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5)))
        editor.cancelGesture()
    }

    @Test func removingMissingPlacementsAlsoRemovesLockedOnes() async {
        let gone = FurnitureTestSupport.item(name: "Gone")
        var lockedGhost = Support.placement(3, item: gone, at: PlanPoint(x: 1, z: 1))
        lockedGhost.isLocked = true
        let layout = FurnitureLayout(name: "A", placements: [Support.placement(1, item: sofa, at: PlanPoint(x: 2, z: 1.5)), lockedGhost])
        let editor = await env.undoLoadedEditor(layouts: [layout])

        editor.removePlacement(id: RoomTestIDs.id(3))
        #expect(editor.layout?.placements.count == 2, "A locked placement is not removed one by one")

        editor.removeMissingPlacements()
        await editor.waitForPendingWrites()
        #expect(editor.layout?.placements.map(\.id) == [sofaID])
        #expect(env.undoStoredLayout("A")?.placements.map(\.id) == [sofaID])
    }
}
