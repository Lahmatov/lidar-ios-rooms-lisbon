import Foundation
@testable import ScanSpaceKit

/// Fixed ids for hand-made plans, so failures are readable and plans compare equal.
enum RoomTestIDs {
    /// `00000000-0000-0000-0000-0000000000NN` for `number` in `0...255`.
    static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number))
    }

    static let room = id(1)
    static let northWall = id(10)
    static let eastWall = id(11)
    static let southWall = id(12)
    static let westWall = id(13)
    static let door = id(20)
    static let window = id(30)
    static let sofa = id(40)
}

extension FloorPlan {
    /// One rectangular room, 4 m along x and 3 m along z, with its corner at the origin:
    ///
    /// ```
    /// (0,0) ── north wall, window x 1.0…2.5 ── (4,0)
    ///   │                                         │
    /// west wall                               east wall
    ///   │   sofa 2.0 × 0.9 at (2.0, 2.5)          │
    /// (0,3) ── south wall, door x 0.5…1.4 ───── (4,3)
    /// ```
    ///
    /// Walls are 2.5 m high and 0.1 m thick. The door (0.9 × 2.0 m) is hinged at its
    /// start and swings to the left of start→end, i.e. into the room (−z). The window is
    /// 1.5 × 1.2 m with a 0.9 m sill. Floor area: 12 m².
    static func roomTestStudio() -> FloorPlan {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3),
        ]
        func wall(_ id: UUID, _ start: PlanPoint, _ end: PlanPoint) -> FloorPlan.Wall {
            FloorPlan.Wall(id: id, roomID: RoomTestIDs.room, start: start, end: end, thickness: 0.1, height: 2.5)
        }
        return FloorPlan(
            rooms: [FloorPlan.Room(id: RoomTestIDs.room, name: "Studio", polygon: corners)],
            walls: [
                wall(RoomTestIDs.northWall, corners[0], corners[1]),
                wall(RoomTestIDs.eastWall, corners[1], corners[2]),
                wall(RoomTestIDs.southWall, corners[2], corners[3]),
                wall(RoomTestIDs.westWall, corners[3], corners[0]),
            ],
            doors: [
                FloorPlan.Door(
                    id: RoomTestIDs.door,
                    wallID: RoomTestIDs.southWall,
                    start: PlanPoint(x: 0.5, z: 3),
                    end: PlanPoint(x: 1.4, z: 3),
                    height: 2.0,
                    swing: DoorSwing(hinge: .start, side: .left),
                    isOpen: false
                ),
            ],
            windows: [
                FloorPlan.Window(
                    id: RoomTestIDs.window,
                    wallID: RoomTestIDs.northWall,
                    start: PlanPoint(x: 1.0, z: 0),
                    end: PlanPoint(x: 2.5, z: 0),
                    height: 1.2,
                    sillHeight: 0.9
                ),
            ],
            objects: [
                FloorPlan.ExistingObject(
                    id: RoomTestIDs.sofa,
                    category: PlanObjectCategory.sofa,
                    roomID: RoomTestIDs.room,
                    center: PlanPoint(x: 2.0, z: 2.5),
                    width: 2.0,
                    depth: 0.9,
                    height: 0.8
                ),
            ]
        )
    }
}
