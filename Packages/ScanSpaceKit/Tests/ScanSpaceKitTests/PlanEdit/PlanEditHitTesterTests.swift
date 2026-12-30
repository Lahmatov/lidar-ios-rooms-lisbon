import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Fixtures = PlanFeatureFixtures

/// The room with a door on the south wall from x = 0.55 to 1.45.
private func planWithDoor() -> FloorPlan {
    var plan = Fixtures.room()
    plan.doors = [FloorPlan.Door(
        id: Fixtures.door, wallID: Fixtures.south,
        start: Fixtures.point(0.55, 0), end: Fixtures.point(1.45, 0), height: 2.1
    )]
    return plan
}

private func select(
    _ x: Double,
    _ z: Double,
    tolerance: Double = 0.1,
    current: PlanEditSelection? = nil
) -> PlanEditSelection? {
    PlanEditHitTester.selection(
        at: Fixtures.point(x, z), in: planWithDoor(), tolerance: tolerance, current: current
    )
}

struct PlanEditHitTesterTests {
    @Test func picksACornerOnlyOfTheSelectedWall() {
        let none = select(0.02, 0.02)
        let ofSouth = select(0.02, 0.02, current: .wall(Fixtures.south))
        let ofWest = select(0.02, 0.02, current: .corner(wallID: Fixtures.west, end: .start))
        let ofNorth = select(0.02, 0.02, current: .wall(Fixtures.north))

        #expect(none == .wall(Fixtures.south))
        #expect(ofSouth == .corner(wallID: Fixtures.south, end: .start))
        #expect(ofWest == .corner(wallID: Fixtures.west, end: .end))
        #expect(ofNorth == .wall(Fixtures.south))
    }

    @Test func picksAFeatureBeforeItsWall() {
        let result = select(1, 0.05)

        #expect(result == .feature(PlanFeatureRef(kind: .door, id: Fixtures.door)))
    }

    @Test func addsHalfTheThicknessToTheToleranceOfAWall() {
        let inside = select(2.5, 0.15, tolerance: 0.06)
        let outside = select(2.5, 0.15, tolerance: 0.04)

        #expect(inside == .wall(Fixtures.south))
        #expect(outside == nil)
    }

    @Test func findsNothingOnEmptyFloor() {
        #expect(select(2, 1.5) == nil)
    }

    @Test func worksWithoutTolerance() {
        #expect(select(2.5, 0, tolerance: 0) == .wall(Fixtures.south))
        #expect(select(2.5, 0.2, tolerance: 0) == nil)
    }

    @Test func refusesNonFiniteInput() {
        #expect(select(.nan, 0) == nil)
        #expect(select(2, 0, tolerance: .infinity) == nil)
    }

    @Test func reportsWhereAlongTheWallThePointIs() throws {
        let plan = Fixtures.room()

        let south = try #require(PlanEditHitTester.wall(at: Fixtures.point(2.5, 0.05), in: plan, tolerance: 0.1))
        let north = try #require(PlanEditHitTester.wall(at: Fixtures.point(1, 3), in: plan, tolerance: 0.1))
        let beyond = try #require(PlanEditHitTester.wall(at: Fixtures.point(4.05, 0), in: plan, tolerance: 0.1))

        #expect(south.wallID == Fixtures.south)
        #expect(abs(south.offset - 2.5) < 1e-9)
        #expect(north.wallID == Fixtures.north)
        #expect(abs(north.offset - 3) < 1e-9)
        #expect(beyond == PlanWallHit(wallID: Fixtures.south, offset: 4))
    }
}
