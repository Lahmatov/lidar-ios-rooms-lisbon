import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan edit geometry")
struct PlanEditGeometryTests {
    private typealias Fixtures = PlanWallEditFixtures

    /// (1, 2) to (1, 5): 3 m towards +z, so its right side is -x.
    private let wall = PlanWallEditFixtures.wall(
        PlanWallEditFixtures.eastA, room: nil, from: (1, 2), to: (1, 5)
    )
    /// A wall without a direction.
    private let dot = PlanWallEditFixtures.wall(PlanWallEditFixtures.eastA, room: nil, from: (1, 2), to: (1, 2))

    private func isAt(_ point: PlanPoint, _ x: Double, _ z: Double) -> Bool {
        PlanGeometry.distance(point, PlanPoint(x: x, z: z)) < 1e-9
    }

    // MARK: Along a wall

    @Test("an offset is measured from the wall's start, also beyond its ends")
    func offset() {
        #expect(Fixtures.isClose(PlanEditGeometry.offset(of: PlanPoint(x: 1, z: 2.5), along: wall), 0.5))
        #expect(Fixtures.isClose(PlanEditGeometry.offset(of: PlanPoint(x: 3, z: 4), along: wall), 2))
        #expect(Fixtures.isClose(PlanEditGeometry.offset(of: PlanPoint(x: 1, z: 1), along: wall), -1))
        #expect(Fixtures.isClose(PlanEditGeometry.offset(of: PlanPoint(x: 1, z: 6), along: wall), 4))
        #expect(Fixtures.isClose(PlanEditGeometry.offset(of: PlanPoint(x: 9, z: 9), along: dot), 0))
    }

    @Test("a point at an offset is the inverse of the offset")
    func pointAtOffset() {
        let middle = PlanEditGeometry.point(atOffset: 0.5, along: wall)
        let before = PlanEditGeometry.point(atOffset: -1, along: wall)
        let onDot = PlanEditGeometry.point(atOffset: 2, along: dot)

        #expect(isAt(middle, 1, 2.5))
        #expect(isAt(before, 1, 1))
        #expect(isAt(onDot, 1, 2))
    }

    @Test("the distance from a wall is positive on its right side")
    func signedDistance() {
        // Seen from (0, 0) to (4, 0) the right side is +z (down on screen).
        let north = Fixtures.wall(Fixtures.northA, room: nil, from: (0, 0), to: (4, 0))
        let reversed = Fixtures.wall(Fixtures.northA, room: nil, from: (4, 0), to: (0, 0))
        let below = PlanPoint(x: 1, z: 2)
        let above = PlanPoint(x: 1, z: -2)

        #expect(Fixtures.isClose(PlanEditGeometry.signedDistance(of: below, from: north), 2))
        #expect(Fixtures.isClose(PlanEditGeometry.signedDistance(of: above, from: north), -2))
        #expect(Fixtures.isClose(PlanEditGeometry.signedDistance(of: below, from: reversed), -2))
        #expect(Fixtures.isClose(PlanEditGeometry.signedDistance(of: PlanPoint(x: 0, z: 3), from: wall), 1))
        // 3-4-5 triangle from (1, 2).
        #expect(Fixtures.isClose(PlanEditGeometry.signedDistance(of: PlanPoint(x: 4, z: 6), from: dot), 5))
    }

    @Test("an extent has its lower end first, whichever way the feature runs")
    func extent() {
        let door = FloorPlan.Door(start: PlanPoint(x: 1, z: 4), end: PlanPoint(x: 1, z: 3.1), height: 2.1)
        let extent = PlanEditGeometry.extent(of: door, on: wall)

        #expect(Fixtures.isClose(extent.lower, 1.1))
        #expect(Fixtures.isClose(extent.upper, 2))
        #expect(Fixtures.isClose(extent.width, 0.9))
        #expect(Fixtures.isClose(extent.center, 1.55))
    }

    @Test("extents that only touch do not overlap")
    func extentOverlap() {
        let extent = PlanWallExtent(lower: 1, upper: 2)

        #expect(extent.overlaps(PlanWallExtent(lower: 1.9, upper: 3)))
        #expect(extent.overlaps(PlanWallExtent(lower: 0, upper: 5)))
        #expect(!extent.overlaps(PlanWallExtent(lower: 2, upper: 3)))
        #expect(!extent.overlaps(PlanWallExtent(lower: 3, upper: 4)))
        #expect(PlanWallExtent(lower: 2, upper: 1) == extent)
    }

    // MARK: Segments and outlines

    @Test("segments touch when they cross or when an end lies on the other")
    func segmentsTouch() {
        let origin = PlanPoint(x: 0, z: 0)
        let right = PlanPoint(x: 4, z: 0)
        let crossing = PlanEditGeometry.segmentsTouch(origin, right, PlanPoint(x: 2, z: -1), PlanPoint(x: 2, z: 1))
        let attached = PlanEditGeometry.segmentsTouch(origin, right, PlanPoint(x: 2, z: 0), PlanPoint(x: 2, z: 1))
        let near = PlanEditGeometry.segmentsTouch(origin, right, PlanPoint(x: 2, z: 0.1), PlanPoint(x: 2, z: 1))
        let nearEnough = PlanEditGeometry.segmentsTouch(
            origin, right, PlanPoint(x: 2, z: 0.1), PlanPoint(x: 2, z: 1), tolerance: 0.2
        )
        let parallel = PlanEditGeometry.segmentsTouch(origin, right, PlanPoint(x: 0, z: 1), PlanPoint(x: 4, z: 1))
        let onOneLine = PlanEditGeometry.segmentsTouch(origin, right, PlanPoint(x: 5, z: 0), PlanPoint(x: 6, z: 0))

        #expect(crossing)
        #expect(attached)
        #expect(!near)
        #expect(nearEnough)
        #expect(!parallel)
        #expect(!onOneLine)
    }

    @Test("a square is simple; a bow-tie and a pinched outline are not")
    func isSimple() {
        let square = Fixtures.outline(x: 0...4, z: 0...4)
        let bowTie = [square[0], square[2], square[1], square[3]]
        // The corner (2, 0) lies on the first edge.
        let pinched = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 2, z: 0), PlanPoint(x: 0, z: 3),
        ]
        let repeated = [square[0], square[1], square[1], square[2], square[3]]
        let notANumber = [square[0], PlanPoint(x: Double.nan, z: 0), square[2], square[3]]

        #expect(PlanEditGeometry.isSimple(square))
        #expect(PlanEditGeometry.isSimple(Array(square.reversed())))
        #expect(PlanEditGeometry.isSimple(Array(square.prefix(3))))
        #expect(!PlanEditGeometry.isSimple(bowTie))
        #expect(!PlanEditGeometry.isSimple(pinched))
        #expect(!PlanEditGeometry.isSimple(repeated))
        #expect(!PlanEditGeometry.isSimple(notANumber))
        #expect(!PlanEditGeometry.isSimple(Array(square.prefix(2))))
        #expect(!PlanEditGeometry.isSimple([]))
    }

    // MARK: Names

    @Test("rooms without a name are numbered by their place in the plan")
    func roomNames() {
        var plan = Fixtures.sharedPartition()
        plan.rooms[0].name = " Living "
        plan.rooms[1].name = "  "

        #expect(PlanElementNaming.roomName(Fixtures.roomA, in: plan) == "Living")
        #expect(PlanElementNaming.roomName(Fixtures.roomB, in: plan) == "Room 2")
        #expect(PlanElementNaming.roomName(Fixtures.missing, in: plan) == "Room")
    }

    @Test("walls are numbered within their room")
    func wallNames() {
        let plan = Fixtures.sharedPartition()

        #expect(PlanElementNaming.wallName(Fixtures.westA, in: plan) == "Wall 3 of Living")
        #expect(PlanElementNaming.wallName(Fixtures.northB, in: plan) == "Wall 1 of Bedroom")
        #expect(PlanElementNaming.wallName(Fixtures.partition, in: plan) == "Shared wall 1")
        #expect(PlanElementNaming.wallName(Fixtures.missing, in: plan) == "Wall")
        #expect(PlanElementNaming.featureName(.opening) == "opening")
    }
}
