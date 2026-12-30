import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("SurfaceAreaEngine: a side beside several rooms")
struct SurfaceAreaEngineStretchTests {
    private typealias Fixtures = AreaPlanFixtures

    private let left = WallFaceRef.wall(id: AreaPlanFixtures.partition, side: .left)
    private let right = WallFaceRef.wall(id: AreaPlanFixtures.partition, side: .right)

    /// A hall (4 x 6 m) on the `.right` of a 6 m partition from (4, 0) to (4, 6). Behind it,
    /// 3 m wide, room B beside `bedroom` and room C beside `office` (z ranges).
    private func hallPlan(
        bedroom: ClosedRange<Double>,
        office: ClosedRange<Double>,
        isReversed: Bool = false
    ) -> FloorPlan {
        FloorPlan(
            rooms: [
                FloorPlan.Room(id: Fixtures.roomA, name: "Hall", polygon: Fixtures.outline(x: 0...4, z: 0...6)),
                FloorPlan.Room(id: Fixtures.roomB, name: "Bedroom", polygon: Fixtures.outline(x: 4...7, z: bedroom)),
                FloorPlan.Room(id: Fixtures.roomC, name: "Office", polygon: Fixtures.outline(x: 4...7, z: office)),
            ],
            walls: [
                isReversed
                    ? Fixtures.wall(Fixtures.partition, room: nil, from: (4, 6), to: (4, 0))
                    : Fixtures.wall(Fixtures.partition, room: nil, from: (4, 0), to: (4, 6)),
            ]
        )
    }

    /// `hallPlan` split at z = 3.5, with a door beside B (z 1 to 1.9), a window beside C
    /// (z 4.5 to 5.5) and an opening across the split (z 3 to 4.2, 2.1 m high).
    private func splitPlan(isReversed: Bool = false) -> FloorPlan {
        var plan = hallPlan(bedroom: 0...3.5, office: 3.5...6, isReversed: isReversed)
        plan.doors = [Fixtures.makeDoor(wall: Fixtures.partition, from: (4, 1), to: (4, 1.9))]
        plan.windows = [
            Fixtures.makeWindow(wall: Fixtures.partition, from: (4, 4.5), to: (4, 5.5), height: 1, sill: 1),
        ]
        plan.openings = [
            FloorPlan.Opening(
                id: Fixtures.opening, wallID: Fixtures.partition,
                start: PlanPoint(x: 4, z: 3), end: PlanPoint(x: 4, z: 4.2), height: 2.1
            ),
        ]
        return plan
    }

    private func onlyFace(_ report: PlanSurfaceReport, room id: UUID) throws -> WallFaceMeasurement {
        let faces = try #require(report.room(id: id)?.faces)
        try #require(faces.count == 1)
        return faces[0]
    }

    // MARK: Split

    @Test("each room gets the part beside it, with its openings measured from there")
    func splitPartition() throws {
        let report = SurfaceAreaEngine.measure(splitPlan())
        let hall = try onlyFace(report, room: Fixtures.roomA)
        let bedroom = try onlyFace(report, room: Fixtures.roomB)
        let office = try onlyFace(report, room: Fixtures.roomC)

        #expect(hall.face == right)
        #expect(bedroom.face == left)
        #expect(office.face == left)
        #expect(Fixtures.isClose(hall.length, 6))
        #expect(hall.openings.count == 3)
        // 3.5 + 2.5 = 6.
        #expect(Fixtures.isClose(bedroom.length, 3.5))
        #expect(Fixtures.isClose(office.length, 2.5))
        #expect(bedroom.start == PlanPoint(x: 4, z: 0))
        #expect(Fixtures.isClose(bedroom.end.z, 3.5))
        #expect(Fixtures.isClose(office.start.z, 3.5))
        #expect(office.end == PlanPoint(x: 4, z: 6))

        // The door, and the opening's first 0.5 m.
        try #require(bedroom.openings.map { $0.id } == [Fixtures.door, Fixtures.opening])
        #expect(Fixtures.isClose(bedroom.openings[0].rect, x: 1...1.9, y: 0...2.1))
        #expect(Fixtures.isClose(bedroom.openings[1].rect, x: 3...3.5, y: 0...2.1))
        // The window from 4.5 - 3.5 = 1, and the opening's last 4.2 - 3.5 = 0.7 m.
        try #require(office.openings.map { $0.id } == [Fixtures.window, Fixtures.opening])
        #expect(Fixtures.isClose(office.openings[0].rect, x: 1...2, y: 1...2))
        #expect(Fixtures.isClose(office.openings[1].rect, x: 0...0.7, y: 0...2.1))
        // 3.5 x 2.5 - 0.9 x 2.1 - 0.5 x 2.1 = 8.75 - 1.89 - 1.05 = 5.81.
        #expect(Fixtures.isClose(bedroom.fullyDeductedArea, 5.81))
        // 2.5 x 2.5 - 1 - 0.7 x 2.1 = 6.25 - 1 - 1.47 = 3.78.
        #expect(Fixtures.isClose(office.fullyDeductedArea, 3.78))
        // Together as much as the hall's side: 15 - 1.89 - 1 - 2.52 = 9.59.
        #expect(Fixtures.isClose(hall.fullyDeductedArea, 9.59))
    }

    @Test("a wall that runs the other way gives the same areas from its other end")
    func reversedPartition() throws {
        let report = SurfaceAreaEngine.measure(splitPlan(isReversed: true))
        let bedroom = try onlyFace(report, room: Fixtures.roomB)
        let office = try onlyFace(report, room: Fixtures.roomC)

        #expect(bedroom.face == right)
        #expect(office.start == PlanPoint(x: 4, z: 6))
        #expect(Fixtures.isClose(bedroom.start.z, 3.5))
        // The window is 6 - 5.5 = 0.5 to 6 - 4.5 = 1.5 from the start at z = 6; the door
        // is 3.5 - 1.9 = 1.6 to 3.5 - 1 = 2.5 from the split.
        let window = office.openings.first { $0.id == Fixtures.window }
        let door = bedroom.openings.first { $0.id == Fixtures.door }
        #expect(Fixtures.isClose(window?.rect, x: 0.5...1.5, y: 1...2))
        #expect(Fixtures.isClose(door?.rect, x: 1.6...2.5, y: 0...2.1))
        #expect(Fixtures.isClose(bedroom.fullyDeductedArea, 5.81))
        #expect(Fixtures.isClose(office.fullyDeductedArea, 3.78))
    }

    @Test("the lookup of a shared side finds its longest part")
    func lookup() {
        let report = SurfaceAreaEngine.measure(splitPlan())

        // Room B has 3.5 m, room C 2.5 m.
        #expect(report.face(left)?.roomID == Fixtures.roomB)
        #expect(report.mainRoomBySide == [left: Fixtures.roomB, right: Fixtures.roomA])
    }

    // MARK: Gaps

    @Test("the end of a partition between the rooms is split at its middle")
    func smallGap() throws {
        // 0.2 m between z = 3 and 3.2: the split is at 3.1.
        let report = SurfaceAreaEngine.measure(hallPlan(bedroom: 0...3, office: 3.2...6))
        let bedroom = try onlyFace(report, room: Fixtures.roomB)
        let office = try onlyFace(report, room: Fixtures.roomC)

        #expect(Fixtures.isClose(bedroom.length, 3.1))
        #expect(Fixtures.isClose(office.length, 2.9))
        #expect(Fixtures.isClose(office.start.z, 3.1))
    }

    @Test("a wide gap between the rooms belongs to neither")
    func wideGap() throws {
        // 0.5 m between z = 3 and 3.5.
        let report = SurfaceAreaEngine.measure(hallPlan(bedroom: 0...3, office: 3.5...6))
        let bedroom = try onlyFace(report, room: Fixtures.roomB)
        let office = try onlyFace(report, room: Fixtures.roomC)

        #expect(Fixtures.isClose(bedroom.length, 3))
        #expect(Fixtures.isClose(office.length, 2.5))
    }

    @Test("a sliver of a neighbour is no face of it")
    func sliver() throws {
        // Room C is beside the last 0.1 m only.
        let report = SurfaceAreaEngine.measure(hallPlan(bedroom: 0...5.9, office: 5.9...9))
        let bedroom = try onlyFace(report, room: Fixtures.roomB)

        #expect(Fixtures.isClose(bedroom.length, 6))
        #expect(report.room(id: Fixtures.roomC)?.usesAssumedHeight == true)
    }

    // MARK: One room

    @Test("small uncovered ends stay with the only room")
    func toleratedEnds() throws {
        // The room is 3 m deep; the wall is 0.2 m longer at both ends.
        let plan = FloorPlan(
            rooms: Fixtures.rectangle().rooms,
            walls: [Fixtures.wall(Fixtures.partition, room: nil, from: (4, -0.2), to: (4, 3.2))]
        )
        let face = try onlyFace(SurfaceAreaEngine.measure(plan), room: Fixtures.roomA)

        #expect(face.start == PlanPoint(x: 4, z: -0.2))
        #expect(face.end == PlanPoint(x: 4, z: 3.2))
        #expect(Fixtures.isClose(face.length, 3.4))
    }

    @Test("a long uncovered end is trimmed, with the openings in it")
    func trimmedEnd() throws {
        // The wall runs to z = 5, the room to z = 3. The door (z 2.5 to 3.4) keeps
        // 0.5 m, the window (z 4 to 4.5) is beside no room.
        var plan = FloorPlan(
            rooms: Fixtures.rectangle().rooms,
            walls: [Fixtures.wall(Fixtures.partition, room: Fixtures.roomA, from: (4, 0), to: (4, 5))]
        )
        plan.doors = [Fixtures.makeDoor(wall: Fixtures.partition, from: (4, 2.5), to: (4, 3.4))]
        plan.windows = [
            Fixtures.makeWindow(wall: Fixtures.partition, from: (4, 4), to: (4, 4.5), height: 1, sill: 1),
        ]
        let face = try onlyFace(SurfaceAreaEngine.measure(plan), room: Fixtures.roomA)

        #expect(Fixtures.isClose(face.length, 3))
        #expect(Fixtures.isClose(face.end.z, 3))
        try #require(face.openings.count == 1)
        #expect(Fixtures.isClose(face.openings[0].rect, x: 2.5...3, y: 0...2.1))
    }

    @Test("an outline that drifts away from its wall keeps the whole wall")
    func driftedOutline() throws {
        // The east edge leans from x = 4 to x = 3.8; the near probe line (x = 3.9) leaves
        // the room half way, the deep one (x = 3.7) does not.
        var plan = Fixtures.rectangle()
        plan.rooms[0].polygon[2] = PlanPoint(x: 3.8, z: 3)

        let report = SurfaceAreaEngine.measure(plan)
        let east = try #require(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .right)))

        #expect(Fixtures.isClose(east.length, 3))
        #expect(report.room(id: Fixtures.roomA)?.faces.count == 4)
    }

    @Test("an outline that only sticks out through its wall has no face outside")
    func outlineThroughWall() {
        // The east edge leans from x = 4 to x = 4.25, past the outer probe line (x = 4.1)
        // but not past the deep one (x = 4.3).
        var plan = Fixtures.rectangle()
        plan.rooms[0].polygon[2] = PlanPoint(x: 4.25, z: 3)

        let report = SurfaceAreaEngine.measure(plan)

        #expect(report.face(WallFaceRef.wall(id: Fixtures.eastA, side: .left)) == nil)
        #expect(report.room(id: Fixtures.roomA)?.faces.count == 4)
    }

    @Test("a room that passes a side twice has two faces and one wall")
    func passedTwice() throws {
        // The room lies around an alcove (x 2 to 4, z 0 to 1) that is a room of its own.
        let around: [PlanPoint] = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0), PlanPoint(x: 2, z: 1), PlanPoint(x: 4, z: 1),
            PlanPoint(x: 4, z: 0), PlanPoint(x: 6, z: 0), PlanPoint(x: 6, z: 3), PlanPoint(x: 0, z: 3),
        ]
        let plan = FloorPlan(
            rooms: [
                FloorPlan.Room(id: Fixtures.roomA, name: "Living", polygon: around),
                FloorPlan.Room(id: Fixtures.roomB, name: "Alcove", polygon: Fixtures.outline(x: 2...4, z: 0...1)),
            ],
            walls: [Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, 0), to: (6, 0))]
        )
        let report = SurfaceAreaEngine.measure(plan)
        let living = try #require(report.room(id: Fixtures.roomA))
        let alcove = try onlyFace(report, room: Fixtures.roomB)
        let side = WallFaceRef.wall(id: Fixtures.northA, side: .right)
        let rows = FinishSurfaceRows.rows(
            room: living, finishes: RoomFinishes(roomID: Fixtures.roomA), locale: Locale(identifier: "en_US_POSIX")
        )

        try #require(living.faces.count == 2)
        #expect(Fixtures.isClose(living.faces[0].length, 2))
        #expect(Fixtures.isClose(living.faces[1].length, 2))
        #expect(Fixtures.isClose(living.faces[1].start.x, 4))
        #expect(Set(living.faces.map { $0.id }).count == 2)
        #expect(living.wallSides == [side])
        // The editor lists the side once: 2 + 2 = 4 m.
        #expect(rows.map { $0.title } == ["All walls", "Wall 1", "Floor", "Ceiling", "Skirting"])
        #expect(rows[1].detail == "4 m long, same as all walls")
        // 4 m beside the living room, 2 m beside the alcove.
        #expect(report.mainRoomBySide == [side: Fixtures.roomA])
        #expect(alcove.face == side)
    }

    // MARK: Twins

    @Test("a twin hides only the part it runs along")
    func twinBehindOneRoom() throws {
        // Without room C's own copy, the hall's long wall is the only one C has.
        var plan = Fixtures.longWallBehindTwoRooms()
        plan.walls.removeLast()

        let report = SurfaceAreaEngine.measure(plan)
        let hall = try onlyFace(report, room: Fixtures.roomA)
        let bedroom = try onlyFace(report, room: Fixtures.roomB)
        let office = try onlyFace(report, room: Fixtures.roomC)

        #expect(hall.face == WallFaceRef.wall(id: Fixtures.eastA, side: .right))
        #expect(bedroom.face == WallFaceRef.wall(id: Fixtures.westB, side: .right))
        #expect(office.face == WallFaceRef.wall(id: Fixtures.eastA, side: .left))
        #expect(Fixtures.isClose(office.length, 3))
        #expect(Fixtures.isClose(office.start.z, 3))
    }

    /// The faces of room C behind the hall's long wall when C's own copy of the partition
    /// runs from z = 3 to `end` only, with an opening from z = 4 to 5.
    private func officeFaces(copyEndsAt end: Double) throws -> [WallFaceMeasurement] {
        var plan = Fixtures.longWallBehindTwoRooms()
        plan.walls[2] = Fixtures.wall(Fixtures.westC, room: Fixtures.roomC, from: (4.1, end), to: (4.1, 3))
        plan.openings = [
            FloorPlan.Opening(
                id: Fixtures.opening, wallID: Fixtures.eastA,
                start: PlanPoint(x: 4, z: 4), end: PlanPoint(x: 4, z: 5), height: 2
            ),
        ]
        return try #require(SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomC)?.faces)
    }

    @Test("a partly scanned twin is completed by the long wall, not added to it", arguments: [4.4, 5.0])
    func partlyScannedTwin(end: Double) throws {
        let faces = try officeFaces(copyEndsAt: end)
        try #require(faces.count == 2)
        let total = faces.reduce(0.0) { $0 + $1.length }
        let openingsArea = faces.reduce(0.0) { $0 + $1.allOpeningsArea }

        // Room C has 3 m there: the hall's wall gives what the copy leaves (6 - end).
        #expect(faces[0].face == WallFaceRef.wall(id: Fixtures.eastA, side: .left))
        #expect(faces[1].face == WallFaceRef.wall(id: Fixtures.westC, side: .right))
        #expect(Fixtures.isClose(faces[0].start.z, end))
        #expect(Fixtures.isClose(faces[0].length, 6 - end))
        #expect(Fixtures.isClose(total, 3))
        // 1 x 2 m, whether it lies on one of the parts or across both.
        #expect(Fixtures.isClose(openingsArea, 2))
    }

    @Test("a twin that ends a little early leaves no sliver")
    func twinWithDrift() throws {
        // The copy ends 0.2 m before the room does.
        let faces = try officeFaces(copyEndsAt: 5.8)

        #expect(faces.map { $0.face } == [WallFaceRef.wall(id: Fixtures.westC, side: .right)])
    }

    @Test("near spans are kept when the deep ones cover half of them")
    func confirmedSpans() {
        let near = [
            SurfaceSpan(lower: 0, upper: 1), SurfaceSpan(lower: 2, upper: 4),
            SurfaceSpan(lower: 5, upper: 6), SurfaceSpan(lower: 7, upper: 8), SurfaceSpan(lower: 9, upper: 10),
        ]
        let deep = [
            SurfaceSpan(lower: 0.75, upper: 1.5), SurfaceSpan(lower: 2, upper: 2.5),
            SurfaceSpan(lower: 3, upper: 3.5), SurfaceSpan(lower: 5.25, upper: 7.75),
        ]

        let confirmed = SurfaceAreaEngine.confirmedSpans(near, by: deep)

        // 0.25 of 1; 0.5 + 0.5 of 2; 0.75 of 1 and 0.75 of 1 from one deep span; 0 of 1.
        #expect(confirmed == [near[1], near[2], near[3]])
        #expect(SurfaceAreaEngine.confirmedSpans(near, by: []).isEmpty)
    }

    // MARK: Sample apartment

    @Test("the sample bedroom gets 3.2 m of the 4 m partition")
    func sampleApartment() throws {
        let report = SurfaceAreaEngine.measure(try SampleFloorPlan.apartment())
        let living = try #require(report.rooms.first { $0.name == "Living room" })
        let bedroom = try #require(report.rooms.first { $0.name == "Bedroom" })

        #expect(report.rooms.count == 2)
        #expect(living.faces.count == 4)
        #expect(bedroom.faces.count == 4)
        // 2 x (5 + 4) x 2.6 = 46.8; windows and doors 1.6 x 1.4 + 0.8 x 2 + 0.9 x 2.05
        // + 0.9 x 2.1 = 2.24 + 1.6 + 1.845 + 1.89 = 7.575.
        #expect(Fixtures.isClose(living.wallGrossArea, 46.8))
        #expect(Fixtures.isClose(living.wallNetArea(policy: .deductAll), 39.225))
        // 2 x (3.5 + 3.2) x 2.6 = 34.84 (not 36.92); 0.8 x 2 + 2 x 1.2 x 1.3 = 4.72.
        #expect(Fixtures.isClose(bedroom.wallGrossArea, 34.84))
        #expect(Fixtures.isClose(bedroom.wallNetArea(policy: .deductAll), 30.12))
        // 13.4 - 0.8.
        #expect(Fixtures.isClose(bedroom.skirtingRun, 12.6))
        #expect(living.missingWallLength == 0.0)
        #expect(bedroom.missingWallLength == 0.0)
    }
}
