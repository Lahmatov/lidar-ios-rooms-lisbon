import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan topology")
struct PlanWallTopologyTests {
    private typealias Fixtures = PlanWallEditFixtures

    @Test("the edit fixtures are sound plans")
    func fixturesAreValid() {
        #expect(FloorPlanValidator.issues(in: Fixtures.rectangle()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.lShape()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.sharedPartition()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.sharedPartition(widthB: 5)).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.twinPartition()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.hallWithTwoRooms()).isEmpty)
    }

    @Test("a corner joins wall ends and room corners up to 2 cm apart")
    func joints() {
        let topology = PlanTopology(plan: Fixtures.sharedPartition())
        let exact = topology.joint(at: PlanPoint(x: 4, z: 0))
        let near = topology.joint(at: PlanPoint(x: 4.019, z: 0))
        let far = topology.joint(at: PlanPoint(x: 4.021, z: 0))
        // North A ends here, the partition and north B start here.
        let expected = [
            PlanWallEndRef(wall: 0, end: .end), PlanWallEndRef(wall: 3, end: .start), PlanWallEndRef(wall: 4, end: .start),
        ]

        #expect(exact.ends == expected)
        #expect(exact.corners == [PlanRoomCornerRef(room: 0, corner: 1), PlanRoomCornerRef(room: 1, corner: 0)])
        #expect(near == exact)
        #expect(far.ends.isEmpty)
        #expect(far.corners.isEmpty)
    }

    @Test("an end on the middle of a wall is attached to it, one at its corner is not")
    func hosts() throws {
        let topology = PlanTopology(plan: try SampleFloorPlan.apartment())
        // The bedroom's south wall ends 3.2 m along the 4 m partition (wall 3).
        #expect(topology.hosts(of: PlanPoint(x: 5, z: 3.2)) == [3])
        #expect(topology.hosts(of: PlanPoint(x: 5, z: 4)).isEmpty)
    }

    @Test("two copies of one partition are twins, neighbours and opposite walls are not")
    func twins() {
        let twin = PlanTopology(plan: Fixtures.twinPartition())
        let single = PlanTopology(plan: Fixtures.sharedPartition())

        // East A is wall 1, west B wall 7.
        #expect(twin.twins(of: 1) == [7])
        #expect(twin.twins(of: 7) == [1])
        #expect(twin.twins(of: 0).isEmpty)
        #expect(single.twins(of: 3).isEmpty)
        // North A and north B lie on one line but not beside each other.
        #expect(single.twins(of: 0).isEmpty)
    }

    @Test("a partition includes every room's copy behind a long wall")
    func partitions() {
        let topology = PlanTopology(plan: Fixtures.hallWithTwoRooms())
        let whole = topology.partition(of: [1])
        let limited = topology.partition(of: [1]) { $0 != 0 }

        #expect(topology.twins(of: 0) == [1, 2])
        #expect(whole == [1, 0, 2])
        #expect(limited == [1])
    }

    @Test("a cut through a notch or along an edge splits nothing")
    func split() throws {
        let outline = try #require(Fixtures.lShape().rooms.first).polygon
        let inside = PlanTopology.split(outline, from: PlanPoint(x: 2, z: 2), to: PlanPoint(x: 0, z: 2))
        let outside = PlanTopology.split(outline, from: PlanPoint(x: 5, z: 2), to: PlanPoint(x: 2, z: 4))
        let along = PlanTopology.split(outline, from: PlanPoint(x: 1, z: 0), to: PlanPoint(x: 3, z: 0))
        let offOutline = PlanTopology.split(outline, from: PlanPoint(x: 1, z: 1), to: PlanPoint(x: 1, z: 4))

        #expect(Fixtures.isClose(inside?.larger.area, 10))
        #expect(Fixtures.isClose(inside?.smaller.area, 4))
        #expect(outside == nil)
        #expect(along == nil)
        #expect(offOutline == nil)
    }

    @Test("outlines that run round in different directions are joined")
    func mergeOppositeWinding() throws {
        let topology = PlanTopology(plan: FloorPlan())
        let first = Fixtures.outline(x: 0...4, z: 0...3)
        let second = Array(Fixtures.outline(x: 4...7, z: 0...3).reversed())
        let merged = try #require(topology.mergedOutline(of: first, with: second))

        #expect(Fixtures.isClose(PlanGeometry.area(of: merged), 21))
        // No wall ends on the border, so only the outer corners are left.
        #expect(merged.count == 4)
    }

    @Test("a border that goes round a corner is joined as a whole")
    func mergeAroundCorner() throws {
        // A 2 x 2 m room in the notch of the L: together a 4 x 4 m square.
        let topology = PlanTopology(plan: FloorPlan())
        let shape = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 4), PlanPoint(x: 0, z: 4),
        ]
        let merged = try #require(topology.mergedOutline(of: shape, with: Fixtures.outline(x: 2...4, z: 2...4)))

        #expect(Fixtures.isClose(PlanGeometry.area(of: merged), 16))
        #expect(merged.count == 4)
    }

    @Test("rooms without a shared border are not joined")
    func mergeApart() {
        let topology = PlanTopology(plan: FloorPlan())
        let merged = topology.mergedOutline(
            of: Fixtures.outline(x: 0...4, z: 0...3), with: Fixtures.outline(x: 4.5...7, z: 0...3)
        )

        #expect(merged == nil)
    }
}
