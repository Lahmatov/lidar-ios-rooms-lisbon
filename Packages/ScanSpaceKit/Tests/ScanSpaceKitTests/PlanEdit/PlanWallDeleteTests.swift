import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: deleting walls")
struct PlanWallDeleteTests {
    private typealias Fixtures = PlanWallEditFixtures

    private func deleting(_ wallID: UUID, confirmed: Bool = false) -> PlanWallOperation {
        .deleteWall(wallID: wallID, confirmsOuterWall: confirmed)
    }

    // MARK: Merging

    @Test("deleting the partition merges the rooms; the larger one keeps its id and name")
    func mergeRooms() throws {
        // 12 + 9 m².
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.partition), in: Fixtures.state(Fixtures.sharedPartition()), areas: [Fixtures.roomA: 21]
        )
        let plan = outcome.state.plan
        let areWallsInKeptRoom = plan.walls.allSatisfy { $0.roomID == Fixtures.roomA }

        #expect(plan.rooms.map(\.name) == ["Living"])
        // (4, 0) and (4, 3) stay corners because walls of both old rooms still end there.
        Fixtures.expectCorners(
            of: Fixtures.roomA, are: [(0, 0), (4, 0), (7, 0), (7, 3), (4, 3), (0, 3)], in: plan
        )
        #expect(areWallsInKeptRoom)
        #expect(plan.walls.count == 6)
        #expect(plan.doors.isEmpty)
        #expect(plan.objects.map(\.roomID) == [Fixtures.roomA])
        #expect(outcome.finishChanges == [.roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.roomB)])
        #expect(outcome.removedIDs == [Fixtures.partition, Fixtures.door, Fixtures.roomB])
    }

    @Test("the larger room is kept wherever it is in the plan")
    func laterRoomIsLarger() throws {
        // 12 m² and 5 x 3 m.
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.partition), in: Fixtures.state(Fixtures.sharedPartition(widthB: 5)),
            areas: [Fixtures.roomB: 27]
        )

        #expect(outcome.state.plan.rooms.map(\.name) == ["Bedroom"])
        #expect(outcome.finishChanges == [.roomsMerged(roomID: Fixtures.roomB, removedRoomID: Fixtures.roomA)])
    }

    @Test("both copies of a partition are deleted and the gap between them is bridged")
    func mergeAcrossTwinWalls() throws {
        let state = Fixtures.state(Fixtures.twinPartition())
        // 12 + 9 + 0.1 x 3 m².
        let areas = [Fixtures.roomA: 21.3]
        let first = try Fixtures.accepted(deleting(Fixtures.eastA), in: state, areas: areas)
        let second = try Fixtures.accepted(deleting(Fixtures.westB), in: state, areas: areas)
        let plan = first.state.plan

        #expect(first.removedIDs == [Fixtures.eastA, Fixtures.westB, Fixtures.door, Fixtures.roomB])
        #expect(first.state == second.state)
        Fixtures.expectCorners(
            of: Fixtures.roomA,
            are: [(0, 0), (4, 0), (4.1, 0), (7.1, 0), (7.1, 3), (4.1, 3), (4, 3), (0, 3)], in: plan
        )
        // The walls that stay are not moved to close the gap.
        Fixtures.expectRuns(Fixtures.northA, from: (0, 0), to: (4, 0), in: plan)
        Fixtures.expectRuns(Fixtures.northB, from: (4.1, 0), to: (7.1, 0), in: plan)
    }

    @Test("rooms of different depth are joined along the part they share")
    func mergeSampleApartment() throws {
        let before = try SampleFloorPlan.apartment()
        let partition = try #require(before.walls.first { $0.roomID == nil })
        let living = try #require(before.rooms.first)
        // 5 x 4 + 3.5 x 3.2.
        let plan = try Fixtures.accepted(
            deleting(partition.id), in: Fixtures.state(before), areas: [living.id: 31.2]
        ).state.plan

        Fixtures.expectCorners(
            of: living.id, are: [(0, 0), (5, 0), (8.5, 0), (8.5, 3.2), (5, 3.2), (5, 4), (0, 4)], in: plan
        )
        #expect(plan.doors.count == before.doors.count - 1)
    }

    @Test("deleting the wall that split a room restores the room")
    func splitAndDelete() throws {
        let before = Fixtures.rectangle()
        let split = try PlanEditEngine()
            .apply(.wall(PlanWallAddTests.splitAtOneAndAHalf), to: Fixtures.state(before)).get()
        let outcome = try Fixtures.accepted(deleting(Fixtures.newWall), in: split.state, areas: [Fixtures.roomA: 12])
        let plan = outcome.state.plan

        #expect(plan.walls == before.walls)
        #expect(plan.rooms.map(\.name) == ["Studio"])
        // The two corners the split added are gone again.
        Fixtures.expectCorners(of: Fixtures.roomA, are: [(0, 0), (4, 0), (4, 3), (0, 3)], in: plan)
        #expect(outcome.finishChanges == [.roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.newRoom)])
    }

    @Test("rooms stay apart while another wall still separates them")
    func partitionInTwoPieces() throws {
        var before = Fixtures.sharedPartition()
        before.doors = []
        before.walls[3] = Fixtures.wall(Fixtures.partition, room: nil, from: (4, 0), to: (4, 1.5))
        before.walls.append(Fixtures.wall(Fixtures.secondPartition, room: nil, from: (4, 1.5), to: (4, 3)))
        let first = try Fixtures.accepted(
            deleting(Fixtures.partition), in: Fixtures.state(before), areas: [Fixtures.roomA: 12, Fixtures.roomB: 9]
        )
        let second = try Fixtures.accepted(
            deleting(Fixtures.secondPartition), in: first.state, areas: [Fixtures.roomA: 21]
        )

        #expect(first.finishChanges.isEmpty)
        #expect(first.state.plan.rooms == before.rooms)
        #expect(second.finishChanges == [.roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.roomB)])
    }

    @Test("a long wall opens every room behind it")
    func hallWithTwoRooms() throws {
        // 24 + 2 x 8.7 + the 0.1 x 6 m gap. The wall between the two rooms stays.
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.eastA), in: Fixtures.state(Fixtures.hallWithTwoRooms()), areas: [Fixtures.roomA: 42]
        )

        #expect(outcome.finishChanges == [
            .roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.roomB),
            .roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.roomC),
        ])
        #expect(outcome.state.plan.walls.map(\.id) == [Fixtures.partition])
    }

    @Test("deleting one short copy merges only the room behind it")
    func hallWithOneOpenedRoom() throws {
        // 24 + 8.7 + the 0.1 x 3 m gap; the office keeps its own copy of the wall.
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.westB), in: Fixtures.state(Fixtures.hallWithTwoRooms()),
            areas: [Fixtures.roomA: 33, Fixtures.roomC: 8.7]
        )

        #expect(outcome.finishChanges == [.roomsMerged(roomID: Fixtures.roomA, removedRoomID: Fixtures.roomB)])
        #expect(outcome.state.plan.walls.map(\.id) == [Fixtures.westC, Fixtures.partition])
    }

    // MARK: Outer and free-standing walls

    @Test("an outer wall needs a confirmation and leaves the outline as it is")
    func outerWall() throws {
        let before = Fixtures.rectangle()
        let state = Fixtures.state(before)
        let refusal = Fixtures.refusal(of: deleting(Fixtures.eastA), in: state)
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.eastA, confirmed: true), in: state, areas: [Fixtures.roomA: 12]
        )

        #expect(refusal == PlanEditFailure.outerWallNeedsConfirmation(
            wallID: Fixtures.eastA, wallName: "Wall 2 of Studio"
        ))
        #expect(outcome.state.plan.rooms == before.rooms)
        #expect(outcome.removedIDs == [Fixtures.eastA])
        #expect(outcome.finishChanges.isEmpty)
    }

    @Test("a wall that stands free in a room is no outer wall")
    func freeStandingWall() throws {
        var before = Fixtures.rectangle()
        before.walls.append(Fixtures.wall(Fixtures.partition, room: Fixtures.roomA, from: (2, 1), to: (2, 2)))
        let outcome = try Fixtures.accepted(
            deleting(Fixtures.partition), in: Fixtures.state(before), areas: [Fixtures.roomA: 12]
        )

        #expect(outcome.state.plan == Fixtures.rectangle())
    }

    @Test("only the lock of the deleted wall goes")
    func otherLocksStay() throws {
        let state = Fixtures.state(Fixtures.sharedPartition(), locking: [Fixtures.partition, Fixtures.northA])
        let outcome = try Fixtures.accepted(deleting(Fixtures.partition), in: state, areas: [Fixtures.roomA: 21])

        #expect(outcome.state.locks == [WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4)])
    }

    @Test("an unknown wall is refused")
    func unknownWall() {
        let refusal = Fixtures.refusal(of: deleting(Fixtures.missing), in: Fixtures.state(Fixtures.rectangle()))
        #expect(refusal == PlanEditFailure.wallNotFound)
    }
}
