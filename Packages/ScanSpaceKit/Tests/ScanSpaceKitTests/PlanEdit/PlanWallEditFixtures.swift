import Foundation
import Testing
@testable import ScanSpaceKit

/// Hand-made plans and checks for the wall editor tests. Walls are 0.1 m thick and 2.5 m
/// high, doors 0.9 x 2.1 m. Every plan is free of `FloorPlanValidator` issues.
///
/// Every edit goes through `PlanEditEngine`, so the invariants are part of each test.
enum PlanWallEditFixtures {
    typealias Place = (x: Double, z: Double)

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
    static let secondPartition = RoomTestIDs.id(20)
    static let innerHorizontal = RoomTestIDs.id(21)
    static let innerVertical = RoomTestIDs.id(22)

    static let door = RoomTestIDs.id(30)
    static let window = RoomTestIDs.id(31)
    static let sofa = RoomTestIDs.id(40)
    static let table = RoomTestIDs.id(41)

    /// Ids for elements an operation adds.
    static let newWall = RoomTestIDs.id(100)
    static let newRoom = RoomTestIDs.id(101)
    /// Never the id of an element.
    static let missing = RoomTestIDs.id(200)

    // MARK: Elements

    static func point(_ place: Place) -> PlanPoint {
        PlanPoint(x: place.x, z: place.z)
    }

    static func wall(_ id: UUID, room: UUID?, from start: Place, to end: Place) -> FloorPlan.Wall {
        FloorPlan.Wall(id: id, roomID: room, start: point(start), end: point(end), thickness: 0.1, height: 2.5)
    }

    static func makeDoor(on wall: UUID, from start: Place, to end: Place) -> FloorPlan.Door {
        FloorPlan.Door(id: door, wallID: wall, start: point(start), end: point(end), height: 2.1)
    }

    static func outline(x: ClosedRange<Double>, z: ClosedRange<Double>) -> [PlanPoint] {
        [
            PlanPoint(x: x.lowerBound, z: z.lowerBound), PlanPoint(x: x.upperBound, z: z.lowerBound),
            PlanPoint(x: x.upperBound, z: z.upperBound), PlanPoint(x: x.lowerBound, z: z.upperBound),
        ]
    }

    // MARK: Plans

    /// One room, 4 m along x and 3 m along z, corner at the origin; the walls run clockwise
    /// on screen (north, east, south, west).
    static func rectangle(name: String = "Studio") -> FloorPlan {
        FloorPlan(
            rooms: [FloorPlan.Room(id: roomA, name: name, polygon: outline(x: 0...4, z: 0...3))],
            walls: [
                wall(northA, room: roomA, from: (0, 0), to: (4, 0)),
                wall(eastA, room: roomA, from: (4, 0), to: (4, 3)),
                wall(southA, room: roomA, from: (4, 3), to: (0, 3)),
                wall(westA, room: roomA, from: (0, 3), to: (0, 0)),
            ]
        )
    }

    /// 5 x 2 m along the top and 2 x 2 m below its left end: 14 m².
    static func lShape() -> FloorPlan {
        let corners: [Place] = [(0, 0), (5, 0), (5, 2), (2, 2), (2, 4), (0, 4)]
        return FloorPlan(
            rooms: [FloorPlan.Room(id: roomA, name: "Loft", polygon: corners.map { point($0) })],
            walls: [
                wall(northA, room: roomA, from: (0, 0), to: (5, 0)),
                wall(eastA, room: roomA, from: (5, 0), to: (5, 2)),
                wall(innerHorizontal, room: roomA, from: (5, 2), to: (2, 2)),
                wall(innerVertical, room: roomA, from: (2, 2), to: (2, 4)),
                wall(southA, room: roomA, from: (2, 4), to: (0, 4)),
                wall(westA, room: roomA, from: (0, 4), to: (0, 0)),
            ]
        )
    }

    /// Room A (4 x 3 m) and room B (`widthB` x 3 m) with one partition stored once, from
    /// (4, 0) to (4, 3), without a room. The door is 1.0 to 1.9 m along it.
    static func sharedPartition(widthB: Double = 3) -> FloorPlan {
        let right = 4 + widthB
        return FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomA, name: "Living", polygon: outline(x: 0...4, z: 0...3)),
                FloorPlan.Room(id: roomB, name: "Bedroom", polygon: outline(x: 4...right, z: 0...3)),
            ],
            walls: [
                wall(northA, room: roomA, from: (0, 0), to: (4, 0)),
                wall(southA, room: roomA, from: (4, 3), to: (0, 3)),
                wall(westA, room: roomA, from: (0, 3), to: (0, 0)),
                wall(partition, room: nil, from: (4, 0), to: (4, 3)),
                wall(northB, room: roomB, from: (4, 0), to: (right, 0)),
                wall(eastB, room: roomB, from: (right, 0), to: (right, 3)),
                wall(southB, room: roomB, from: (right, 3), to: (4, 3)),
            ],
            doors: [makeDoor(on: partition, from: (4, 1), to: (4, 1.9))],
            objects: [
                FloorPlan.ExistingObject(
                    id: sofa, category: PlanObjectCategory.sofa, roomID: roomB,
                    center: PlanPoint(x: 5.5, z: 2), width: 1, depth: 0.8, height: 0.8
                ),
            ]
        )
    }

    /// The same two rooms scanned one by one: the partition is `eastA` at x = 4 and `westB`
    /// at x = 4.1, running the other way. The door is stored on `eastA` only.
    static func twinPartition() -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomA, name: "Living", polygon: outline(x: 0...4, z: 0...3)),
                FloorPlan.Room(id: roomB, name: "Bedroom", polygon: outline(x: 4.1...7.1, z: 0...3)),
            ],
            walls: rectangle().walls + [
                wall(northB, room: roomB, from: (4.1, 0), to: (7.1, 0)),
                wall(eastB, room: roomB, from: (7.1, 0), to: (7.1, 3)),
                wall(southB, room: roomB, from: (7.1, 3), to: (4.1, 3)),
                wall(westB, room: roomB, from: (4.1, 3), to: (4.1, 0)),
            ],
            doors: [makeDoor(on: eastA, from: (4, 1), to: (4, 1.9))]
        )
    }

    /// A 4 x 6 m hall; behind its 6 m east wall lie two 2.9 x 3 m rooms, each with its own
    /// copy of the partition, and a wall between the two rooms.
    static func hallWithTwoRooms() -> FloorPlan {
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
                wall(partition, room: nil, from: (4.1, 3), to: (7, 3)),
            ]
        )
    }

    // MARK: Applying

    static func state(_ plan: FloorPlan, locking wallIDs: [UUID] = []) -> PlanEditState {
        let locks = wallIDs.compactMap { id in
            plan.wall(id: id).map { WallLengthLock(wallID: id, lengthMeters: $0.length) }
        }
        return PlanEditState(plan: plan, locks: locks)
    }

    /// The outcome of an edit that has to be accepted, after the checks every accepted edit
    /// must pass: a valid plan that survives its file, the same result when applied again, and
    /// the given floor areas (m²) in the surface measurement.
    @discardableResult
    static func accepted(
        _ operation: PlanWallOperation,
        in state: PlanEditState,
        areas: [UUID: Double],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> PlanEditOutcome {
        let engine = PlanEditEngine()
        let outcome = try engine.apply(.wall(operation), to: state).get()
        let again = try engine.apply(.wall(operation), to: state).get()
        let plan = outcome.state.plan
        let issues = FloorPlanValidator.issues(in: plan)
        let decoded = try FloorPlanCodec.decode(FloorPlanCodec.encode(plan))
        let report = SurfaceAreaEngine.measure(plan)

        #expect(outcome == again, "applying the edit twice differs", sourceLocation: sourceLocation)
        #expect(issues.isEmpty, sourceLocation: sourceLocation)
        #expect(decoded == plan, sourceLocation: sourceLocation)
        #expect(plan.rooms.count == areas.count, sourceLocation: sourceLocation)
        for (roomID, area) in areas {
            let measured = report.room(id: roomID)?.floorArea
            #expect(isClose(measured, area), "floor area \(String(describing: measured))", sourceLocation: sourceLocation)
        }
        return outcome
    }

    /// Why the edit is refused; `nil` when it is accepted.
    static func refusal(of operation: PlanWallOperation, in state: PlanEditState) -> PlanEditFailure? {
        switch PlanEditEngine().apply(.wall(operation), to: state) {
        case .success: return nil
        case .failure(let failure): return failure
        }
    }

    // MARK: Comparing

    static func isClose(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 1e-9
    }

    static func isClose(_ position: PlanPoint, _ expected: Place) -> Bool {
        abs(position.x - expected.x) < 1e-9 && abs(position.z - expected.z) < 1e-9
    }

    /// The wall runs from `start` to `end`.
    static func expectRuns(
        _ wallID: UUID, from start: Place, to end: Place, in plan: FloorPlan,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let wall = plan.wall(id: wallID)
        let matches = wall.map { isClose($0.start, start) && isClose($0.end, end) } ?? false
        #expect(matches, "wall \(String(describing: wall))", sourceLocation: sourceLocation)
    }

    /// The door, window or opening runs from `start` to `end`.
    static func expectLies(
        _ featureID: UUID, from start: Place, to end: Place, in plan: FloorPlan,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let feature = plan.wallFeatures.first { $0.id == featureID }
        let matches = feature.map { isClose($0.start, start) && isClose($0.end, end) } ?? false
        #expect(matches, "feature \(String(describing: feature))", sourceLocation: sourceLocation)
    }

    /// The room has exactly these corners in this order.
    static func expectOutline(
        of roomID: UUID, is expected: [Place], in plan: FloorPlan,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let polygon = plan.room(id: roomID)?.polygon ?? []
        let matches = polygon.count == expected.count
            && zip(polygon, expected).allSatisfy { corner, place in isClose(corner, place) }
        #expect(matches, "outline \(polygon)", sourceLocation: sourceLocation)
    }

    /// The room has exactly these corners, whichever comes first.
    static func expectCorners(
        of roomID: UUID, are expected: [Place], in plan: FloorPlan,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let polygon = plan.room(id: roomID)?.polygon ?? []
        let matches = polygon.count == expected.count
            && expected.allSatisfy { place in polygon.contains { isClose($0, place) } }
        #expect(matches, "outline \(polygon)", sourceLocation: sourceLocation)
    }

    /// The walls a door, window or opening goes through.
    static func wallsCut(by featureID: UUID, in plan: FloorPlan) -> Set<UUID> {
        guard let feature = plan.wallFeatures.first(where: { $0.id == featureID }) else { return [] }
        return Set(plan.wallsCut(by: feature, wallID: feature.wallID).map(\.id))
    }

    static func ids(of plan: FloorPlan) -> [UUID] {
        plan.rooms.map(\.id) + plan.walls.map(\.id) + plan.wallFeatures.map(\.id) + plan.objects.map(\.id)
    }
}
