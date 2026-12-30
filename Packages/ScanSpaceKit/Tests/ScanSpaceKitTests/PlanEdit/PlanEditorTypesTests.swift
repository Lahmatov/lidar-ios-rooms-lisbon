import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan editor types")
struct PlanEditorTypesTests {
    // MARK: Furniture

    private func violation(_ kind: LayoutViolationKind, _ placementIDs: [UUID]) -> LayoutViolation {
        LayoutViolation(kind: kind, placementIDs: placementIDs, message: "m", userDescription: "d")
    }

    @Test func furnitureImpactCountsEveryItemOnce() {
        let colliding = UUID()
        let outside = UUID()
        let both = UUID()
        let overlapping = UUID()
        let report = LayoutValidationReport(violations: [
            violation(.wallCollision, [colliding]),
            violation(.wallCollision, [both]),
            violation(.outsideRoom, [both]),
            violation(.outsideRoom, [outside]),
            violation(.itemOverlap, [overlapping, outside]),
        ])
        let impact = PlanEditFurnitureImpact.make(from: report)
        #expect(impact == PlanEditFurnitureImpact(collidingCount: 2, outsideCount: 1))
        #expect(!impact.isEmpty)
    }

    @Test func noReportOrNoProblemIsNoImpact() {
        #expect(PlanEditFurnitureImpact.make(from: nil) == PlanEditFurnitureImpact.none)
        #expect(PlanEditFurnitureImpact.make(from: LayoutValidationReport.valid) == PlanEditFurnitureImpact.none)
        #expect(PlanEditFurnitureImpact.none.text == nil)
        #expect(PlanEditFurnitureImpact.none.isEmpty)
    }

    @Test func furnitureTextUsesTheRightNumber() {
        #expect(PlanEditFurnitureImpact(collidingCount: 1).text == "1 furniture item now overlaps a wall.")
        #expect(PlanEditFurnitureImpact(outsideCount: 1).text == "1 furniture item is now outside a room.")
        #expect(PlanEditFurnitureImpact(collidingCount: 2, outsideCount: 3).text
            == "2 furniture items now overlap a wall. 3 furniture items are now outside a room.")
    }

    // MARK: Confirmations and tools

    @Test func confirmationsSayWhatIsLost() {
        let wallID = UUID()
        let delete = PlanEditConfirmation.deleteOuterWall(wallID: wallID, wallName: "Wall 1 of Kitchen")
        #expect(delete.message.hasPrefix("Wall 1 of Kitchen is an outer wall."))
        #expect(delete.message.contains(PlanEditText.safetyNote))
        #expect(delete.confirmTitle == "Delete Wall")
        #expect(PlanEditConfirmation.resetToScan.message.contains("locked lengths"))
        #expect(PlanEditConfirmation.resetToScan.confirmTitle == "Reset")
        #expect(PlanEditConfirmation.setAsideUnreadableEdit.message.contains(RoomScanLayout.planEditBackupFileName))
        let ids = Set([delete.id, PlanEditConfirmation.resetToScan.id, PlanEditConfirmation.setAsideUnreadableEdit.id])
        #expect(ids.count == 3)
    }

    @Test func onlyTheThreeFeatureToolsHaveAKind() {
        #expect(PlanEditTool.addDoor.featureKind == .door)
        #expect(PlanEditTool.addWindow.featureKind == .window)
        #expect(PlanEditTool.addOpening.featureKind == .opening)
        #expect(PlanEditTool.select.featureKind == nil)
        #expect(PlanEditTool.addWall.featureKind == nil)
        #expect(PlanEditTool.delete.featureKind == nil)
    }

    // MARK: Interaction state

    @MainActor
    @Test func theGestureFlagChangesOnlyAtTheStartAndTheEnd() {
        let interaction = PlanEditInteractionState()
        let first = PlanEditPreview(plan: .empty)
        let second = PlanEditPreview(plan: .empty, refusal: "No.")
        interaction.begin(first)
        #expect(interaction.isGestureActive)
        #expect(interaction.preview == first)

        let flag = PerfVMObservationProbe()
        flag.track { _ = interaction.isGestureActive }
        let preview = PerfVMObservationProbe()
        preview.track { _ = interaction.preview }
        interaction.update(first)
        #expect(!preview.didChange)
        interaction.update(second)
        #expect(preview.didChange)
        #expect(!flag.didChange)
        #expect(interaction.preview == second)

        interaction.end()
        #expect(flag.didChange)
        #expect(!interaction.isGestureActive)
        #expect(interaction.preview == nil)
    }
}
