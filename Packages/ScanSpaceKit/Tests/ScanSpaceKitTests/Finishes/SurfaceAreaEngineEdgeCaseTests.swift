import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("SurfaceAreaEngine: edge cases")
struct SurfaceAreaEngineEdgeCaseTests {
    private typealias Fixtures = AreaPlanFixtures

    // MARK: Walls without a room

    @Test("a free-standing wall inside a room has two faces in it", arguments: [nil, AreaPlanFixtures.roomA] as [UUID?])
    func wallInsideRoom(roomID: UUID?) throws {
        var plan = Fixtures.rectangle()
        plan.walls.append(Fixtures.wall(Fixtures.extraWall, room: roomID, from: (1, 1.5), to: (3, 1.5)))

        let report = SurfaceAreaEngine.measure(plan)
        let room = try #require(report.room(id: Fixtures.roomA))
        let addedRefs = Array(room.faces.map { $0.face }.suffix(2))
        let expectedRefs: [WallFaceRef] = [
            .wall(id: Fixtures.extraWall, side: .left), .wall(id: Fixtures.extraWall, side: .right),
        ]

        #expect(report.rooms.count == 1)
        #expect(addedRefs == expectedRefs)
        // 35 + 2 x (2 x 2.5) = 45.
        #expect(Fixtures.isClose(room.wallGrossArea, 45))
    }

    @Test("walls outside every room form their own group", arguments: [nil, AreaPlanFixtures.missing] as [UUID?])
    func wallOutsideRooms(roomID: UUID?) throws {
        var plan = Fixtures.rectangle()
        plan.walls.append(Fixtures.wall(Fixtures.extraWall, room: roomID, from: (10, 0), to: (12, 0)))
        plan.windows = [
            Fixtures.makeWindow(wall: Fixtures.extraWall, from: (10.5, 0), to: (11.5, 0), height: 1, sill: 1),
        ]

        let report = SurfaceAreaEngine.measure(plan)
        let group = try #require(report.rooms.last)

        #expect(report.rooms.count == 2)
        #expect(group.roomID == nil)
        #expect(group.name == "Other walls")
        #expect(group.faces.map { $0.face } == [WallFaceRef.wall(id: Fixtures.extraWall, side: .right)])
        #expect(group.floorArea == 0.0)
        #expect(Fixtures.isClose(group.perimeter, 2))
        #expect(!group.usesAssumedHeight)
        // 2 x 2.5 - 1 = 4.
        #expect(Fixtures.isClose(group.wallNetArea(policy: .deductAll), 4))
    }

    @Test("a wall that sees no room belongs to the room it names")
    func distantWall() {
        var plan = Fixtures.rectangle()
        // 1 m north of the room; the room is on its right, then on its left.
        plan.walls[0] = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, -1), to: (4, -1))
        let onRight = SurfaceAreaEngine.measure(plan)
        plan.walls[0] = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (4, -1), to: (0, -1))
        let onLeft = SurfaceAreaEngine.measure(plan)

        #expect(onRight.rooms.count == 1)
        #expect(onRight.face(WallFaceRef.wall(id: Fixtures.northA, side: .right))?.roomID == Fixtures.roomA)
        #expect(onRight.face(WallFaceRef.wall(id: Fixtures.northA, side: .left)) == nil)
        #expect(onLeft.face(WallFaceRef.wall(id: Fixtures.northA, side: .left))?.roomID == Fixtures.roomA)
        #expect(onLeft.face(WallFaceRef.wall(id: Fixtures.northA, side: .right)) == nil)
    }

    @Test("a room beside one end of a long wall gets only that part")
    func roomBesideOneEnd() throws {
        // The wall runs from z = 0 to 8; the room only lies beside its first 3 m.
        let plan = FloorPlan(
            rooms: Fixtures.rectangle().rooms,
            walls: [Fixtures.wall(Fixtures.eastA, room: nil, from: (4, 0), to: (4, 8))]
        )

        let report = SurfaceAreaEngine.measure(plan)

        #expect(report.rooms.count == 1)
        let face = try #require(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))
        #expect(face.roomID == Fixtures.roomA)
        #expect(Fixtures.isClose(face.length, 3))
    }

    @Test("where outlines overlap the wall's own room wins")
    func overlappingOutlines() {
        var plan = Fixtures.rectangle()
        plan.rooms.insert(
            FloorPlan.Room(id: Fixtures.roomB, name: "Copy", polygon: Fixtures.outline(x: 0...4, z: 0...3)), at: 0
        )

        let report = SurfaceAreaEngine.measure(plan)
        let ownFaces = report.room(id: Fixtures.roomA)?.faces.map { $0.isHeightAssumed }

        #expect(ownFaces == [false, false, false, false])
        #expect(report.room(id: Fixtures.roomB)?.usesAssumedHeight == true)
    }

    // MARK: Rooms without walls

    @Test("a room without walls uses its edges and the assumed height")
    func roomWithoutWalls() throws {
        var plan = Fixtures.rectangleWithoutWalls()
        plan.windows = [Fixtures.makeWindow(wall: nil, from: (1, 0), to: (2, 0), height: 1, sill: 1)]
        plan.doors = [Fixtures.makeDoor(wall: Fixtures.missing, from: (0.5, 3.1), to: (1.4, 3.1))]

        let report = SurfaceAreaEngine.measure(plan, options: SurfaceMeasureOptions(assumedWallHeight: 2.7))
        let room = try #require(report.rooms.first)
        let faceRefs = room.faces.map { $0.face }
        let expectedRefs = (0..<4).map { WallFaceRef.roomEdge(roomID: Fixtures.roomA, index: $0) }
        let assumed = room.faces.filter { $0.isHeightAssumed }

        #expect(report.rooms.count == 1)
        #expect(room.usesAssumedHeight)
        #expect(assumed.count == 4)
        #expect(faceRefs == expectedRefs)
        // 14 x 2.7 = 37.8.
        #expect(Fixtures.isClose(room.wallGrossArea, 37.8))
        #expect(Fixtures.isClose(room.ceilingHeight, 2.7))
        #expect(room.faces.map { $0.openings.count } == [1, 0, 1, 0])
        #expect(Fixtures.isClose(room.faces.first?.openings.first?.rect, x: 1...2, y: 1...2))
        #expect(Fixtures.isClose(room.skirtingRun, 13.1))
    }

    @Test("a neighbour's door also cuts the edge of a room without walls")
    func neighboursDoor() {
        var plan = Fixtures.rectangle()
        plan.rooms.append(
            FloorPlan.Room(id: Fixtures.roomB, name: "Hall", polygon: Fixtures.outline(x: 4.2...7.2, z: 0...3))
        )
        plan.doors = [Fixtures.makeDoor(wall: Fixtures.eastA, from: (4, 1), to: (4, 1.9))]

        let hall = SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomB)
        let last = hall?.faces.last

        // Edge 3 runs from (4.2, 3) to (4.2, 0).
        #expect(hall?.usesAssumedHeight == true)
        #expect(last?.face == WallFaceRef.roomEdge(roomID: Fixtures.roomB, index: 3))
        #expect(Fixtures.isClose(last?.openings.first?.rect, x: 1.1...2, y: 0...2.1))
        #expect(hall?.faces.map { $0.openings.count } == [0, 0, 0, 1])
    }

    @Test(
        "an unusable assumed height is moved into the allowed range",
        arguments: [(Double.nan, 2.5), (Double.infinity, 2.5), (-1.0, 1.5), (100.0, 6.0)]
    )
    func assumedHeight(option: Double, expected: Double) {
        let report = SurfaceAreaEngine.measure(
            Fixtures.rectangleWithoutWalls(), options: SurfaceMeasureOptions(assumedWallHeight: option)
        )

        #expect(Fixtures.isClose(report.rooms.first?.ceilingHeight, expected))
    }

    // MARK: Damaged plans

    @Test("a repeated corner leaves out the empty edge and keeps the indices")
    func repeatedCorner() {
        var plan = Fixtures.rectangleWithoutWalls()
        plan.rooms[0].polygon.insert(PlanPoint(x: 4, z: 0), at: 1)

        let room = SurfaceAreaEngine.measure(plan).rooms.first
        let expected = [0, 2, 3, 4].map { WallFaceRef.roomEdge(roomID: Fixtures.roomA, index: $0) }

        #expect(room?.faces.map { $0.face } == expected)
        #expect(Fixtures.isClose(room?.perimeter, 14))
    }

    @Test("degenerate outlines measure zero and have no edges")
    func degenerateOutlines() {
        let outlines: [[PlanPoint]] = [
            [],
            [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0)],
            [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 4, z: 0)],
            [PlanPoint(x: 0, z: 0), PlanPoint(x: Double.nan, z: 0), PlanPoint(x: 4, z: 3)],
            [PlanPoint(x: 0, z: 0), PlanPoint(x: 1e200, z: 0), PlanPoint(x: 0, z: 1e200)],
        ]
        for outline in outlines {
            let plan = FloorPlan(rooms: [FloorPlan.Room(id: Fixtures.roomA, name: "", polygon: outline)])
            let room = SurfaceAreaEngine.measure(plan).rooms.first

            #expect(room == RoomSurfaceMeasurement(
                roomID: Fixtures.roomA, name: "Room 1", floorArea: 0, perimeter: 0, faces: []
            ))
        }
    }

    @Test("walls that name a room without an outline stay its faces")
    func wallsOfDegenerateRoom() throws {
        var plan = Fixtures.rectangle()
        plan.rooms[0].polygon = []

        let report = SurfaceAreaEngine.measure(plan)
        let room = try #require(report.rooms.first)

        #expect(report.rooms.count == 1)
        #expect(room.floorArea == 0.0)
        #expect(room.faces.count == 4)
        #expect(Fixtures.isClose(room.wallGrossArea, 35))
    }

    @Test("unusable walls and features are skipped")
    func unusableElements() {
        var plan = Fixtures.rectangle()
        plan.walls += [
            Fixtures.wall(RoomTestIDs.id(100), room: Fixtures.roomA, from: (Double.nan, 0), to: (4, 0)),
            Fixtures.wall(RoomTestIDs.id(101), room: Fixtures.roomA, from: (1, 1), to: (1, 1)),
            Fixtures.wall(RoomTestIDs.id(102), room: Fixtures.roomA, from: (1, 1), to: (2, 1), height: 0),
            Fixtures.wall(RoomTestIDs.id(103), room: Fixtures.roomA, from: (1, 1), to: (2, 1), height: Double.infinity),
        ]
        let north = Fixtures.northA
        plan.windows = [
            Fixtures.makeWindow(RoomTestIDs.id(110), wall: north, from: (Double.nan, 0), to: (2, 0), height: 1, sill: 1),
            Fixtures.makeWindow(RoomTestIDs.id(111), wall: north, from: (1, 0), to: (1, 0), height: 1, sill: 1),
            Fixtures.makeWindow(RoomTestIDs.id(112), wall: north, from: (1, 0), to: (2, 0), height: -1, sill: 1),
            Fixtures.makeWindow(RoomTestIDs.id(113), wall: north, from: (1, 0), to: (2, 0), height: 1, sill: Double.nan),
        ]

        #expect(SurfaceAreaEngine.measure(plan) == SurfaceAreaEngine.measure(Fixtures.rectangle()))
    }

    @Test("a wall with an unusable thickness is still measured", arguments: [Double.nan, -1.0, 0.0])
    func unusableThickness(thickness: Double) {
        var plan = Fixtures.rectangle()
        plan.walls[0].thickness = thickness

        #expect(SurfaceAreaEngine.measure(plan) == SurfaceAreaEngine.measure(Fixtures.rectangle()))
    }

    @Test("elements that repeat an id are skipped, so every face is unique")
    func repeatedIDs() throws {
        var plan = Fixtures.rectangle()
        plan.rooms.append(plan.rooms[0])
        plan.walls.append(Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, 1), to: (4, 1)))
        let window = Fixtures.makeWindow(wall: Fixtures.northA, from: (1, 0), to: (2, 0), height: 1, sill: 1)
        plan.windows = [window, window]

        let report = SurfaceAreaEngine.measure(plan)
        let face = try #require(report.face(WallFaceRef.wall(id: Fixtures.northA, side: .right)))

        #expect(report.rooms.count == 1)
        #expect(report.rooms.first?.faces.count == 4)
        #expect(face.openings.count == 1)
    }

    // MARK: Bounded work

    @Test("a face keeps a bounded number of openings")
    func boundedOpenings() throws {
        var plan = Fixtures.rectangle()
        plan.windows = (0..<300).map { _ in
            Fixtures.makeWindow(UUID(), wall: Fixtures.northA, from: (1, 0), to: (2, 0), height: 1, sill: 1)
        }

        let face = try #require(SurfaceAreaEngine.measure(plan).face(WallFaceRef.wall(id: Fixtures.northA, side: .right)))

        #expect(face.openings.count == SurfaceAreaEngine.maximumOpeningsPerFace)
        #expect(Fixtures.isClose(face.allOpeningsArea, 1))
    }

    @Test("a hostile plan above the check limit uses the stored ids only")
    func hostilePlan() throws {
        // 1100 x 1100 pairs are above the limit of 1 000 000: no twin search, and features
        // only cut the wall they name.
        let count = 1_100
        let northA = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, 0), to: (4, 0))
        var plan = Fixtures.rectangleWithoutWalls()
        plan.walls = [northA] + (1..<count).map { _ in
            Fixtures.wall(UUID(), room: Fixtures.roomA, from: (0, 0), to: (4, 0))
        }
        plan.windows = [Fixtures.makeWindow(wall: Fixtures.northA, from: (1, 0), to: (2, 0), height: 1, sill: 1)]
            + (1..<count).map { _ in
                Fixtures.makeWindow(UUID(), wall: nil, from: (1, 0), to: (2, 0), height: 1, sill: 1)
            }

        let room = try #require(SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomA))
        let cutFaces = room.faces.filter { !$0.openings.isEmpty }

        #expect(count * count > SurfaceAreaEngine.maximumPairChecks)
        #expect(room.faces.count == count)
        #expect(cutFaces.map { $0.face } == [WallFaceRef.wall(id: Fixtures.northA, side: .right)])
    }
}
