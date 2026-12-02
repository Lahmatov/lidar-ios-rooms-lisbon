import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FloorPlanValidator")
struct FloorPlanValidatorTests {
    private func planIssues(
        for id: UUID,
        in plan: FloorPlan,
        tolerance: Double = 0.02
    ) -> [FloorPlanValidator.Issue] {
        FloorPlanValidator.issues(in: plan, tolerance: tolerance).filter { $0.elementID == id }
    }

    @Test("the studio plan has no issues")
    func studioIsValid() {
        #expect(FloorPlanValidator.issues(in: .roomTestStudio()).isEmpty)
    }

    @Test("an empty plan has no issues")
    func emptyIsValid() {
        #expect(FloorPlanValidator.issues(in: .empty).isEmpty)
    }

    @Test("reports an id used twice, also across kinds")
    func duplicateIDs() {
        var plan = FloorPlan.roomTestStudio()
        plan.windows[0].id = RoomTestIDs.door

        let found = planIssues(for: RoomTestIDs.door, in: plan)

        #expect(!found.isEmpty)
        #expect(found.allSatisfy { !$0.message.isEmpty })
    }

    @Test("reports a wall without height, thickness or length")
    func invalidWallSizes() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls[0].height = 0
        plan.walls[1].thickness = -0.1
        plan.walls[2].end = plan.walls[2].start

        #expect(!planIssues(for: RoomTestIDs.northWall, in: plan).isEmpty)
        #expect(!planIssues(for: RoomTestIDs.eastWall, in: plan).isEmpty)
        #expect(!planIssues(for: RoomTestIDs.southWall, in: plan).isEmpty)
    }

    @Test("reports non-finite wall coordinates")
    func nonFiniteWall() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls[3].start = PlanPoint(x: .nan, z: 0)

        #expect(!planIssues(for: RoomTestIDs.westWall, in: plan).isEmpty)
    }

    @Test("reports a door or window without width or height")
    func invalidFeatureSizes() {
        var plan = FloorPlan.roomTestStudio()
        plan.doors[0].height = 0
        plan.windows[0].end = plan.windows[0].start

        #expect(!planIssues(for: RoomTestIDs.door, in: plan).isEmpty)
        #expect(!planIssues(for: RoomTestIDs.window, in: plan).isEmpty)
    }

    @Test("reports an object with a non-positive or NaN size")
    func invalidObjectSizes() {
        var plan = FloorPlan.roomTestStudio()
        plan.objects[0].width = -1
        #expect(!planIssues(for: RoomTestIDs.sofa, in: plan).isEmpty)

        plan.objects[0].width = 2
        plan.objects[0].height = .nan
        #expect(!planIssues(for: RoomTestIDs.sofa, in: plan).isEmpty)

        plan.objects[0].height = 0
        #expect(!planIssues(for: RoomTestIDs.sofa, in: plan).isEmpty)
    }

    @Test("reports a negative sill height")
    func negativeSill() {
        var plan = FloorPlan.roomTestStudio()
        plan.windows[0].sillHeight = -0.1

        #expect(!planIssues(for: RoomTestIDs.window, in: plan).isEmpty)
    }

    @Test("reports a negative object elevation")
    func negativeElevation() {
        var plan = FloorPlan.roomTestStudio()
        plan.objects[0].elevation = -0.5

        #expect(!planIssues(for: RoomTestIDs.sofa, in: plan).isEmpty)
    }

    @Test("reports a room outline with fewer than three corners")
    func tooFewCorners() {
        var plan = FloorPlan.roomTestStudio()
        plan.rooms[0].polygon = Array(plan.rooms[0].polygon.prefix(2))

        #expect(!planIssues(for: RoomTestIDs.room, in: plan).isEmpty)
    }

    @Test("reports a room outline without area")
    func zeroAreaRoom() {
        var plan = FloorPlan.roomTestStudio()
        plan.rooms[0].polygon = [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 2, z: 0)]

        #expect(!planIssues(for: RoomTestIDs.room, in: plan).isEmpty)
    }

    @Test("reports references to missing rooms and walls")
    func missingReferences() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls[0].roomID = RoomTestIDs.id(99)
        plan.objects[0].roomID = RoomTestIDs.id(98)
        plan.doors[0].wallID = RoomTestIDs.id(97)

        #expect(!planIssues(for: RoomTestIDs.northWall, in: plan).isEmpty)
        #expect(!planIssues(for: RoomTestIDs.sofa, in: plan).isEmpty)
        #expect(!planIssues(for: RoomTestIDs.door, in: plan).isEmpty)
    }

    @Test("accepts elements without references")
    func nilReferencesAreFine() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls[0].roomID = nil
        plan.objects[0].roomID = nil
        plan.doors[0].wallID = nil

        #expect(FloorPlanValidator.issues(in: plan).isEmpty)
    }

    @Test("reports a door that is off its wall's line")
    func doorOffWall() {
        var plan = FloorPlan.roomTestStudio()
        plan.doors[0].start = PlanPoint(x: 0.5, z: 2)
        plan.doors[0].end = PlanPoint(x: 1.4, z: 2)

        #expect(!planIssues(for: RoomTestIDs.door, in: plan).isEmpty)
    }

    @Test("reports a window beyond the end of its wall")
    func windowBeyondWall() {
        var plan = FloorPlan.roomTestStudio()
        plan.windows[0].start = PlanPoint(x: 3.6, z: 0)
        plan.windows[0].end = PlanPoint(x: 4.5, z: 0)

        #expect(!planIssues(for: RoomTestIDs.window, in: plan).isEmpty)
    }

    @Test("the placement tolerance is adjustable")
    func placementTolerance() {
        var plan = FloorPlan.roomTestStudio()
        plan.doors[0].start = PlanPoint(x: 0.5, z: 3.05)
        plan.doors[0].end = PlanPoint(x: 1.4, z: 3.05)

        #expect(!planIssues(for: RoomTestIDs.door, in: plan).isEmpty)
        #expect(planIssues(for: RoomTestIDs.door, in: plan, tolerance: 0.1).isEmpty)
    }

    @Test("reports a window that reaches above its wall")
    func windowTooTall() {
        var plan = FloorPlan.roomTestStudio()
        plan.windows[0].height = 1.9

        #expect(!planIssues(for: RoomTestIDs.window, in: plan).isEmpty)
    }

    @Test("does not check the position of a feature without a wall")
    func featureWithoutWall() {
        var plan = FloorPlan.roomTestStudio()
        plan.doors[0].wallID = nil
        plan.doors[0].start = PlanPoint(x: 10, z: 10)
        plan.doors[0].end = PlanPoint(x: 10.9, z: 10)

        #expect(FloorPlanValidator.issues(in: plan).isEmpty)
    }
}
