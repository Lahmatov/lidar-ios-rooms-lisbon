import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Floor plans are turned onto their main wall direction")
struct FloorPlanAxisAlignerTests {
    private static let turnDegrees: Double = 37
    private let sofaID = RoomTestIDs.id(140)

    /// A 4 × 3 m room turned by 37°, with a door in its first wall and a sofa parallel to it.
    private func tiltedPlan() -> FloorPlan {
        let pivot = PlanPoint(x: 1, z: 1)
        let corners = scanTunePlanRectangleCorners(width: 4, depth: 3).map {
            scanTunePlanRotated($0, about: pivot, degrees: Self.turnDegrees)
        }
        let walls = scanTunePlanPolygonWalls(corners: corners)
        let door = FloorPlan.Door(
            id: RoomTestIDs.id(100), wallID: walls[0].id,
            start: PlanGeometry.point(atFraction: 0.25, from: walls[0].start, to: walls[0].end),
            end: PlanGeometry.point(atFraction: 0.5, from: walls[0].start, to: walls[0].end),
            height: 2.0
        )
        let sofa = FloorPlan.ExistingObject(
            id: sofaID, category: PlanObjectCategory.sofa, roomID: scanTunePlanRoomID,
            center: scanTunePlanRotated(PlanPoint(x: 2, z: 1.5), about: pivot, degrees: Self.turnDegrees),
            width: 2, depth: 0.9, height: 0.8, rotationDegrees: -Self.turnDegrees
        )
        return FloorPlan(
            rooms: [FloorPlan.Room(id: scanTunePlanRoomID, name: "Studio", polygon: corners)],
            walls: walls,
            doors: [door],
            objects: [sofa]
        )
    }

    private func isAxisAligned(_ wall: FloorPlan.Wall, tolerance: Double) -> Bool {
        let direction = scanTunePlanDirection(wall)
        return Swift.min(abs(direction.x), abs(direction.z)) <= tolerance
    }

    @Test("a room scanned at 37° ends up along the axes with the same sizes and ids")
    func tiltedRoomIsTurned() throws {
        let plan = tiltedPlan()

        let aligned = FloorPlanAxisAligner.aligned(plan)

        #expect(aligned.walls.map(\.id) == plan.walls.map(\.id))
        for (before, after) in zip(plan.walls, aligned.walls) {
            #expect(isAxisAligned(after, tolerance: 1e-6))
            #expect(abs(before.length - after.length) < 1e-9)
        }
        let polygon = try #require(aligned.rooms.first?.polygon)
        #expect(abs(PlanGeometry.area(of: polygon) - 12) < 1e-6)
        let door = try #require(aligned.doors.first)
        let doorWall = try #require(door.wallID.flatMap { aligned.wall(id: $0) })
        #expect(scanTunePlanLiesOnWall(door, doorWall, tolerance: 1e-6))
        #expect(abs(door.width - 1) < 1e-9)
    }

    @Test("scanned furniture turns with the room and keeps its place in it")
    func objectsTurnAlong() throws {
        let aligned = FloorPlanAxisAligner.aligned(tiltedPlan())

        let sofa = try #require(aligned.objects.first { $0.id == sofaID })
        #expect(abs(sofa.rotationDegrees) < 1e-6)
        let bounds = try #require(aligned.bounds)
        #expect(scanTunePlanIsClose(sofa.center, bounds.center, tolerance: 1e-6))
    }

    @Test("an aligned plan and an empty one do not change")
    func alignedPlanIsUnchanged() {
        let studio = FloorPlan.roomTestStudio()
        #expect(FloorPlanAxisAligner.aligned(studio) == studio)
        #expect(FloorPlanAxisAligner.mainRotationDegrees(of: studio) == 0)
        #expect(FloorPlanAxisAligner.aligned(.empty) == .empty)
    }

    @Test("the main rotation is that of an item parallel to the walls")
    func mainRotation() {
        let degrees = FloorPlanAxisAligner.mainRotationDegrees(of: tiltedPlan())
        #expect(abs(degrees + Self.turnDegrees) < 1e-6)
    }

    @Test("the default mapping of a captured room gives walls along the axes")
    func defaultMappingAligns() {
        let corners = scanTunePlanRectangleCorners(width: 4, depth: 3).map {
            scanTunePlanRotated($0, about: .zero, degrees: Self.turnDegrees)
        }
        let surfaces = corners.indices.map { index in
            RoomMapperTestSupport.wall(
                RoomTestIDs.id(101 + UInt8(index)), from: corners[index], to: corners[(index + 1) % corners.count]
            )
        }

        let plan = RoomCaptureViewModel.defaultMakeFloorPlan(CapturedStructureDTO(surfaces: surfaces))

        #expect(plan.walls.count == 4)
        for wall in plan.walls {
            #expect(isAxisAligned(wall, tolerance: 1e-4))
        }
    }
}
