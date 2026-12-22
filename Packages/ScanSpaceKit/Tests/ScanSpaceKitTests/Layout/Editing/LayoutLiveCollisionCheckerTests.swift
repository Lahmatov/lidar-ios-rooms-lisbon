import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Layout live collision checker")
struct LayoutLiveCollisionCheckerTests {
    typealias Support = SnapTestSupport

    let movingID = RoomTestIDs.id(1)
    let otherID = RoomTestIDs.id(2)

    private func snapChecker(
        moving item: FurnitureItem = SnapTestSupport.snapItem(1),
        others: [ResolvedPlacement] = [],
        settings: LayoutValidatorSettings = .default
    ) -> LayoutLiveCollisionChecker {
        LayoutLiveCollisionChecker(
            plan: Support.snapInteriorWallPlan(),
            others: others,
            movingID: movingID,
            movingItem: item,
            settings: settings
        )
    }

    @Test("a free spot collides with nothing")
    func freeSpot() {
        #expect(snapChecker().collidingPlacementIDs(position: PlanPoint(x: 1, z: 2), rotationDegrees: 0).isEmpty)
    }

    @Test("crossing an interior wall marks the moving item")
    func interiorWall() {
        let ids = snapChecker().collidingPlacementIDs(position: PlanPoint(x: 2, z: 0.75), rotationDegrees: 0)
        #expect(ids == [movingID])
    }

    @Test("overlapping a fixed object marks the moving item")
    func fixedObject() {
        let ids = snapChecker().collidingPlacementIDs(position: PlanPoint(x: 3.3, z: 2.6), rotationDegrees: 0)
        #expect(ids == [movingID])
    }

    @Test("sticking out of the room or leaving every room marks the moving item")
    func roomBounds() {
        let checker = snapChecker()
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.9), rotationDegrees: 0) == [movingID])
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 6, z: 1.5), rotationDegrees: 0) == [movingID])
        // Flush against the wall is fine.
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.75), rotationDegrees: 0).isEmpty)
    }

    @Test("overlapping another item marks both")
    func itemOverlap() {
        let sofa = Support.snapResolved(2, item: Support.snapItem(2, category: .sofa), at: PlanPoint(x: 1, z: 2))
        let checker = snapChecker(others: [sofa])
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1.3, z: 2), rotationDegrees: 0) == [movingID, otherID])
        // Side by side, touching: no overlap.
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.5), rotationDegrees: 0).isEmpty)
    }

    @Test("an item that may stand on another one does not overlap it")
    func stackingIsAllowed() {
        let tvUnit = Support.snapItem(2, category: .tvUnit, widthCm: 160, depthCm: 40)
        let television = Support.snapItem(1, category: .television, widthCm: 100, depthCm: 10)
        let unit = Support.snapResolved(2, item: tvUnit, at: PlanPoint(x: 1, z: 2))
        let onUnit = snapChecker(moving: television, others: [unit])
        #expect(onUnit.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2), rotationDegrees: 0).isEmpty)

        let sofa = Support.snapResolved(2, item: Support.snapItem(2, category: .sofa, widthCm: 160, depthCm: 40), at: PlanPoint(x: 1, z: 2))
        let onSofa = snapChecker(moving: television, others: [sofa])
        #expect(onSofa.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2), rotationDegrees: 0) == [movingID, otherID])

        // A TV unit dragged under a television standing on the floor: the TV stands on it.
        let standingTV = Support.snapResolved(2, item: television, at: PlanPoint(x: 1, z: 2))
        let underTV = snapChecker(moving: tvUnit, others: [standingTV])
        #expect(underTV.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2), rotationDegrees: 0).isEmpty)
    }

    @Test("switched-off checks report nothing")
    func switchedOffChecks() {
        let sofa = Support.snapResolved(2, item: Support.snapItem(2, category: .sofa), at: PlanPoint(x: 1, z: 2))
        let none = LayoutValidatorSettings(enabledChecks: [])
        let checker = snapChecker(others: [sofa], settings: none)
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 2, z: 0.75), rotationDegrees: 0).isEmpty)
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 6, z: 1.5), rotationDegrees: 0).isEmpty)
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1.3, z: 2), rotationDegrees: 0).isEmpty)

        let onlyOverlaps = snapChecker(others: [sofa], settings: LayoutValidatorSettings(enabledChecks: [.overlaps]))
        #expect(onlyOverlaps.collidingPlacementIDs(position: PlanPoint(x: 2, z: 0.75), rotationDegrees: 0).isEmpty)
        #expect(onlyOverlaps.collidingPlacementIDs(position: PlanPoint(x: 1.3, z: 2), rotationDegrees: 0) == [movingID, otherID])
    }

    @Test("the moving placement is never compared with itself, bad poses report nothing")
    func selfAndBadInput() {
        let itself = Support.snapResolved(1, item: Support.snapItem(1), at: PlanPoint(x: 1, z: 2))
        let checker = snapChecker(others: [itself])
        #expect(checker.others.isEmpty)
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: .nan, z: 2), rotationDegrees: 0).isEmpty)
        #expect(checker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2), rotationDegrees: .infinity).isEmpty)
    }

    @Test("the live check agrees with the full validator on the same layout")
    func agreesWithTheValidator() {
        let sofaItem = Support.snapItem(2, category: .sofa)
        let movingItem = Support.snapItem(1)
        let sofa = Support.snapResolved(2, item: sofaItem, at: PlanPoint(x: 1, z: 2))
        let moving = Support.snapResolved(1, item: movingItem, at: PlanPoint(x: 1.3, z: 2))
        let settings = LayoutValidatorSettings(enabledChecks: [.roomBounds, .walls, .overlaps])
        let report = LayoutValidator().validate(
            LayoutValidationInput(plan: Support.snapInteriorWallPlan(), resolved: [sofa, moving], settings: settings)
        )
        let live = snapChecker(moving: movingItem, others: [sofa], settings: settings)
            .collidingPlacementIDs(position: moving.placement.position, rotationDegrees: 0)
        #expect(live == report.violatingPlacementIDs)
    }

    @Test("a chair pushed under a table and a rug under a sofa do not collide")
    func tuckedChairAndRug() {
        let table = Support.snapResolved(2, item: Support.snapItem(2, category: .table), at: PlanPoint(x: 1, z: 2))
        let chair = Support.snapItem(1, category: .chair, widthCm: 45, depthCm: 45)
        let chairChecker = snapChecker(moving: chair, others: [table])
        #expect(chairChecker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.35), rotationDegrees: 0).isEmpty)

        let sofa = Support.snapResolved(2, item: Support.snapItem(2, category: .sofa), at: PlanPoint(x: 1, z: 2))
        let rug = FurnitureTestSupport.item(
            id: movingID, name: "Rug", category: .other, widthCm: 150, depthCm: 100, heightCm: 1
        )
        let rugChecker = snapChecker(moving: rug, others: [sofa])
        #expect(rugChecker.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.2), rotationDegrees: 0).isEmpty)
        // A chair under a sofa still collides.
        let badChair = snapChecker(moving: chair, others: [sofa])
        #expect(badChair.collidingPlacementIDs(position: PlanPoint(x: 1, z: 2.35), rotationDegrees: 0) == [movingID, otherID])
    }
}
