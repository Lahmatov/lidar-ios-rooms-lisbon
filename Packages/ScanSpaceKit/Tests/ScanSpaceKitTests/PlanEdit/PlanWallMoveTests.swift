import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: moving walls and corners")
struct PlanWallMoveTests {
    private typealias Fixtures = PlanWallEditFixtures

    // MARK: Along the normal

    @Test("a positive distance moves the wall to its right side, a negative one to its left")
    func bothDirections() throws {
        // The east wall runs towards +z, so its right side is -x.
        let state = Fixtures.state(Fixtures.rectangle())
        let inwards = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.eastA, meters: 0.5), in: state, areas: [Fixtures.roomA: 10.5]
        ).state.plan
        let outwards = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.eastA, meters: -1), in: state, areas: [Fixtures.roomA: 15]
        ).state.plan

        Fixtures.expectRuns(Fixtures.eastA, from: (3.5, 0), to: (3.5, 3), in: inwards)
        Fixtures.expectRuns(Fixtures.northA, from: (0, 0), to: (3.5, 0), in: inwards)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (3.5, 0), (3.5, 3), (0, 3)], in: inwards)
        Fixtures.expectRuns(Fixtures.eastA, from: (5, 0), to: (5, 3), in: outwards)
        Fixtures.expectRuns(Fixtures.southA, from: (5, 3), to: (0, 3), in: outwards)
        #expect(outwards.wall(id: Fixtures.westA) == state.plan.wall(id: Fixtures.westA))
    }

    @Test("a slanted neighbour keeps its direction and changes the wall's length")
    func slantedNeighbour() throws {
        // The east wall leans: (4, 0) to (5, 3). Moving the north wall 1.5 m into the room
        // takes its end 0.5 m further along x. Area: 1.5 x (4.5 + 5) / 2.
        var plan = Fixtures.rectangle()
        plan.rooms[0].polygon[2] = PlanPoint(x: 5, z: 3)
        plan.walls[1] = Fixtures.wall(Fixtures.eastA, room: Fixtures.roomA, from: (4, 0), to: (5, 3))
        plan.walls[2] = Fixtures.wall(Fixtures.southA, room: Fixtures.roomA, from: (5, 3), to: (0, 3))
        let moved = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.northA, meters: 1.5), in: Fixtures.state(plan),
            areas: [Fixtures.roomA: 7.125]
        ).state.plan

        Fixtures.expectRuns(Fixtures.northA, from: (0, 1.5), to: (4.5, 1.5), in: moved)
        Fixtures.expectRuns(Fixtures.eastA, from: (4.5, 1.5), to: (5, 3), in: moved)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 1.5), (4.5, 1.5), (5, 3), (0, 3)], in: moved)
    }

    @Test("a partition moves with its door and everything attached to it")
    func samplePartition() throws {
        let before = try SampleFloorPlan.apartment()
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let bedroomSouth = try #require(before.walls.last)
        let living = try #require(before.rooms.first)
        let bedroom = try #require(before.rooms.last)
        let plan = try Fixtures.accepted(
            .moveAlongNormal(wallID: partition.id, meters: -0.5), in: Fixtures.state(before),
            areas: [living.id: 22, bedroom.id: 9.6]
        ).state.plan
        let door = try #require(plan.doors.first { $0.wallID == partition.id })

        Fixtures.expectRuns(partition.id, from: (5.5, 0), to: (5.5, 4), in: plan)
        Fixtures.expectLies(door.id, from: (5.5, 1.8), to: (5.5, 2.6), in: plan)
        Fixtures.expectRuns(bedroomSouth.id, from: (8.5, 3.2), to: (5.5, 3.2), in: plan)
        #expect(door.swing == before.doors.first?.swing)
    }

    @Test("a wall that ends on the middle of a partition slides along it")
    func attachedEndSlides() throws {
        let before = try SampleFloorPlan.apartment()
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let bedroomSouth = try #require(before.walls.last)
        let living = try #require(before.rooms.first)
        let bedroom = try #require(before.rooms.last)
        // The wall runs towards -x, so its right side is -z. Bedroom: 3.5 x 2.9.
        let plan = try Fixtures.accepted(
            .moveAlongNormal(wallID: bedroomSouth.id, meters: 0.3), in: Fixtures.state(before),
            areas: [living.id: 20, bedroom.id: 10.15]
        ).state.plan

        Fixtures.expectRuns(bedroomSouth.id, from: (8.5, 2.9), to: (5, 2.9), in: plan)
        Fixtures.expectOutline(of: bedroom.id, is: [(5, 0), (8.5, 0), (8.5, 2.9), (5, 2.9)], in: plan)
        #expect(plan.wall(id: partition.id) == before.wall(id: partition.id))
    }

    @Test("a partition attached to the moved wall stretches")
    func attachedPartitionStretches() throws {
        let split = try PlanEditEngine()
            .apply(.wall(PlanWallAddTests.splitAtOneAndAHalf), to: Fixtures.state(Fixtures.rectangle())).get()
        // The north wall moves 0.5 m into the room: 2.5 x 2.5 and 1.5 x 2.5.
        let plan = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.northA, meters: 0.5), in: split.state,
            areas: [Fixtures.roomA: 6.25, Fixtures.newRoom: 3.75]
        ).state.plan

        Fixtures.expectRuns(Fixtures.newWall, from: (1.5, 0.5), to: (1.5, 3), in: plan)
        Fixtures.expectRuns(Fixtures.northA, from: (0, 0.5), to: (4, 0.5), in: plan)
    }

    @Test("both copies of a partition move together, whichever is dragged")
    func twinPartition() throws {
        let state = Fixtures.state(Fixtures.twinPartition())
        let areas = [Fixtures.roomA: 13.5, Fixtures.roomB: 7.5]
        // The copies run in opposite directions, so the same move has opposite signs.
        let first = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.eastA, meters: -0.5), in: state, areas: areas
        ).state.plan
        let second = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.westB, meters: 0.5), in: state, areas: areas
        ).state.plan

        for plan in [first, second] {
            Fixtures.expectRuns(Fixtures.eastA, from: (4.5, 0), to: (4.5, 3), in: plan)
            Fixtures.expectRuns(Fixtures.westB, from: (4.6, 3), to: (4.6, 0), in: plan)
            Fixtures.expectLies(Fixtures.door, from: (4.5, 1), to: (4.5, 1.9), in: plan)
            #expect(Fixtures.wallsCut(by: Fixtures.door, in: plan) == [Fixtures.eastA, Fixtures.westB])
        }
    }

    @Test("all rooms behind a long wall follow when one copy is dragged")
    func longPartition() throws {
        // Hall 3.5 x 6, both rooms 3.4 x 3.
        let plan = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.westB, meters: -0.5), in: Fixtures.state(Fixtures.hallWithTwoRooms()),
            areas: [Fixtures.roomA: 21, Fixtures.roomB: 10.2, Fixtures.roomC: 10.2]
        ).state.plan

        Fixtures.expectRuns(Fixtures.eastA, from: (3.5, 0), to: (3.5, 6), in: plan)
        Fixtures.expectRuns(Fixtures.westC, from: (3.6, 6), to: (3.6, 3), in: plan)
        Fixtures.expectRuns(Fixtures.partition, from: (3.6, 3), to: (7, 3), in: plan)
    }

    @Test("a wall that continues straight into another one is refused by name")
    func collinearNeighbour() {
        let refusal = Fixtures.refusal(
            of: .moveAlongNormal(wallID: Fixtures.northA, meters: 0.5), in: Fixtures.state(Fixtures.sharedPartition())
        )
        let text = "Wall 1 of Living continues straight into Wall 1 of Bedroom. "
            + "Move the corner instead, or delete one of the two walls."

        #expect(refusal == PlanEditFailure.notSupported(text))
    }

    @Test("a wall cannot be pushed through the opposite wall")
    func pushedThroughRoom() {
        let refusal = Fixtures.refusal(
            of: .moveAlongNormal(wallID: Fixtures.eastA, meters: 5), in: Fixtures.state(Fixtures.rectangle())
        )

        #expect(refusal == PlanEditFailure.wallTooShort(wallID: Fixtures.northA, wallName: "Wall 1 of Studio"))
    }

    @Test("moving by zero changes nothing")
    func zeroDistance() throws {
        let before = Fixtures.rectangle()
        let outcome = try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.eastA, meters: 0), in: Fixtures.state(before), areas: [Fixtures.roomA: 12]
        )

        #expect(outcome.state.plan == before)
    }

    @Test("unknown walls and unusable distances are refused")
    func invalidDistance() {
        let state = Fixtures.state(Fixtures.rectangle())
        let east = Fixtures.eastA

        #expect(Fixtures.refusal(of: .moveAlongNormal(wallID: Fixtures.missing, meters: 1), in: state)
            == PlanEditFailure.wallNotFound)
        #expect(Fixtures.refusal(of: .moveAlongNormal(wallID: east, meters: Double.nan), in: state)
            == PlanEditFailure.valueNotFinite(.position))
        #expect(Fixtures.refusal(of: .moveAlongNormal(wallID: east, meters: 10_001), in: state)
            == PlanEditFailure.valueOutOfRange(.position))
    }

    // MARK: Corners

    @Test("a dragged corner turns its walls and keeps a door at its distance to the other end")
    func cornerWithDoor() throws {
        // The north wall becomes (0, 0) to (3, -4): 5 m long in direction (0.6, -0.8).
        var before = Fixtures.rectangle()
        before.doors = [Fixtures.makeDoor(on: Fixtures.northA, from: (1, 0), to: (1.9, 0))]
        let plan = try Fixtures.accepted(
            .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: 3, z: -4)), in: Fixtures.state(before),
            areas: [Fixtures.roomA: 18.5]
        ).state.plan

        Fixtures.expectRuns(Fixtures.northA, from: (0, 0), to: (3, -4), in: plan)
        Fixtures.expectRuns(Fixtures.eastA, from: (3, -4), to: (4, 3), in: plan)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (3, -4), (4, 3), (0, 3)], in: plan)
        // 1 m and 1.9 m from (0, 0).
        Fixtures.expectLies(Fixtures.door, from: (0.6, -0.8), to: (1.14, -1.52), in: plan)
    }

    @Test("a feature near the far end of a turning wall keeps its distance to that end")
    func cornerWithWindow() throws {
        var before = Fixtures.rectangle()
        before.windows = [FloorPlan.Window(
            id: Fixtures.window, wallID: Fixtures.eastA,
            start: PlanPoint(x: 4, z: 1), end: PlanPoint(x: 4, z: 2), height: 1.2, sillHeight: 0.9
        )]
        let plan = try Fixtures.accepted(
            .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: 3, z: -4)), in: Fixtures.state(before),
            areas: [Fixtures.roomA: 18.5]
        ).state.plan
        let wall = try #require(plan.wall(id: Fixtures.eastA))
        let window = try #require(plan.windows.first)
        let distance = PlanGeometry.distance(window.end, PlanPoint(x: 4, z: 3))

        #expect(Fixtures.isClose(distance, 1))
        #expect(Fixtures.isClose(window.length, 1))
        #expect(abs(PlanEditGeometry.signedDistance(of: window.start, from: wall)) < 1e-9)
    }

    @Test("what is attached to a turning wall keeps its share of the way")
    func attachedToTurningWall() throws {
        let before = try SampleFloorPlan.apartment()
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let bedroomSouth = try #require(before.walls.last)
        let living = try #require(before.rooms.first)
        let bedroom = try #require(before.rooms.last)
        // (5, 3.2) is 80 % along the partition, so it moves by 80 % of 0.5 m.
        let plan = try Fixtures.accepted(
            .moveCorner(wallID: partition.id, end: .end, to: PlanPoint(x: 5.5, z: 4)), in: Fixtures.state(before),
            areas: [living.id: 21, bedroom.id: 10.56]
        ).state.plan

        Fixtures.expectRuns(partition.id, from: (5, 0), to: (5.5, 4), in: plan)
        Fixtures.expectRuns(bedroomSouth.id, from: (8.5, 3.2), to: (5.4, 3.2), in: plan)
        Fixtures.expectOutline(of: bedroom.id, is: [(5, 0), (8.5, 0), (8.5, 3.2), (5.4, 3.2)], in: plan)
    }

    @Test("the other copy of a partition follows a dragged corner")
    func cornerOfTwinPartition() throws {
        // Living room 13 m² (3 to 3.5 m deep over 4 m), bedroom 3 x 3.25 m.
        let plan = try Fixtures.accepted(
            .moveCorner(wallID: Fixtures.eastA, end: .end, to: PlanPoint(x: 4, z: 3.5)),
            in: Fixtures.state(Fixtures.twinPartition()),
            areas: [Fixtures.roomA: 13, Fixtures.roomB: 9.75]
        ).state.plan

        Fixtures.expectRuns(Fixtures.westB, from: (4.1, 3.5), to: (4.1, 0), in: plan)
        Fixtures.expectRuns(Fixtures.southB, from: (7.1, 3), to: (4.1, 3.5), in: plan)
        #expect(Fixtures.wallsCut(by: Fixtures.door, in: plan) == [Fixtures.eastA, Fixtures.westB])
    }

    @Test("room corners that lie a little apart become one at the new place")
    func cornerJoinsPoints() throws {
        var before = Fixtures.rectangle()
        before.rooms[0].polygon.insert(PlanPoint(x: 3.99, z: 0), at: 1)
        let plan = try Fixtures.accepted(
            .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: 5, z: 0)), in: Fixtures.state(before),
            areas: [Fixtures.roomA: 13.5]
        ).state.plan

        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (5, 0), (4, 3), (0, 3)], in: plan)
    }

    @Test("a corner cannot be dragged across the room's outline")
    func crossedOutline() {
        // Past the west wall: the east wall then crosses it.
        let refusal = Fixtures.refusal(
            of: .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: -1, z: 1)),
            in: Fixtures.state(Fixtures.rectangle())
        )

        #expect(refusal == PlanEditFailure.roomOutlineInvalid(roomName: "Studio"))
    }

    @Test("a corner dragged onto the other end of its wall is refused")
    func collapsedWall() {
        let refusal = Fixtures.refusal(
            of: .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: 0.03, z: 0)),
            in: Fixtures.state(Fixtures.rectangle())
        )

        #expect(refusal == PlanEditFailure.wallTooShort(wallID: Fixtures.northA, wallName: "Wall 1 of Studio"))
    }

    @Test("unknown walls and unusable positions are refused")
    func invalidPosition() {
        let state = Fixtures.state(Fixtures.rectangle())
        func refusal(_ wallID: UUID, _ x: Double, _ z: Double) -> PlanEditFailure? {
            Fixtures.refusal(of: .moveCorner(wallID: wallID, end: .end, to: PlanPoint(x: x, z: z)), in: state)
        }

        #expect(refusal(Fixtures.missing, 1, 1) == PlanEditFailure.wallNotFound)
        #expect(refusal(Fixtures.northA, Double.nan, 1) == PlanEditFailure.valueNotFinite(.position))
        #expect(refusal(Fixtures.northA, 1, Double.infinity) == PlanEditFailure.valueNotFinite(.position))
        #expect(refusal(Fixtures.northA, 1, -10_001) == PlanEditFailure.valueOutOfRange(.position))
    }
}
