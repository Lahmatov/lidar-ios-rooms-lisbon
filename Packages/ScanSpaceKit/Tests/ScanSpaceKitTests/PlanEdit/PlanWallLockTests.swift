import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: locked lengths")
struct PlanWallLockTests {
    private typealias Fixtures = PlanWallEditFixtures

    private func stretchNorth(to meters: Double, lock: Bool = false) -> PlanWallOperation {
        .setLength(wallID: Fixtures.northA, meters: meters, movingEnd: .end, lock: lock)
    }

    @Test("a wall is locked at its current length and unlocked again")
    func lockAndUnlock() throws {
        let locked = try Fixtures.accepted(
            .setLock(wallID: Fixtures.southA, isLocked: true), in: Fixtures.state(Fixtures.rectangle()),
            areas: [Fixtures.roomA: 12]
        ).state
        let unlocked = try Fixtures.accepted(
            .setLock(wallID: Fixtures.southA, isLocked: false), in: locked, areas: [Fixtures.roomA: 12]
        ).state

        #expect(locked.locks == [WallLengthLock(wallID: Fixtures.southA, lengthMeters: 4)])
        #expect(unlocked.locks.isEmpty)
        #expect(unlocked.plan == Fixtures.rectangle())
    }

    @Test("a typed length can be locked in the same step")
    func lockTypedLength() throws {
        let state = try Fixtures.accepted(
            stretchNorth(to: 4.5, lock: true), in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 13.5]
        ).state

        #expect(state.locks == [WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4.5)])
    }

    @Test("a locked opposite wall refuses the stretch until it is unlocked")
    func lockedOppositeWall() throws {
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.southA])
        let refusal = Fixtures.refusal(of: stretchNorth(to: 4.5), in: locked)
        #expect(refusal == PlanEditFailure.lockedLength(wallID: Fixtures.southA, wallName: "Wall 3 of Studio"))

        let unlocked = try Fixtures.accepted(
            .setLock(wallID: Fixtures.southA, isLocked: false), in: locked, areas: [Fixtures.roomA: 12]
        ).state
        let stretched = try Fixtures.accepted(stretchNorth(to: 4.5), in: unlocked, areas: [Fixtures.roomA: 13.5])
        Fixtures.expectRuns(Fixtures.southA, from: (4.5, 3), to: (0, 3), in: stretched.state.plan)
    }

    @Test("a locked wall that is only carried along keeps its lock")
    func lockedCarriedWall() throws {
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.eastA])
        let state = try Fixtures.accepted(stretchNorth(to: 4.5), in: locked, areas: [Fixtures.roomA: 13.5]).state

        #expect(state.locks == [WallLengthLock(wallID: Fixtures.eastA, lengthMeters: 3)])
    }

    @Test("typing a length on a locked wall replaces its lock, or removes it")
    func setLengthOnLockedWall() throws {
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.northA])
        let relocked = try Fixtures.accepted(
            stretchNorth(to: 4.5, lock: true), in: locked, areas: [Fixtures.roomA: 13.5]
        ).state
        let unlocked = try Fixtures.accepted(stretchNorth(to: 4.5), in: locked, areas: [Fixtures.roomA: 13.5]).state

        #expect(relocked.locks == [WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4.5)])
        #expect(unlocked.locks.isEmpty)
    }

    @Test("a locked wall may drift by half a millimetre, not more")
    func lockTolerance() throws {
        // The east wall's right side is the room: a negative distance moves it outwards.
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.northA])
        try Fixtures.accepted(
            .moveAlongNormal(wallID: Fixtures.eastA, meters: -0.0004), in: locked, areas: [Fixtures.roomA: 12.0012]
        )
        let refusal = Fixtures.refusal(of: .moveAlongNormal(wallID: Fixtures.eastA, meters: -0.0006), in: locked)

        #expect(refusal == PlanEditFailure.lockedLength(wallID: Fixtures.northA, wallName: "Wall 1 of Studio"))
    }

    @Test("dragging a corner of a locked wall is refused")
    func cornerOfLockedWall() {
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.eastA])
        let refusal = Fixtures.refusal(
            of: .moveCorner(wallID: Fixtures.northA, end: .end, to: PlanPoint(x: 4, z: -1)), in: locked
        )

        #expect(refusal == PlanEditFailure.lockedLength(wallID: Fixtures.eastA, wallName: "Wall 2 of Studio"))
    }

    @Test("a locked copy of a partition is not stretched through the other copy")
    func lockedTwin() {
        let locked = Fixtures.state(Fixtures.twinPartition(), locking: [Fixtures.eastA])
        let refusal = Fixtures.refusal(
            of: .setLength(wallID: Fixtures.westB, meters: 3.5, movingEnd: .start, lock: false), in: locked
        )

        #expect(refusal == PlanEditFailure.lockedLength(wallID: Fixtures.eastA, wallName: "Wall 2 of Living"))
    }

    @Test("a locked wall is deleted by name, but not through its unlocked copy")
    func deleteLockedWall() throws {
        let locked = Fixtures.state(Fixtures.twinPartition(), locking: [Fixtures.eastA])
        // 12 + 9 + the 0.1 x 3 m gap between the copies.
        let deleted = try Fixtures.accepted(
            .deleteWall(wallID: Fixtures.eastA, confirmsOuterWall: false), in: locked, areas: [Fixtures.roomA: 21.3]
        ).state
        let refusal = Fixtures.refusal(of: .deleteWall(wallID: Fixtures.westB, confirmsOuterWall: false), in: locked)

        #expect(deleted.locks.isEmpty)
        #expect(refusal == PlanEditFailure.lockedLength(wallID: Fixtures.eastA, wallName: "Wall 2 of Living"))
    }

    @Test("an unknown wall cannot be locked")
    func unknownWall() {
        let state = Fixtures.state(Fixtures.rectangle())
        for isLocked in [true, false] {
            let refusal = Fixtures.refusal(of: .setLock(wallID: Fixtures.missing, isLocked: isLocked), in: state)
            #expect(refusal == PlanEditFailure.wallNotFound)
        }
    }

    @Test("a wall too short for the edit file cannot be locked")
    func lockTooShortWall() {
        var plan = Fixtures.rectangle()
        plan.walls.append(Fixtures.wall(Fixtures.partition, room: Fixtures.roomA, from: (1, 1), to: (1.03, 1)))
        let refusal = Fixtures.refusal(
            of: .setLock(wallID: Fixtures.partition, isLocked: true), in: Fixtures.state(plan)
        )

        #expect(refusal == PlanEditFailure.valueOutOfRange(.wallLength))
    }
}
