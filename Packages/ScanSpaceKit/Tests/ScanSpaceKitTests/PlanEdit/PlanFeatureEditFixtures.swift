import Foundation
@testable import ScanSpaceKit

/// Plans for the feature editing, snapping and hit testing tests. One room of 4 m x 3 m,
/// walls 0.2 m thick and 2.5 m high. `south` and `east` run with growing coordinates,
/// `north` and `west` run backwards.
enum PlanFeatureFixtures {
    static let roomID = id(1)
    static let south = id(11)
    static let east = id(12)
    static let north = id(13)
    static let west = id(14)
    static let partitionCopy = id(15)
    static let extra = id(16)
    static let otherExtra = id(17)
    static let door = id(21)
    static let window = id(22)
    static let opening = id(23)
    static let added = id(31)

    static func id(_ number: Int) -> UUID {
        let digits = String(number)
        let padding = String(repeating: "0", count: 12 - digits.count)
        return UUID(uuidString: "00000000-0000-0000-0000-" + padding + digits) ?? UUID()
    }

    static func point(_ x: Double, _ z: Double) -> PlanPoint {
        PlanPoint(x: x, z: z)
    }

    static func wall(_ id: UUID, _ start: PlanPoint, _ end: PlanPoint, roomID: UUID? = nil) -> FloorPlan.Wall {
        FloorPlan.Wall(id: id, roomID: roomID, start: start, end: end, thickness: 0.2, height: 2.5)
    }

    static func room() -> FloorPlan {
        FloorPlan(
            rooms: [FloorPlan.Room(
                id: roomID, name: "Study",
                polygon: [point(0, 0), point(4, 0), point(4, 3), point(0, 3)]
            )],
            walls: [
                wall(south, point(0, 0), point(4, 0), roomID: roomID),
                wall(east, point(4, 0), point(4, 3), roomID: roomID),
                wall(north, point(4, 3), point(0, 3), roomID: roomID),
                wall(west, point(0, 3), point(0, 0), roomID: roomID),
            ]
        )
    }

    /// The room with the east wall scanned a second time from the other side.
    static func twinPartition() -> FloorPlan {
        var plan = room()
        plan.walls.append(wall(partitionCopy, point(4.1, 3), point(4.1, 0)))
        return plan
    }

    static func distance(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        PlanGeometry.distance(a, b)
    }
}
