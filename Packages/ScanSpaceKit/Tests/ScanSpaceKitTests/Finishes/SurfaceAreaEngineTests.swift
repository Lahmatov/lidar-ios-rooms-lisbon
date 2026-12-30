import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("SurfaceAreaEngine: one room")
struct SurfaceAreaEngineTests {
    private typealias Fixtures = AreaPlanFixtures

    private func studio(_ plan: FloorPlan) throws -> RoomSurfaceMeasurement {
        try #require(SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomA))
    }

    private func northFace(_ plan: FloorPlan) throws -> WallFaceMeasurement {
        try #require(SurfaceAreaEngine.measure(plan).face(WallFaceRef.wall(id: Fixtures.northA, side: .right)))
    }

    @Test("the fixtures are sound plans")
    func fixturesAreValid() {
        #expect(FloorPlanValidator.issues(in: Fixtures.rectangle()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.rectangleWithoutWalls()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.sharedPartition()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.twoCopies()).isEmpty)
        #expect(FloorPlanValidator.issues(in: Fixtures.longWallBehindTwoRooms()).isEmpty)
    }

    @Test("an empty plan has an empty report")
    func emptyPlan() {
        #expect(SurfaceAreaEngine.measure(.empty) == PlanSurfaceReport.empty)
    }

    // MARK: Rectangle

    @Test("a rectangle has its floor, perimeter and four inner faces")
    func rectangle() throws {
        let report = SurfaceAreaEngine.measure(Fixtures.rectangle())
        let room = try #require(report.rooms.first)
        let grossAreas = room.faces.map { $0.grossArea }
        let faceRefs = room.faces.map { $0.face }
        let expectedRefs: [WallFaceRef] = [
            .wall(id: Fixtures.northA, side: .right), .wall(id: Fixtures.eastA, side: .right),
            .wall(id: Fixtures.southA, side: .right), .wall(id: Fixtures.westA, side: .right),
        ]

        #expect(report.rooms.count == 1)
        #expect(room.name == "Studio")
        // 4 x 3 = 12 m²; 2 x (4 + 3) = 14 m.
        #expect(Fixtures.isClose(room.floorArea, 12))
        #expect(Fixtures.isClose(room.ceilingArea, 12))
        #expect(Fixtures.isClose(room.perimeter, 14))
        #expect(Fixtures.isClose(room.skirtingRun, 14))
        #expect(!room.usesAssumedHeight)
        // Plan order, no outer faces.
        #expect(faceRefs == expectedRefs)
        // 4 x 2.5 = 10, 3 x 2.5 = 7.5.
        try #require(grossAreas.count == 4)
        #expect(Fixtures.isClose(grossAreas[0], 10))
        #expect(Fixtures.isClose(grossAreas[1], 7.5))
        #expect(Fixtures.isClose(grossAreas[2], 10))
        #expect(Fixtures.isClose(grossAreas[3], 7.5))
        #expect(Fixtures.isClose(room.wallGrossArea, 35))
    }

    @Test("a face carries its wall's line, size and room")
    func faceGeometry() throws {
        let face = try northFace(Fixtures.rectangle())

        #expect(face.roomID == Fixtures.roomA)
        #expect(face.start == PlanPoint(x: 0, z: 0))
        #expect(face.end == PlanPoint(x: 4, z: 0))
        #expect(Fixtures.isClose(face.length, 4))
        #expect(Fixtures.isClose(face.height, 2.5))
        #expect(!face.isHeightAssumed)
        #expect(face.openings.isEmpty)
    }

    @Test("the side follows the wall's direction")
    func reversedWall() throws {
        var plan = Fixtures.rectangle()
        plan.walls[0] = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (4, 0), to: (0, 0))

        let room = try studio(plan)

        #expect(room.faces.count == 4)
        #expect(room.faces.first?.face == WallFaceRef.wall(id: Fixtures.northA, side: .left))
    }

    @Test("walls of different heights stay different")
    func differentHeights() throws {
        var plan = Fixtures.rectangle()
        plan.walls[1].height = 3

        let room = try studio(plan)

        // 10 + 3 x 3 + 10 + 7.5 = 36.5.
        #expect(Fixtures.isClose(room.wallGrossArea, 36.5))
        #expect(Fixtures.isClose(room.ceilingHeight, 3))
        #expect(!room.usesAssumedHeight)
    }

    @Test("unnamed rooms are numbered by their place in the plan")
    func roomNames() {
        var plan = Fixtures.sharedPartition()
        plan.rooms[0].name = "  Living \n"
        plan.rooms[1].name = "   "

        let names = SurfaceAreaEngine.measure(plan).rooms.map { $0.name }

        #expect(names == ["Living", "Room 2"])
    }

    // MARK: Openings

    @Test("doors and windows are measured from the wall's start")
    func doorAndWindow() throws {
        var plan = Fixtures.rectangle()
        plan.doors = [Fixtures.makeDoor(wall: Fixtures.southA, from: (0.5, 3), to: (1.4, 3))]
        plan.windows = [Fixtures.makeWindow(wall: Fixtures.northA, from: (1, 0), to: (2.5, 0), height: 1.2, sill: 0.9)]

        let report = SurfaceAreaEngine.measure(plan)
        let room = try #require(report.room(id: Fixtures.roomA))
        let south = try #require(report.face(WallFaceRef.wall(id: Fixtures.southA, side: .right)))
        let north = try #require(report.face(WallFaceRef.wall(id: Fixtures.northA, side: .right)))

        // The south wall starts at x = 4: 4 - 1.4 = 2.6 to 4 - 0.5 = 3.5.
        #expect(south.openings.map { $0.id } == [Fixtures.door])
        #expect(south.openings.first?.kind == .door)
        #expect(Fixtures.isClose(south.openings.first?.rect, x: 2.6...3.5, y: 0...2.1))
        #expect(north.openings.first?.kind == .window)
        #expect(Fixtures.isClose(north.openings.first?.rect, x: 1...2.5, y: 0.9...2.1))
        // 35 - 0.9 x 2.1 - 1.5 x 1.2 = 35 - 1.89 - 1.8 = 31.31.
        #expect(Fixtures.isClose(room.wallNetArea(policy: .deductAll), 31.31))
        #expect(Fixtures.isClose(room.wallNetArea(policy: .doNotDeduct), 35))
        // The door interrupts the skirting, the window does not: 14 - 0.9.
        #expect(Fixtures.isClose(south.floorLevelOpeningsWidth, 0.9))
        #expect(north.floorLevelOpeningsWidth == 0.0)
        #expect(Fixtures.isClose(room.skirtingRun, 13.1))
    }

    @Test("a window partly outside the wall is clipped")
    func windowOutsideWall() throws {
        var plan = Fixtures.rectangle()
        plan.windows = [Fixtures.makeWindow(wall: Fixtures.northA, from: (3.5, 0), to: (4.5, 0), height: 2, sill: 1.5)]

        let face = try northFace(plan)

        // 3.5...4 along the wall, 1.5...2.5 up: 0.5 m².
        #expect(Fixtures.isClose(face.openings.first?.rect, x: 3.5...4, y: 1.5...2.5))
        #expect(Fixtures.isClose(face.allOpeningsArea, 0.5))
        #expect(Fixtures.isClose(face.fullyDeductedArea, 9.5))
    }

    @Test("a feature completely outside its wall leaves the face whole")
    func featureBeyondWall() throws {
        var plan = Fixtures.rectangle()
        plan.windows = [
            Fixtures.makeWindow(wall: Fixtures.northA, from: (5, 0), to: (6, 0), height: 1, sill: 1),
            Fixtures.makeWindow(
                Fixtures.opening, wall: Fixtures.northA, from: (1, 0), to: (2, 0), height: 1, sill: 2.5
            ),
        ]

        let face = try northFace(plan)

        #expect(face.openings.isEmpty)
        #expect(Fixtures.isClose(face.fullyDeductedArea, 10))
    }

    @Test("an overlapping window and opening are deducted once")
    func overlappingFeatures() throws {
        var plan = Fixtures.rectangle()
        plan.windows = [Fixtures.makeWindow(wall: Fixtures.northA, from: (1, 0), to: (2.5, 0), height: 1.2, sill: 0.9)]
        plan.openings = [
            FloorPlan.Opening(
                id: Fixtures.opening, wallID: Fixtures.northA,
                start: PlanPoint(x: 2, z: 0), end: PlanPoint(x: 3, z: 0), height: 2.1
            ),
        ]

        let face = try northFace(plan)

        // 1.5 x 1.2 + 1 x 2.1 - 0.5 x 1.2 = 1.8 + 2.1 - 0.6 = 3.3.
        #expect(face.openings.count == 2)
        #expect(Fixtures.isClose(face.allOpeningsArea, 3.3))
        #expect(Fixtures.isClose(face.fullyDeductedArea, 6.7))
    }

    @Test("the small-opening threshold holds for measured openings")
    func ignoreSmall() throws {
        var plan = Fixtures.rectangle()
        plan.windows = [
            Fixtures.makeWindow(wall: Fixtures.northA, from: (1, 0), to: (2, 0), height: 1, sill: 1),
            Fixtures.makeWindow(
                Fixtures.opening, wall: Fixtures.northA, from: (3, 0), to: (3.5, 0), height: 1, sill: 1
            ),
        ]
        let policy = OpeningsPolicy(mode: .ignoreSmall, smallOpeningArea: 1)

        let face = try northFace(plan)

        // The 1 m² window is deducted, the 0.5 m² one is not.
        #expect(Fixtures.isClose(face.netArea(policy: policy), 9))
        #expect(Fixtures.isClose(face.netArea(policy: .deductAll), 8.5))
        #expect(Fixtures.isClose(face.netArea(policy: .doNotDeduct), 10))
    }

    @Test("a feature without a usable wall id is matched by position", arguments: [nil, AreaPlanFixtures.missing] as [UUID?])
    func unattachedFeature(wallID: UUID?) throws {
        var plan = Fixtures.rectangle()
        // 5 cm outside the north wall's line.
        plan.windows = [Fixtures.makeWindow(wall: wallID, from: (1, -0.05), to: (2, -0.05), height: 1, sill: 1)]

        let report = SurfaceAreaEngine.measure(plan)
        let north = try #require(report.face(WallFaceRef.wall(id: Fixtures.northA, side: .right)))
        let cutFaces = report.rooms.flatMap { $0.faces }.filter { !$0.openings.isEmpty }

        #expect(Fixtures.isClose(north.openings.first?.rect, x: 1...2, y: 1...2))
        #expect(cutFaces.count == 1)
    }

    @Test("a feature near no parallel wall is ignored")
    func unmatchedFeature() throws {
        var plan = Fixtures.rectangle()
        plan.windows = [
            // In the middle of the room.
            Fixtures.makeWindow(wall: nil, from: (1, 1.5), to: (2, 1.5), height: 1, sill: 1),
            // On the north wall's line, but across it.
            Fixtures.makeWindow(
                Fixtures.opening, wall: Fixtures.missing, from: (2, -0.5), to: (2, 0.5), height: 1, sill: 1
            ),
        ]

        let room = try studio(plan)

        #expect(Fixtures.isClose(room.wallNetArea(policy: .deductAll), 35))
    }
}
