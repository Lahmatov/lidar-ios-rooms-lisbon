import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Floor plan clean-up: doors, windows, rooms and objects follow their walls")
struct ScanTunePlanRefitTests {
    /// A 3 × 2.5 m room with skewed walls, a door in wall 10, a window in wall 11, an
    /// unattached opening, the outline on the exact corners and a sofa.
    private func furnishedRoom() -> FloorPlan {
        let corners = scanTunePlanRectangleCorners(width: 3, depth: 2.5)
        let walls = scanTunePlanPolygonWalls(corners: corners, degrees: [1.0, -1.2, 1.5, -1.0])
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: walls[0].id,
            start: PlanGeometry.point(atFraction: 0.3, from: walls[0].start, to: walls[0].end),
            end: PlanGeometry.point(atFraction: 0.6, from: walls[0].start, to: walls[0].end),
            height: 2.0, swing: DoorSwing(hinge: .start, side: .right), isOpen: false
        )
        let window = FloorPlan.Window(
            id: RoomTestIDs.id(101), wallID: walls[1].id,
            start: PlanGeometry.point(atFraction: 0.2, from: walls[1].start, to: walls[1].end),
            end: PlanGeometry.point(atFraction: 0.7, from: walls[1].start, to: walls[1].end),
            height: 1.2, sillHeight: 0.9
        )
        let loose = FloorPlan.Opening(
            id: RoomTestIDs.id(102), wallID: nil,
            start: PlanPoint(x: 1, z: 1.2), end: PlanPoint(x: 1.8, z: 1.2), height: 2.0
        )
        let dangling = FloorPlan.Opening(
            id: RoomTestIDs.id(103), wallID: RoomTestIDs.id(250),
            start: PlanPoint(x: 1, z: 1.5), end: PlanPoint(x: 1.8, z: 1.5), height: 2.0
        )
        let sofa = FloorPlan.ExistingObject(
            id: RoomTestIDs.id(140), category: PlanObjectCategory.sofa, roomID: scanTunePlanRoomID,
            center: PlanPoint(x: 1.5, z: 2), width: 2, depth: 0.9, height: 0.8, rotationDegrees: 1.5
        )
        return FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Studio", polygon: corners)],
            walls: walls,
            doors: [door],
            windows: [window],
            openings: [loose, dangling],
            objects: [sofa]
        )
    }

    @Test("doors and windows stay on their wall, inside its span, with their width")
    func featuresStayOnTheirWalls() throws {
        let plan = furnishedRoom()

        let result = scanTunePlanProcess(plan)

        #expect(result.report.straightenedWallCount == 4)
        let door = try #require(result.plan.doors.first)
        let window = try #require(result.plan.windows.first)
        let doorWall = try #require(door.wallID.flatMap { result.plan.wall(id: $0) })
        let windowWall = try #require(window.wallID.flatMap { result.plan.wall(id: $0) })
        #expect(door.wallID == plan.doors.first?.wallID)
        #expect(scanTunePlanLiesOnWall(door, doorWall))
        #expect(scanTunePlanLiesOnWall(window, windowWall))
        #expect(abs(door.width - 0.9) < 0.01)
        #expect(abs(window.width - 1.25) < 0.01)
        #expect(door.swing == DoorSwing(hinge: .start, side: .right))
        #expect(door.isOpen == false)
        #expect(window.sillHeight == 0.9)
        let issuesBefore = FloorPlanValidator.issues(in: plan)
        #expect(FloorPlanValidator.issues(in: result.plan).allSatisfy { issuesBefore.contains($0) })
    }

    @Test("unattached openings and those referring to a missing wall do not move")
    func looseFeaturesStay() {
        let plan = furnishedRoom()

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.openings == plan.openings)
    }

    @Test("objects keep their position and rotation")
    func objectsDoNotMove() {
        let plan = furnishedRoom()

        let result = scanTunePlanProcess(plan)

        #expect(result.plan.objects == plan.objects)
    }

    @Test("room corners move with their walls and the area changes by less than 1 %")
    func roomOutlineFollowsTheWalls() throws {
        let plan = furnishedRoom()

        let result = scanTunePlanProcess(plan)

        let before = try #require(plan.rooms.first)
        let after = try #require(result.plan.rooms.first)
        let wallEnds = result.plan.walls.flatMap { [$0.start, $0.end] }
        #expect(after.polygon.count == before.polygon.count)
        #expect(after.polygon.allSatisfy { corner in wallEnds.contains { scanTunePlanIsClose($0, corner) } })
        #expect(scanTunePlanRelativeAreaChange(before.polygon, after.polygon) < 0.01)
        for (old, new) in zip(before.polygon, after.polygon) {
            #expect(PlanGeometry.distance(old, new) <= 0.05 + scanTunePlanTolerance)
        }
        #expect(after.id == before.id && after.name == before.name)
    }

    @Test("room corners away from every wall end stay where they are")
    func farRoomCornersStay() throws {
        var plan = furnishedRoom()
        let inner = [PlanPoint(x: 1, z: 1), PlanPoint(x: 2, z: 1), PlanPoint(x: 2, z: 2)]
        plan.rooms.append(FloorPlan.Room(id: RoomTestIDs.id(2), name: "Inner", polygon: inner))

        let result = scanTunePlanProcess(plan)

        let room = try #require(result.plan.rooms.last)
        #expect(room.polygon == inner)
    }

    @Test("a feature that would have to move further than the cap keeps its place but follows a merged wall")
    func featureBeyondTheCapKeepsItsPlace() throws {
        let walls = [
            scanTunePlanWall(10, PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0)),
            scanTunePlanWall(11, PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0)),
        ]
        // 10 cm in front of its wall: projecting it would move it twice the cap.
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: walls[1].id,
            start: PlanPoint(x: 2.5, z: 0.1), end: PlanPoint(x: 3.3, z: 0.1), height: 2.0
        )
        let plan = FloorPlan(walls: walls, doors: [door])

        let result = scanTunePlanProcess(plan)

        let moved = try #require(result.plan.doors.first)
        #expect(result.report.mergedWallCount == 1)
        #expect(moved.wallID == walls[0].id)
        #expect(moved.start == door.start && moved.end == door.end)
    }

    @Test("furniture squared to a skewed wall turns with it")
    func squareObjectFollowsItsWall() throws {
        // The south wall (z = 2.5) stands 1.5° off; an item parallel to it has −1.5°.
        let corners = scanTunePlanRectangleCorners(width: 3, depth: 2.5)
        let walls = scanTunePlanPolygonWalls(corners: corners, degrees: [0, 0, 1.5, 0])
        let sofa = FloorPlan.ExistingObject(
            id: RoomTestIDs.id(140), category: PlanObjectCategory.sofa, roomID: scanTunePlanRoomID,
            center: PlanPoint(x: 1.5, z: 2), width: 2, depth: 0.9, height: 0.8, rotationDegrees: -1.5
        )
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Studio", polygon: corners)],
            walls: walls,
            objects: [sofa]
        )

        let result = scanTunePlanProcess(plan)

        let southWall = try #require(result.plan.wall(id: walls[2].id))
        let object = try #require(result.plan.objects.first)
        #expect(scanTunePlanAreRightAngled(result.plan.walls))
        let wallDegrees: Double = PlanGeometry.rotationRadians(forWidthAxis: scanTunePlanDirection(southWall)) * 180 / .pi
        let deviation = (object.rotationDegrees - wallDegrees).remainder(dividingBy: 90)
        #expect(abs(deviation) < 1e-6)
        #expect(object.center == sofa.center)
    }
}
