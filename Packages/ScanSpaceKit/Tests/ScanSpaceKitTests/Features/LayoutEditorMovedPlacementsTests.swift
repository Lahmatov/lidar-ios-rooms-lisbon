import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("LayoutEditorViewModel apply moved placements")
struct LayoutEditorMovedPlacementsTests {
    // Two rooms: "Studio" 0...4 x 0...3 and "Bedroom" 4...7 x 0...3.
    let env = UndoEditorEnvironment()

    /// Sofa (id 1) in the studio, table (id 2) in the bedroom.
    func storedLayout(sofaLocked: Bool = false) -> FurnitureLayout {
        var sofa = LayoutUITestSupport.placement(1, item: env.sofa, at: PlanPoint(x: 2, z: 1.5))
        sofa.isLocked = sofaLocked
        let table = LayoutUITestSupport.placement(2, item: env.table, at: PlanPoint(x: 5, z: 1.5))
        return FurnitureLayout(name: "A", placements: [sofa, table])
    }

    func pose(_ number: UInt8, _ x: Double, _ z: Double, degrees: Double = 0) -> LivePlacementPose {
        LivePlacementPose(
            placementID: RoomTestIDs.id(number), position: PlanPoint(x: x, z: z), rotationDegrees: degrees
        )
    }

    @Test func twoMovesAreOneUndoStepAndOneSave() async throws {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])
        let before = editor.layout
        let savesBefore = env.undoSaveCount

        let count = editor.applyMovedPlacements([pose(1, 5, 1, degrees: 90), pose(2, 1, 2, degrees: 450)])
        await editor.waitForPendingWrites()

        let sofa = try #require(editor.layout?.placement(id: RoomTestIDs.id(1)))
        let table = try #require(editor.layout?.placement(id: RoomTestIDs.id(2)))
        #expect(count == 2)
        #expect(sofa.position == PlanPoint(x: 5, z: 1))
        #expect(sofa.roomID == RoomTestIDs.id(2))
        #expect(table.position == PlanPoint(x: 1, z: 2))
        #expect(table.roomID == RoomTestIDs.room)
        let wrapped: Double = 90
        #expect(sofa.rotationDegrees == wrapped)
        #expect(table.rotationDegrees == wrapped)
        #expect(env.undoSaveCount == savesBefore + 1)
        #expect(env.undoStoredLayout("A") == editor.layout)

        editor.undo()
        await editor.waitForPendingWrites()

        #expect(editor.layout == before)
        #expect(!editor.canUndo)
    }

    @Test func lockedUnknownNonFiniteAndUnchangedPosesAreSkipped() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout(sofaLocked: true)])
        let before = editor.layout
        let savesBefore = env.undoSaveCount

        let count = editor.applyMovedPlacements([
            pose(1, 1, 1),
            pose(9, 1, 1),
            pose(2, Double.nan, 1),
            pose(2, 1, Double.infinity),
            pose(2, 1, 1, degrees: Double.nan),
            pose(2, 5, 1.5),
        ])
        await editor.waitForPendingWrites()

        #expect(count == 0)
        #expect(!editor.canUndo)
        #expect(editor.layout == before)
        #expect(env.undoSaveCount == savesBefore)
    }

    @Test func roundingNoiseIsNotAMove() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])

        let count = editor.applyMovedPlacements([pose(1, 2 + 1e-12, 1.5, degrees: -1e-12)])

        #expect(count == 0)
        #expect(!editor.canUndo)
    }

    @Test func aPlacementMovedAwayAndBackIsNotAChange() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])
        let before = editor.layout

        let count = editor.applyMovedPlacements([pose(1, 1, 1, degrees: 45), pose(1, 2, 1.5)])

        #expect(count == 0)
        #expect(!editor.canUndo)
        #expect(editor.layout == before)
    }

    @Test func theLaterPoseOfOnePlacementWins() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])

        let count = editor.applyMovedPlacements([pose(1, 1, 1), pose(1, 3, 2)])

        #expect(count == 1)
        #expect(editor.undoSofaPositionForMoves == PlanPoint(x: 3, z: 2))
    }

    @Test func positionsAreKeptWithinThePlanMargin() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])

        let count = editor.applyMovedPlacements([pose(1, 100, -100)])

        // Plan 0...7 x 0...3 grown by the 0.5 m drag margin.
        #expect(count == 1)
        #expect(editor.undoSofaPositionForMoves == PlanPoint(x: 7.5, z: -0.5))
    }

    @Test func nothingIsAppliedDuringAGesture() async {
        let editor = await env.undoLoadedEditor(layouts: [storedLayout()])
        let began = editor.beginDrag(atPlanPoint: PlanPoint(x: 2, z: 1.5))

        let count = editor.applyMovedPlacements([pose(2, 1, 1)])

        #expect(began)
        #expect(count == 0)
        #expect(!editor.canUndo)
        editor.cancelGesture()
    }

    @Test func nothingIsAppliedBeforeLoading() {
        let editor = env.undoMakeEditor()

        let count = editor.applyMovedPlacements([pose(1, 1, 1)])

        #expect(count == 0)
        #expect(!editor.canUndo)
    }

    @Test func inDraftModeOnlyTheDraftChanges() async {
        let stored = storedLayout()
        let editor = await env.undoLoadedEditor(layouts: [stored])
        editor.loadDraft(stored.placements)
        let savesBefore = env.undoSaveCount

        let count = editor.applyMovedPlacements([pose(1, 1, 1)])
        await editor.waitForPendingWrites()

        #expect(count == 1)
        #expect(editor.hasUnsavedDraft)
        #expect(editor.undoSofaPositionForMoves == PlanPoint(x: 1, z: 1))
        #expect(env.undoSaveCount == savesBefore)
        #expect(env.undoStoredLayout("A") == stored)
    }
}

extension LayoutEditorViewModel {
    /// The sofa's (placement 1) position in the open layout.
    @MainActor
    fileprivate var undoSofaPositionForMoves: PlanPoint? {
        layout?.placement(id: RoomTestIDs.id(1))?.position
    }
}
