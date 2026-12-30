import Foundation
@testable import ScanSpaceKit

/// Hand-made plans for the surface area tests. Walls are 0.1 m thick and 2.5 m high
/// unless a test says otherwise. All builders return plans without `FloorPlanValidator`
/// issues; tests that need a broken plan break one of them.
enum AreaPlanFixtures {
    static let roomA = RoomTestIDs.id(1)
    static let roomB = RoomTestIDs.id(2)
    static let roomC = RoomTestIDs.id(3)

    static let northA = RoomTestIDs.id(10)
    static let eastA = RoomTestIDs.id(11)
    static let southA = RoomTestIDs.id(12)
    static let westA = RoomTestIDs.id(13)
    static let northB = RoomTestIDs.id(14)
    static let eastB = RoomTestIDs.id(15)
    static let southB = RoomTestIDs.id(16)
    static let westB = RoomTestIDs.id(17)
    static let westC = RoomTestIDs.id(18)
    static let partition = RoomTestIDs.id(19)
    static let extraWall = RoomTestIDs.id(20)

    static let door = RoomTestIDs.id(30)
    static let secondDoor = RoomTestIDs.id(31)
    static let window = RoomTestIDs.id(32)
    static let opening = RoomTestIDs.id(33)
    /// Never the id of an element.
    static let missing = RoomTestIDs.id(200)

    // MARK: Comparing

    static func isClose(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-9
    }

    /// Compares all four edges.
    static func isClose(_ rect: SurfaceRect?, x: ClosedRange<Double>, y: ClosedRange<Double>) -> Bool {
        guard let rect else { return false }
        return isClose(rect.minX, x.lowerBound) && isClose(rect.maxX, x.upperBound)
            && isClose(rect.minY, y.lowerBound) && isClose(rect.maxY, y.upperBound)
    }

    // MARK: Elements

    static func wall(
        _ id: UUID,
        room: UUID?,
        from start: (Double, Double),
        to end: (Double, Double),
        height: Double = 2.5
    ) -> FloorPlan.Wall {
        FloorPlan.Wall(
            id: id, roomID: room,
            start: PlanPoint(x: start.0, z: start.1), end: PlanPoint(x: end.0, z: end.1),
            thickness: 0.1, height: height
        )
    }

    /// 2.1 m high.
    static func makeDoor(
        _ id: UUID = door,
        wall: UUID?,
        from start: (Double, Double),
        to end: (Double, Double)
    ) -> FloorPlan.Door {
        FloorPlan.Door(
            id: id, wallID: wall,
            start: PlanPoint(x: start.0, z: start.1), end: PlanPoint(x: end.0, z: end.1), height: 2.1
        )
    }

    static func makeWindow(
        _ id: UUID = window,
        wall: UUID?,
        from start: (Double, Double),
        to end: (Double, Double),
        height: Double,
        sill: Double
    ) -> FloorPlan.Window {
        FloorPlan.Window(
            id: id, wallID: wall,
            start: PlanPoint(x: start.0, z: start.1), end: PlanPoint(x: end.0, z: end.1),
            height: height, sillHeight: sill
        )
    }

    /// An axis-aligned outline, clockwise on screen from the top left corner.
    static func outline(x: ClosedRange<Double>, z: ClosedRange<Double>) -> [PlanPoint] {
        [
            PlanPoint(x: x.lowerBound, z: z.lowerBound), PlanPoint(x: x.upperBound, z: z.lowerBound),
            PlanPoint(x: x.upperBound, z: z.upperBound), PlanPoint(x: x.lowerBound, z: z.upperBound),
        ]
    }

    // MARK: Plans

    /// One room, 4 m along x and 3 m along z, corner at the origin. The walls run
    /// clockwise on screen, so the room is on the `.right` of each.
    static func rectangle() -> FloorPlan {
        FloorPlan(
            rooms: [FloorPlan.Room(id: roomA, name: "Studio", polygon: outline(x: 0...4, z: 0...3))],
            walls: [
                wall(northA, room: roomA, from: (0, 0), to: (4, 0)),
                wall(eastA, room: roomA, from: (4, 0), to: (4, 3)),
                wall(southA, room: roomA, from: (4, 3), to: (0, 3)),
                wall(westA, room: roomA, from: (0, 3), to: (0, 0)),
            ]
        )
    }

    /// `rectangle()` without its walls.
    static func rectangleWithoutWalls() -> FloorPlan {
        FloorPlan(rooms: rectangle().rooms)
    }

    /// Room A (4 x 3 m) and room B (3 x 3 m) with one partition stored once, from (4, 0)
    /// to (4, 3), without a room: A is on its `.right`, B on its `.left`. A 0.9 x 2.1 m
    /// door is 1.0 to 1.9 m along it.
    static func sharedPartition() -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomA, name: "Living", polygon: outline(x: 0...4, z: 0...3)),
                FloorPlan.Room(id: roomB, name: "Bedroom", polygon: outline(x: 4...7, z: 0...3)),
            ],
            walls: [
                wall(northA, room: roomA, from: (0, 0), to: (4, 0)),
                wall(southA, room: roomA, from: (4, 3), to: (0, 3)),
                wall(westA, room: roomA, from: (0, 3), to: (0, 0)),
                wall(partition, room: nil, from: (4, 0), to: (4, 3)),
                wall(northB, room: roomB, from: (4, 0), to: (7, 0)),
                wall(eastB, room: roomB, from: (7, 0), to: (7, 3)),
                wall(southB, room: roomB, from: (7, 3), to: (4, 3)),
            ],
            doors: [makeDoor(wall: partition, from: (4, 1), to: (4, 1.9))]
        )
    }

    /// The same two rooms scanned one by one: the partition is `eastA` at x = 4 and
    /// `westB` at x = `4 + gap` (running the other way), each with its own room on its
    /// `.right`. The door is stored on `eastA` only.
    static func twoCopies(gap: Double = 0.1) -> FloorPlan {
        let left = 4 + gap
        return FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomA, name: "Living", polygon: outline(x: 0...4, z: 0...3)),
                FloorPlan.Room(id: roomB, name: "Bedroom", polygon: outline(x: left...(left + 3), z: 0...3)),
            ],
            walls: rectangle().walls + [
                wall(northB, room: roomB, from: (left, 0), to: (left + 3, 0)),
                wall(eastB, room: roomB, from: (left + 3, 0), to: (left + 3, 3)),
                wall(southB, room: roomB, from: (left + 3, 3), to: (left, 3)),
                wall(westB, room: roomB, from: (left, 3), to: (left, 0)),
            ],
            doors: [makeDoor(wall: eastA, from: (4, 1), to: (4, 1.9))]
        )
    }

    /// Room A is 4 x 6 m; behind its 6 m east wall lie room B (z 0...3) and room C
    /// (z 3...6), each with its own 3 m copy of the partition.
    static func longWallBehindTwoRooms() -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomA, name: "Hall", polygon: outline(x: 0...4, z: 0...6)),
                FloorPlan.Room(id: roomB, name: "Bedroom", polygon: outline(x: 4.1...7, z: 0...3)),
                FloorPlan.Room(id: roomC, name: "Office", polygon: outline(x: 4.1...7, z: 3...6)),
            ],
            walls: [
                wall(eastA, room: roomA, from: (4, 0), to: (4, 6)),
                wall(westB, room: roomB, from: (4.1, 3), to: (4.1, 0)),
                wall(westC, room: roomC, from: (4.1, 6), to: (4.1, 3)),
            ]
        )
    }
}
