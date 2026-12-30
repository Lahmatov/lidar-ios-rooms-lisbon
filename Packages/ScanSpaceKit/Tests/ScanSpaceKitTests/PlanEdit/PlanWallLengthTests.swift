import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: typed lengths")
struct PlanWallLengthTests {
    private typealias Fixtures = PlanWallEditFixtures

    private func setLength(_ wallID: UUID, _ meters: Double, _ end: PlanWallEnd, lock: Bool = false) -> PlanWallOperation {
        .setLength(wallID: wallID, meters: meters, movingEnd: end, lock: lock)
    }

    // MARK: One room

    @Test("a longer wall makes the rectangle longer and keeps it right-angled")
    func rectangleEnd() throws {
        let before = Fixtures.rectangle()
        let outcome = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .end), in: Fixtures.state(before), areas: [Fixtures.roomA: 13.5]
        )
        let plan = outcome.state.plan

        Fixtures.expectRuns(Fixtures.northA, from: (0, 0), to: (4.5, 0), in: plan)
        Fixtures.expectRuns(Fixtures.eastA, from: (4.5, 0), to: (4.5, 3), in: plan)
        Fixtures.expectRuns(Fixtures.southA, from: (4.5, 3), to: (0, 3), in: plan)
        Fixtures.expectRuns(Fixtures.westA, from: (0, 3), to: (0, 0), in: plan)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (4.5, 0), (4.5, 3), (0, 3)], in: plan)
        #expect(outcome.changedWallIDs == [Fixtures.northA, Fixtures.eastA, Fixtures.southA])
        #expect(outcome.changedRoomIDs == [Fixtures.roomA])
        #expect(outcome.removedIDs.isEmpty)
        #expect(outcome.state.locks.isEmpty)
        #expect(Fixtures.ids(of: plan) == Fixtures.ids(of: before))
        // What the edit did not touch is exactly the same.
        #expect(plan.wall(id: Fixtures.westA) == before.wall(id: Fixtures.westA))
    }

    @Test("the start can move instead of the end")
    func rectangleStart() throws {
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .start), in: Fixtures.state(Fixtures.rectangle()),
            areas: [Fixtures.roomA: 13.5]
        ).state.plan

        Fixtures.expectRuns(Fixtures.northA, from: (-0.5, 0), to: (4, 0), in: plan)
        Fixtures.expectRuns(Fixtures.eastA, from: (4, 0), to: (4, 3), in: plan)
        Fixtures.expectRuns(Fixtures.southA, from: (4, 3), to: (-0.5, 3), in: plan)
        Fixtures.expectRuns(Fixtures.westA, from: (-0.5, 3), to: (-0.5, 0), in: plan)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(-0.5, 0), (4, 0), (4, 3), (-0.5, 3)], in: plan)
    }

    @Test("a wall stored the other way round moves the same corner by its other end")
    func reversedWall() throws {
        var before = Fixtures.rectangle()
        before.walls[0] = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (4, 0), to: (0, 0))
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .start), in: Fixtures.state(before), areas: [Fixtures.roomA: 13.5]
        ).state.plan

        Fixtures.expectRuns(Fixtures.northA, from: (4.5, 0), to: (0, 0), in: plan)
        Fixtures.expectRuns(Fixtures.eastA, from: (4.5, 0), to: (4.5, 3), in: plan)
        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (4.5, 0), (4.5, 3), (0, 3)], in: plan)
    }

    @Test("typing the length the wall already has changes nothing")
    func sameLength() throws {
        let before = Fixtures.rectangle()
        let outcome = try Fixtures.accepted(
            setLength(Fixtures.northA, 4, .end), in: Fixtures.state(before), areas: [Fixtures.roomA: 12]
        )

        #expect(outcome.state.plan == before)
        #expect(outcome.changedWallIDs.isEmpty)
    }

    @Test("an L-shaped room keeps its inner corner when the outer wall grows")
    func lShapeOuterWall() throws {
        // 5.5 x 2 + 2 x 2 = 15 m².
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 5.5, .end), in: Fixtures.state(Fixtures.lShape()), areas: [Fixtures.roomA: 15]
        ).state.plan

        let expected: [PlanWallEditFixtures.Place] = [(0, 0), (5.5, 0), (5.5, 2), (2, 2), (2, 4), (0, 4)]
        Fixtures.expectOutline(of: Fixtures.roomA, is: expected, in: plan)
        Fixtures.expectRuns(Fixtures.innerHorizontal, from: (5.5, 2), to: (2, 2), in: plan)
        Fixtures.expectRuns(Fixtures.innerVertical, from: (2, 2), to: (2, 4), in: plan)
    }

    @Test("an L-shaped room carries the wall at its inner corner along")
    func lShapeInnerWall() throws {
        // 5 x 2 + 1.5 x 2 = 13 m².
        let plan = try Fixtures.accepted(
            setLength(Fixtures.innerHorizontal, 3.5, .end), in: Fixtures.state(Fixtures.lShape()),
            areas: [Fixtures.roomA: 13]
        ).state.plan

        let expected: [PlanWallEditFixtures.Place] = [(0, 0), (5, 0), (5, 2), (1.5, 2), (1.5, 4), (0, 4)]
        Fixtures.expectOutline(of: Fixtures.roomA, is: expected, in: plan)
        Fixtures.expectRuns(Fixtures.innerVertical, from: (1.5, 2), to: (1.5, 4), in: plan)
        Fixtures.expectRuns(Fixtures.southA, from: (1.5, 4), to: (0, 4), in: plan)
    }

    @Test("a room corner 1 cm off the wall corner moves by the same distance")
    func cornersWithinTolerance() throws {
        // The outline misses the wall corner by 1 cm; both move by the same 0.5 m.
        var before = Fixtures.rectangle()
        before.rooms[0].polygon[1] = PlanPoint(x: 3.99, z: 0)
        // 4.5 x 3 less the triangle of 0.01 x 3 / 2.
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .end), in: Fixtures.state(before), areas: [Fixtures.roomA: 13.485]
        ).state.plan

        Fixtures.expectOutline(of: Fixtures.roomA, is: [(0, 0), (4.49, 0), (4.5, 3), (0, 3)], in: plan)
    }

    // MARK: Features

    @Test("a door on the edited wall keeps its distance to the end that stays")
    func doorKeepsDistanceToFixedEnd() throws {
        var before = Fixtures.rectangle()
        before.doors = [Fixtures.makeDoor(on: Fixtures.northA, from: (3, 0), to: (3.9, 0))]
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 3.5, .start), in: Fixtures.state(before), areas: [Fixtures.roomA: 10.5]
        ).state.plan
        let wall = try #require(plan.wall(id: Fixtures.northA))
        let door = try #require(plan.doors.first)

        Fixtures.expectLies(Fixtures.door, from: (3, 0), to: (3.9, 0), in: plan)
        // 0.1 m to the end that stayed at (4, 0), as before.
        #expect(Fixtures.isClose(PlanGeometry.distance(door.end, wall.end), 0.1))
        #expect(Fixtures.isClose(PlanEditGeometry.extent(of: door, on: wall).lower, 2.5))
    }

    @Test("a wall cannot shrink under its door")
    func doorBlocksShrinking() {
        var before = Fixtures.rectangle()
        before.doors = [Fixtures.makeDoor(on: Fixtures.northA, from: (3, 0), to: (3.9, 0))]
        let refusal = Fixtures.refusal(of: setLength(Fixtures.northA, 3.5, .end), in: Fixtures.state(before))

        #expect(refusal == PlanEditFailure.featureDoesNotFit(
            featureName: "door", wallID: Fixtures.northA, wallName: "Wall 1 of Studio"
        ))
    }

    @Test("a door on a carried wall moves with it")
    func doorOnCarriedWall() throws {
        var before = Fixtures.rectangle()
        before.doors = [Fixtures.makeDoor(on: Fixtures.eastA, from: (4, 1), to: (4, 1.9))]
        let outcome = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .end), in: Fixtures.state(before), areas: [Fixtures.roomA: 13.5]
        )

        Fixtures.expectLies(Fixtures.door, from: (4.5, 1), to: (4.5, 1.9), in: outcome.state.plan)
        #expect(outcome.changedFeatureIDs == [Fixtures.door])
    }

    // MARK: Partitions

    @Test("the partition of the sample apartment is carried along with everything on it")
    func sampleApartmentNorthWall() throws {
        let before = try SampleFloorPlan.apartment()
        let north = try #require(before.walls.first)
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let living = try #require(before.rooms.first)
        let bedroom = try #require(before.rooms.last)
        // Living room 5.5 x 4, bedroom 3 x 3.2.
        let plan = try Fixtures.accepted(
            setLength(north.id, 5.5, .end), in: Fixtures.state(before), areas: [living.id: 22, bedroom.id: 9.6]
        ).state.plan
        let door = try #require(plan.doors.first { $0.wallID == partition.id })

        Fixtures.expectRuns(partition.id, from: (5.5, 0), to: (5.5, 4), in: plan)
        Fixtures.expectLies(door.id, from: (5.5, 1.8), to: (5.5, 2.6), in: plan)
        // The bedroom's corner on the middle of the partition follows.
        Fixtures.expectOutline(of: bedroom.id, is: [(5.5, 0), (8.5, 0), (8.5, 3.2), (5.5, 3.2)], in: plan)
        // Furniture never moves.
        #expect(plan.objects == before.objects)
    }

    @Test("a wall that ends on the middle of a partition carries the partition along")
    func sampleApartmentAttachedWall() throws {
        let before = try SampleFloorPlan.apartment()
        let south = try #require(before.walls.last)
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let living = try #require(before.rooms.first)
        let bedroom = try #require(before.rooms.last)
        // The bedroom's south wall grows from 3.5 to 4 m: bedroom 4 x 3.2, living room 4.5 x 4.
        let plan = try Fixtures.accepted(
            setLength(south.id, 4, .end), in: Fixtures.state(before), areas: [living.id: 18, bedroom.id: 12.8]
        ).state.plan

        Fixtures.expectRuns(south.id, from: (8.5, 3.2), to: (4.5, 3.2), in: plan)
        Fixtures.expectRuns(partition.id, from: (4.5, 0), to: (4.5, 4), in: plan)
    }

    @Test("both copies of a partition get the new length, whichever is edited")
    func twinPartitionLength() throws {
        let before = Fixtures.state(Fixtures.twinPartition())
        let areas = [Fixtures.roomA: 14, Fixtures.roomB: 10.5]
        let first = try Fixtures.accepted(setLength(Fixtures.eastA, 3.5, .end), in: before, areas: areas).state.plan
        let second = try Fixtures.accepted(setLength(Fixtures.westB, 3.5, .start), in: before, areas: areas).state.plan

        for plan in [first, second] {
            Fixtures.expectRuns(Fixtures.eastA, from: (4, 0), to: (4, 3.5), in: plan)
            Fixtures.expectRuns(Fixtures.westB, from: (4.1, 3.5), to: (4.1, 0), in: plan)
            Fixtures.expectRuns(Fixtures.southA, from: (4, 3.5), to: (0, 3.5), in: plan)
            Fixtures.expectRuns(Fixtures.southB, from: (7.1, 3.5), to: (4.1, 3.5), in: plan)
            Fixtures.expectLies(Fixtures.door, from: (4, 1), to: (4, 1.9), in: plan)
            #expect(Fixtures.wallsCut(by: Fixtures.door, in: plan) == [Fixtures.eastA, Fixtures.westB])
        }
    }

    @Test("both copies of a partition are carried along together")
    func twinPartitionCarried() throws {
        let plan = try Fixtures.accepted(
            setLength(Fixtures.northA, 4.5, .end), in: Fixtures.state(Fixtures.twinPartition()),
            areas: [Fixtures.roomA: 13.5, Fixtures.roomB: 7.5]
        ).state.plan

        Fixtures.expectRuns(Fixtures.eastA, from: (4.5, 0), to: (4.5, 3), in: plan)
        Fixtures.expectRuns(Fixtures.westB, from: (4.6, 3), to: (4.6, 0), in: plan)
        Fixtures.expectRuns(Fixtures.northB, from: (4.6, 0), to: (7.1, 0), in: plan)
        #expect(Fixtures.wallsCut(by: Fixtures.door, in: plan) == [Fixtures.eastA, Fixtures.westB])
    }

    // MARK: Refusals

    @Test("a wall joined at the far end cannot be pushed past its other end")
    func reversedNeighbour() {
        // The south wall is only 1 m long; the north wall loses 2 m.
        var plan = Fixtures.rectangle()
        plan.walls[2] = Fixtures.wall(Fixtures.southA, room: Fixtures.roomA, from: (4, 3), to: (3, 3))
        plan.walls[3] = Fixtures.wall(Fixtures.westA, room: Fixtures.roomA, from: (3, 3), to: (0, 0))
        plan.rooms[0].polygon[3] = PlanPoint(x: 3, z: 3)
        let refusal = Fixtures.refusal(of: setLength(Fixtures.northA, 2, .end), in: Fixtures.state(plan))

        #expect(refusal == PlanEditFailure.wallTooShort(wallID: Fixtures.southA, wallName: "Wall 3 of Studio"))
    }

    @Test("unknown walls and unusable lengths are refused", arguments: PlanWallEnd.allCases)
    func invalidInput(end: PlanWallEnd) {
        let state = Fixtures.state(Fixtures.rectangle())
        let north = Fixtures.northA

        #expect(Fixtures.refusal(of: setLength(Fixtures.missing, 4, end), in: state) == PlanEditFailure.wallNotFound)
        for value in [Double.nan, Double.infinity, -Double.infinity] {
            let refusal = Fixtures.refusal(of: setLength(north, value, end), in: state)
            #expect(refusal == PlanEditFailure.valueNotFinite(.wallLength))
        }
        for value in [-1, 0, 0.049, 100.1] {
            let refusal = Fixtures.refusal(of: setLength(north, value, end), in: state)
            #expect(refusal == PlanEditFailure.valueOutOfRange(.wallLength))
        }
    }
}
