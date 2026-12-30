import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Floor plan clean-up: closing corners and merging walls")
struct ScanTunePlanCornerMergeTests {
    /// The exact 4 × 3 m room with walls 10 (north), 11 (east), 12 (south), 13 (west).
    private func studioWalls() -> [FloorPlan.Wall] {
        scanTunePlanPolygonWalls(corners: scanTunePlanRectangleCorners(width: 4, depth: 3))
    }

    // MARK: - Corners

    @Test("corner gaps below 5 cm are closed at the intersection of the wall lines", arguments: [0.01, 0.02, 0.03, 0.049])
    func smallCornerGapCloses(gap: Double) throws {
        var walls = studioWalls()
        walls[0].end = PlanPoint(x: 4 - gap, z: 0)
        let plan = FloorPlan(walls: walls)

        let result = scanTunePlanProcess(plan)

        let north = try #require(result.plan.wall(id: walls[0].id))
        #expect(scanTunePlanIsClose(north.end, PlanPoint(x: 4, z: 0), tolerance: 1e-12))
        #expect(result.report.closedGapCount == 1)
        #expect(result.report.straightenedWallCount == 0)
        #expect(abs(result.report.largestShiftMeters - gap) < 1e-9)
        #expect(scanTunePlanIsClosedLoop(result.plan.walls))
    }

    @Test("a 6 cm corner gap stays open")
    func largeCornerGapStays() {
        var walls = studioWalls()
        walls[0].end = PlanPoint(x: 3.94, z: 0)
        let plan = FloorPlan(walls: walls)

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    @Test("walls that overshoot each other at a corner are trimmed back to it")
    func overshootingCornerIsTrimmed() throws {
        var walls = studioWalls()
        walls[0].end = PlanPoint(x: 4.02, z: 0)
        walls[1].start = PlanPoint(x: 4, z: -0.02)
        let plan = FloorPlan(walls: walls)

        let result = scanTunePlanProcess(plan)

        let north = try #require(result.plan.wall(id: walls[0].id))
        let east = try #require(result.plan.wall(id: walls[1].id))
        #expect(scanTunePlanIsClose(north.end, PlanPoint(x: 4, z: 0), tolerance: 1e-12))
        #expect(scanTunePlanIsClose(east.start, PlanPoint(x: 4, z: 0), tolerance: 1e-12))
        #expect(result.report.closedGapCount == 1)
    }

    @Test("an end that almost touches a wall is extended or trimmed onto it (T-junction)", arguments: [0.03, -0.02])
    func tJunctionIsClosed(endZ: Double) throws {
        let partition = scanTunePlanWall(20, PlanPoint(x: 2, z: 3), PlanPoint(x: 2, z: endZ))
        let plan = FloorPlan(walls: studioWalls() + [partition])

        let result = scanTunePlanProcess(plan)

        let moved = try #require(result.plan.wall(id: partition.id))
        #expect(scanTunePlanIsClose(moved.end, PlanPoint(x: 2, z: 0), tolerance: 1e-12))
        #expect(moved.start == partition.start)
        #expect(result.report.closedGapCount == 1)
        #expect(Array(result.plan.walls.prefix(4)) == studioWalls())
    }

    @Test("an L-shaped room with skewed walls comes back right-angled and closed", arguments: [
        [0.5, -0.5, 0.8, -0.3, 0.4, -0.6],
        [1.0, 1.5, 1.2, 1.8, 1.0, 1.4],
    ])
    func lShapedRoomIsCleaned(degrees: [Double]) throws {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 3), PlanPoint(x: 0, z: 3),
        ]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "L", polygon: corners)],
            walls: scanTunePlanPolygonWalls(corners: corners, degrees: degrees)
        )

        let result = scanTunePlanProcess(plan)

        let room = try #require(result.plan.rooms.first)
        #expect(result.plan.walls.count == 6)
        #expect(scanTunePlanAreRightAngled(result.plan.walls))
        #expect(scanTunePlanIsClosedLoop(result.plan.walls))
        #expect(scanTunePlanLargestWallShift(from: plan, to: result.plan) <= 0.05 + scanTunePlanTolerance)
        #expect(room.polygon.count == 6)
        #expect(scanTunePlanRelativeAreaChange(corners, room.polygon) < 0.01)
    }

    // MARK: - Merging

    @Test("two collinear segments of one room merge into the first; its height, thickness and door follow")
    func twoCollinearSegmentsMerge() throws {
        let first = scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0))
        let second = scanTunePlanWall(
            11, PlanPoint(x: 2.02, z: 0.01), PlanPoint(x: 4, z: 0.01), thickness: 0.15, height: 2.6
        )
        let rest = [
            scanTunePlanWall(12, PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3)),
            scanTunePlanWall(13, PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)),
            scanTunePlanWall(14, PlanPoint(x: 0, z: 3), PlanPoint(x: 0, z: 0)),
        ]
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: second.id,
            start: PlanPoint(x: 3, z: 0.01), end: PlanPoint(x: 3.8, z: 0.01), height: 2.0
        )
        let plan = FloorPlan(walls: [first, second] + rest, doors: [door])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.walls.map(\.id) == [first.id] + rest.map(\.id))
        #expect(result.report.mergedWallCount == 1)
        let merged = try #require(result.plan.wall(id: first.id))
        #expect(abs(merged.start.x) < 0.05 && abs(merged.end.x - 4) < 0.05)
        #expect(merged.height == 2.6)
        #expect(merged.thickness == 0.15)
        let movedDoor = try #require(result.plan.doors.first)
        #expect(movedDoor.wallID == first.id)
        #expect(scanTunePlanLiesOnWall(movedDoor, merged))
        #expect(abs(movedDoor.width - 0.8) < 1e-6)
        #expect(scanTunePlanIsClosedLoop(result.plan.walls))
        #expect(result.report.largestShiftMeters <= 0.05 + scanTunePlanTolerance)
    }

    @Test("three collinear segments merge into the first and every feature is re-pointed")
    func threeCollinearSegmentsMerge() throws {
        let walls = [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 1.5, z: 0)),
            scanTunePlanWall(11, PlanPoint(x: 1.5, z: 0), PlanPoint(x: 3, z: 0)),
            scanTunePlanWall(15, PlanPoint(x: 3, z: 0), PlanPoint(x: 4, z: 0)),
            scanTunePlanWall(12, PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3)),
            scanTunePlanWall(13, PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)),
            scanTunePlanWall(14, PlanPoint(x: 0, z: 3), PlanPoint(x: 0, z: 0)),
        ]
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: walls[2].id,
            start: PlanPoint(x: 3.2, z: 0), end: PlanPoint(x: 3.9, z: 0), height: 2.0
        )
        let window = FloorPlan.Window(
            id: RoomTestIDs.id(101), wallID: walls[1].id,
            start: PlanPoint(x: 1.6, z: 0), end: PlanPoint(x: 2.5, z: 0), height: 1.2, sillHeight: 0.9
        )
        let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
        let room = FloorPlan.Room(id: scanTunePlanRoomID, name: "Merge", polygon: corners)
        let plan = FloorPlan(rooms: [room], walls: walls, doors: [door], windows: [window])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.walls.map(\.id) == [walls[0], walls[3], walls[4], walls[5]].map(\.id))
        #expect(result.report.mergedWallCount == 2)
        let merged = try #require(result.plan.wall(id: walls[0].id))
        #expect(scanTunePlanIsClose(merged.start, PlanPoint(x: 0, z: 0), tolerance: 1e-12))
        #expect(scanTunePlanIsClose(merged.end, PlanPoint(x: 4, z: 0), tolerance: 1e-12))
        #expect(result.plan.doors.map(\.wallID) == [walls[0].id])
        #expect(result.plan.windows.map(\.wallID) == [walls[0].id])
        let movedDoor = try #require(result.plan.doors.first)
        let movedWindow = try #require(result.plan.windows.first)
        #expect(scanTunePlanIsClose(movedDoor.start, door.start) && scanTunePlanIsClose(movedDoor.end, door.end))
        #expect(scanTunePlanIsClose(movedWindow.start, window.start) && scanTunePlanIsClose(movedWindow.end, window.end))
        #expect(FloorPlanValidator.issues(in: result.plan).isEmpty)
    }

    @Test("parallel walls 4 cm apart are neither merged nor joined")
    func parallelWallsAreNotMerged() {
        let plan = FloorPlan(walls: [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 3, z: 0), roomID: nil),
            scanTunePlanWall(11, PlanPoint(x: 0, z: 0.04), PlanPoint(x: 3, z: 0.04), roomID: nil),
        ])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    @Test("collinear walls of different rooms are not merged")
    func wallsOfDifferentRoomsAreNotMerged() {
        let plan = FloorPlan(walls: [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), roomID: RoomTestIDs.id(1)),
            scanTunePlanWall(11, PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0), roomID: RoomTestIDs.id(2)),
        ])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report.mergedWallCount == 0)
    }

    @Test("collinear walls are never merged across a real gap")
    func noMergeAcrossARealGap() {
        let plan = FloorPlan(walls: [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0)),
            scanTunePlanWall(11, PlanPoint(x: 2.1, z: 0), PlanPoint(x: 4, z: 0)),
        ])

        let result = scanTunePlanProcess(plan)

        #expect(result.plan == plan)
        #expect(result.report == .unchanged)
    }

    @Test("a small gap between collinear walls of different rooms is closed without merging")
    func collinearGapBetweenRoomsCloses() throws {
        let plan = FloorPlan(walls: [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), roomID: RoomTestIDs.id(1)),
            scanTunePlanWall(11, PlanPoint(x: 2.02, z: 0), PlanPoint(x: 4, z: 0), roomID: RoomTestIDs.id(2)),
        ])

        let result = scanTunePlanProcess(plan)

        let first = try #require(result.plan.walls.first)
        let second = try #require(result.plan.walls.last)
        #expect(result.plan.walls.count == 2)
        #expect(scanTunePlanIsClose(first.end, PlanPoint(x: 2.01, z: 0), tolerance: 1e-12))
        #expect(scanTunePlanIsClose(second.start, PlanPoint(x: 2.01, z: 0), tolerance: 1e-12))
        #expect(result.report.closedGapCount == 1)
        #expect(result.report.mergedWallCount == 0)
    }

    @Test("a half-height wall in line with a full-height one stays its own wall")
    func differentHeightsDoNotMerge() throws {
        let full = scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), height: 2.6)
        let counter = scanTunePlanWall(11, PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0), height: 1.1)
        let plan = FloorPlan(walls: [full, counter])

        let result = scanTunePlanProcess(plan)

        #expect(result.report.mergedWallCount == 0)
        #expect(result.plan.wall(id: full.id)?.height == 2.6)
        #expect(result.plan.wall(id: counter.id)?.height == 1.1)
    }
}
