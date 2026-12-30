import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("SurfaceAreaEngine: walls between rooms")
struct SurfaceAreaEngineSharedWallTests {
    private typealias Fixtures = AreaPlanFixtures

    private func faceRefs(_ report: PlanSurfaceReport, room id: UUID) -> [WallFaceRef] {
        report.room(id: id)?.faces.map { $0.face } ?? []
    }

    // MARK: Stored once

    @Test("a partition stored once is a face of both rooms, with the door in each")
    func sharedPartition() throws {
        let report = SurfaceAreaEngine.measure(Fixtures.sharedPartition())
        let sideA = try #require(report.face(WallFaceRef.wall(id: Fixtures.partition, side: .right)))
        let sideB = try #require(report.face(WallFaceRef.wall(id: Fixtures.partition, side: .left)))
        let living = try #require(report.room(id: Fixtures.roomA))
        let bedroom = try #require(report.room(id: Fixtures.roomB))

        #expect(report.rooms.map { $0.roomID } == [Fixtures.roomA, Fixtures.roomB])
        #expect(sideA.roomID == Fixtures.roomA)
        #expect(sideB.roomID == Fixtures.roomB)
        #expect(living.faces.count == 4)
        #expect(bedroom.faces.count == 4)
        // 0.9 x 2.1 = 1.89 on each side; 3 x 2.5 - 1.89 = 5.61.
        for face in [sideA, sideB] {
            #expect(Fixtures.isClose(face.openings.first?.rect, x: 1...1.9, y: 0...2.1))
            #expect(Fixtures.isClose(face.allOpeningsArea, 1.89))
            #expect(Fixtures.isClose(face.fullyDeductedArea, 5.61))
        }
        // 14 - 0.9 and 2 x (3 + 3) - 0.9.
        #expect(Fixtures.isClose(living.skirtingRun, 13.1))
        #expect(Fixtures.isClose(bedroom.skirtingRun, 11.1))
    }

    @Test("the partition's room id does not take the other room's face away")
    func partitionWithRoomID() {
        var plan = Fixtures.sharedPartition()
        plan.walls[3].roomID = Fixtures.roomB

        let report = SurfaceAreaEngine.measure(plan)

        #expect(report == SurfaceAreaEngine.measure(Fixtures.sharedPartition()))
    }

    // MARK: Stored twice

    @Test("a partition stored as two copies has one face per copy, each with the door once")
    func twoCopies() throws {
        let report = SurfaceAreaEngine.measure(Fixtures.twoCopies())
        let sideA = try #require(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))
        let sideB = try #require(report.face(WallFaceRef.wall(id: Fixtures.westB, side: .right)))

        #expect(report.rooms.count == 2)
        #expect(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .left)) == nil)
        #expect(report.face(WallFaceRef.wall(id: Fixtures.westB, side: .left)) == nil)
        #expect(sideA.roomID == Fixtures.roomA)
        #expect(sideB.roomID == Fixtures.roomB)
        // The copy of room B starts at z = 3: 3 - 1.9 = 1.1 to 3 - 1 = 2.
        #expect(sideA.openings.map { $0.id } == [Fixtures.door])
        #expect(sideB.openings.map { $0.id } == [Fixtures.door])
        #expect(Fixtures.isClose(sideA.openings.first?.rect, x: 1...1.9, y: 0...2.1))
        #expect(Fixtures.isClose(sideB.openings.first?.rect, x: 1.1...2, y: 0...2.1))
        #expect(Fixtures.isClose(sideA.allOpeningsArea, 1.89))
        #expect(Fixtures.isClose(sideB.allOpeningsArea, 1.89))
    }

    @Test(
        "copies without room ids still hide their inner sides",
        arguments: [[0, 1, 2, 3, 4, 5, 6, 7], [1], [7]]
    )
    func copiesWithoutRoomIDs(cleared: [Int]) {
        var plan = Fixtures.twoCopies()
        for index in cleared { plan.walls[index].roomID = nil }

        let report = SurfaceAreaEngine.measure(plan)

        #expect(report == SurfaceAreaEngine.measure(Fixtures.twoCopies()))
    }

    @Test("copies that lie on each other or swapped places keep one face per room", arguments: [0.0, 0.005, -0.04])
    func driftedCopies(gap: Double) {
        let report = SurfaceAreaEngine.measure(Fixtures.twoCopies(gap: gap))

        #expect(faceRefs(report, room: Fixtures.roomA).count == 4)
        #expect(faceRefs(report, room: Fixtures.roomB).count == 4)
        #expect(faceRefs(report, room: Fixtures.roomA).contains(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))
        #expect(faceRefs(report, room: Fixtures.roomB).contains(WallFaceRef.wall(id: Fixtures.westB, side: .right)))
    }

    @Test("copies on one line without room ids: the first one has both faces")
    func coincidentCopiesWithoutRoomIDs() {
        var plan = Fixtures.twoCopies(gap: 0)
        for index in plan.walls.indices { plan.walls[index].roomID = nil }

        let report = SurfaceAreaEngine.measure(plan)

        #expect(faceRefs(report, room: Fixtures.roomA).count == 4)
        #expect(faceRefs(report, room: Fixtures.roomB).count == 4)
        #expect(faceRefs(report, room: Fixtures.roomA).contains(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))
        #expect(faceRefs(report, room: Fixtures.roomB).contains(WallFaceRef.wall(id: Fixtures.eastA, side: .left)))
    }

    @Test("a wall repeated in the same room counts once")
    func repeatedWall() {
        var plan = Fixtures.rectangle()
        plan.walls.append(Fixtures.wall(Fixtures.extraWall, room: Fixtures.roomA, from: (0, 0), to: (4, 0)))

        let report = SurfaceAreaEngine.measure(plan)

        #expect(report == SurfaceAreaEngine.measure(Fixtures.rectangle()))
    }

    @Test("a long wall with two rooms behind it has no face inside the partition")
    func longWall() {
        let report = SurfaceAreaEngine.measure(Fixtures.longWallBehindTwoRooms())

        #expect(faceRefs(report, room: Fixtures.roomA) == [WallFaceRef.wall(id: Fixtures.eastA, side: .right)])
        #expect(faceRefs(report, room: Fixtures.roomB) == [WallFaceRef.wall(id: Fixtures.westB, side: .right)])
        #expect(faceRefs(report, room: Fixtures.roomC) == [WallFaceRef.wall(id: Fixtures.westC, side: .right)])
    }

    // MARK: One door, two features

    @Test("two features for one door on the same wall are deducted as their union")
    func doorStoredTwiceOnOneWall() throws {
        var plan = Fixtures.sharedPartition()
        plan.doors.append(
            Fixtures.makeDoor(Fixtures.secondDoor, wall: Fixtures.partition, from: (4, 1.92), to: (4, 1.02))
        )

        let face = try #require(SurfaceAreaEngine.measure(plan).face(WallFaceRef.wall(id: Fixtures.partition, side: .right)))

        // 1.0...1.92 is 0.92 m: 0.92 x 2.1 = 1.932, not 2 x 1.89 = 3.78.
        #expect(face.openings.count == 2)
        #expect(Fixtures.isClose(face.allOpeningsArea, 1.932))
        #expect(Fixtures.isClose(face.floorLevelOpeningsWidth, 0.92))
    }

    @Test("a door stored on each copy of the partition is deducted once per face")
    func doorStoredOnBothCopies() throws {
        var plan = Fixtures.twoCopies()
        plan.doors.append(
            Fixtures.makeDoor(Fixtures.secondDoor, wall: Fixtures.westB, from: (4.1, 1.9), to: (4.1, 1))
        )

        let report = SurfaceAreaEngine.measure(plan)
        let sideA = try #require(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))
        let sideB = try #require(report.face(WallFaceRef.wall(id: Fixtures.westB, side: .right)))

        #expect(FloorPlanValidator.issues(in: plan).isEmpty)
        #expect(Fixtures.isClose(sideA.allOpeningsArea, 1.89))
        #expect(Fixtures.isClose(sideB.allOpeningsArea, 1.89))
    }

    @Test("a door without a wall id counts on both copies", arguments: [nil, AreaPlanFixtures.missing] as [UUID?])
    func unattachedDoor(wallID: UUID?) {
        var plan = Fixtures.twoCopies()
        plan.doors = [Fixtures.makeDoor(wall: wallID, from: (4.05, 1), to: (4.05, 1.9))]

        let faces = SurfaceAreaEngine.measure(plan).rooms.flatMap { $0.faces }
        let cut = faces.filter { !$0.openings.isEmpty }.map { $0.face }
        let expected: [WallFaceRef] = [
            .wall(id: Fixtures.eastA, side: .right), .wall(id: Fixtures.westB, side: .right),
        ]

        #expect(cut == expected)
    }
}
