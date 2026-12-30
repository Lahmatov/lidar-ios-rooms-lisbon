import Foundation
import Testing
@testable import ScanSpaceKit

/// Each rule alone, with hand-made states before and after an edit.
@Suite("Plan edit invariants")
struct PlanEditInvariantsTests {
    private typealias Fixtures = PlanWallEditFixtures

    /// An operation that names no wall and no feature.
    private static let neutral = PlanEditOperation.wall(.setHeight(wallIDs: [], meters: 2.5))

    private func failure(
        from before: FloorPlan,
        to after: FloorPlan,
        operation: PlanEditOperation = PlanEditInvariantsTests.neutral
    ) -> PlanEditFailure? {
        PlanEditInvariants.failure(
            before: PlanEditState(plan: before), after: PlanEditState(plan: after), operation: operation
        )
    }

    private func object(_ id: UUID, room: UUID?) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(
            id: id, category: PlanObjectCategory.table, roomID: room, center: PlanPoint(x: 2, z: 1.5),
            width: 1, depth: 1, height: 0.7
        )
    }

    @Test("an unchanged plan passes")
    func unchanged() {
        #expect(failure(from: Fixtures.rectangle(), to: Fixtures.rectangle()) == nil)
        #expect(failure(from: Fixtures.twinPartition(), to: Fixtures.twinPartition()) == nil)
    }

    // MARK: Size

    @Test("a plan may not grow beyond what its file can hold")
    func tooManyElements() {
        let before = Fixtures.rectangle()
        var crowded = before
        crowded.objects = Array(
            repeating: object(Fixtures.table, room: Fixtures.roomA), count: FloorPlanCodec.maxElementCount
        )
        var detailed = before
        detailed.rooms[0].polygon = Array(repeating: .zero, count: FloorPlanCodec.maxPolygonPoints + 1)

        #expect(failure(from: before, to: crowded) == PlanEditFailure.tooManyElements)
        #expect(failure(from: before, to: detailed) == PlanEditFailure.tooManyElements)
    }

    // MARK: Numbers

    @Test("changed elements need finite positions near the plan")
    func unusableNumbers() {
        let before = Fixtures.sharedPartition()
        var nanWall = before
        nanWall.walls[0].start.x = Double.nan
        var farWall = before
        farWall.walls[0].start.x = -10_001
        var tallWall = before
        tallWall.walls[0].height = Double.infinity
        var thickWall = before
        thickWall.walls[0].thickness = Double.nan
        var farDoor = before
        farDoor.doors[0].end.z = Double.infinity
        var tallDoor = before
        tallDoor.doors[0].height = Double.nan
        var farCorner = before
        farCorner.rooms[0].polygon[2].x = 20_000

        #expect(failure(from: before, to: nanWall) == PlanEditFailure.valueOutOfRange(.position))
        #expect(failure(from: before, to: farWall) == PlanEditFailure.valueOutOfRange(.position))
        #expect(failure(from: before, to: tallWall) == PlanEditFailure.valueNotFinite(.wallHeight))
        #expect(failure(from: before, to: thickWall) == PlanEditFailure.valueNotFinite(.wallThickness))
        #expect(failure(from: before, to: farDoor) == PlanEditFailure.valueOutOfRange(.position))
        #expect(failure(from: before, to: tallDoor) == PlanEditFailure.valueNotFinite(.featureHeight))
        #expect(failure(from: before, to: farCorner) == PlanEditFailure.valueOutOfRange(.position))
    }

    @Test("an odd wall the edit did not touch does not block it")
    func untouchedOddWall() {
        var before = Fixtures.rectangle()
        before.walls.append(Fixtures.wall(Fixtures.partition, room: nil, from: (20_000, 0), to: (20_000, 0.01)))
        var after = before
        after.walls[0].height = 2.8

        #expect(failure(from: before, to: after) == nil)
    }

    // MARK: Walls and rooms

    @Test("a changed wall is at least 5 cm long")
    func shortWall() {
        let before = Fixtures.rectangle()
        var short = before
        short.walls[0].end = PlanPoint(x: 0.049, z: 0)
        var longEnough = before
        longEnough.walls[0].end = PlanPoint(x: 0.051, z: 0)

        #expect(failure(from: before, to: short)
            == PlanEditFailure.wallTooShort(wallID: Fixtures.northA, wallName: "Wall 1 of Studio"))
        #expect(failure(from: before, to: longEnough) == nil)
    }

    @Test("a changed outline is simple and has an area")
    func brokenOutline() {
        let before = Fixtures.rectangle()
        var crossed = before
        crossed.rooms[0].polygon.swapAt(1, 2)
        var sliver = before
        // 4 x 0.002 = 0.008 m².
        sliver.rooms[0].polygon = Fixtures.outline(x: 0...4, z: 0...0.002)
        var small = before
        // 4 x 0.003 = 0.012 m².
        small.rooms[0].polygon = Fixtures.outline(x: 0...4, z: 0...0.003)

        #expect(failure(from: before, to: crossed) == PlanEditFailure.roomOutlineInvalid(roomName: "Studio"))
        #expect(failure(from: before, to: sliver) == PlanEditFailure.roomOutlineInvalid(roomName: "Studio"))
        #expect(failure(from: before, to: small) == nil)
    }

    @Test("an outline that already crossed itself does not block other edits")
    func outlineWasBroken() {
        // The crossing keeps some area, so the validator has nothing to say about it.
        var before = Fixtures.rectangle()
        before.rooms[0].polygon = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 4, z: 0), PlanPoint(x: 0, z: 1),
        ]
        var after = before
        after.walls[0].height = 2.8

        #expect(failure(from: before, to: after) == nil)
    }

    // MARK: Locks

    /// The rectangle with its north wall locked at `length`, and the same with the wall
    /// `drift` longer.
    private func lockFailure(length: Double = 4, drift: Double, operation: PlanEditOperation) -> PlanEditFailure? {
        let lock = WallLengthLock(wallID: Fixtures.northA, lengthMeters: length)
        let before = PlanEditState(plan: Fixtures.rectangle(), locks: [lock])
        var after = before
        after.plan.walls[0].end.x += drift
        return PlanEditInvariants.failure(before: before, after: after, operation: operation)
    }

    @Test("a locked wall keeps its length to half a millimetre")
    func lockedLengthChanged() {
        let locked = PlanEditFailure.lockedLength(wallID: Fixtures.northA, wallName: "Wall 1 of Studio")

        #expect(lockFailure(drift: 0, operation: Self.neutral) == nil)
        #expect(lockFailure(drift: 0.0004, operation: Self.neutral) == nil)
        #expect(lockFailure(drift: -0.0004, operation: Self.neutral) == nil)
        #expect(lockFailure(drift: 0.0006, operation: Self.neutral) == locked)
        #expect(lockFailure(drift: -0.0006, operation: Self.neutral) == locked)
    }

    @Test("a lock that is stored has to match its wall, even when the wall was named")
    func storedLockMatches() {
        let named = PlanEditOperation.wall(
            .setLength(wallID: Fixtures.northA, meters: 4.5, movingEnd: .end, lock: false)
        )
        let locked = PlanEditFailure.lockedLength(wallID: Fixtures.northA, wallName: "Wall 1 of Studio")

        #expect(lockFailure(drift: 0.5, operation: named) == locked)
    }

    @Test("a lock goes only when the operation names its wall")
    func lockRemoved() {
        let lock = WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4)
        let before = PlanEditState(plan: Fixtures.rectangle(), locks: [lock])
        let after = PlanEditState(plan: Fixtures.rectangle())
        func check(_ operation: PlanWallOperation) -> PlanEditFailure? {
            PlanEditInvariants.failure(before: before, after: after, operation: .wall(operation))
        }
        let locked = PlanEditFailure.lockedLength(wallID: Fixtures.northA, wallName: "Wall 1 of Studio")

        #expect(check(.setLock(wallID: Fixtures.northA, isLocked: false)) == nil)
        #expect(check(.setLength(wallID: Fixtures.northA, meters: 4, movingEnd: .end, lock: false)) == nil)
        #expect(check(.setLock(wallID: Fixtures.eastA, isLocked: false)) == locked)
        #expect(check(.moveAlongNormal(wallID: Fixtures.northA, meters: 1)) == locked)
        #expect(check(.moveCorner(wallID: Fixtures.northA, end: .end, to: .zero)) == locked)
    }

    @Test("a locked wall goes only when it is deleted by name")
    func lockedWallRemoved() {
        let lock = WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4)
        let before = PlanEditState(plan: Fixtures.rectangle(), locks: [lock])
        var removed = before
        removed.plan.walls.removeFirst()
        let withoutLock = removed.settingLock(nil, forWall: Fixtures.northA)
        let byName = PlanEditOperation.wall(.deleteWall(wallID: Fixtures.northA, confirmsOuterWall: true))
        let byOther = PlanEditOperation.wall(.deleteWall(wallID: Fixtures.eastA, confirmsOuterWall: true))
        let locked = PlanEditFailure.lockedLength(wallID: Fixtures.northA, wallName: "Wall 1 of Studio")

        #expect(PlanEditInvariants.failure(before: before, after: withoutLock, operation: byName) == nil)
        #expect(PlanEditInvariants.failure(before: before, after: withoutLock, operation: byOther) == locked)
        #expect(PlanEditInvariants.failure(before: before, after: removed, operation: byOther) == locked)
        // A lock without its wall is never stored.
        #expect(PlanEditInvariants.failure(before: before, after: removed, operation: byName)
            == PlanEditFailure.invalidResult("A locked wall is missing."))
    }

    @Test("there are at most as many locks as the file can hold")
    func tooManyLocks() {
        let before = PlanEditState(plan: Fixtures.rectangle())
        let lock = WallLengthLock(wallID: Fixtures.northA, lengthMeters: 4)
        let after = PlanEditState(
            plan: before.plan, locks: Array(repeating: lock, count: PlanEditLimits.maxLocks + 1)
        )
        let failure = PlanEditInvariants.failure(before: before, after: after, operation: Self.neutral)

        #expect(failure == PlanEditFailure.tooManyElements)
    }

    // MARK: Features

    private func planWithDoor(from start: Double, to end: Double, height: Double = 2.1) -> FloorPlan {
        var plan = Fixtures.rectangle()
        plan.doors = [FloorPlan.Door(
            id: Fixtures.door, wallID: Fixtures.northA,
            start: PlanPoint(x: start, z: 0), end: PlanPoint(x: end, z: 0), height: height
        )]
        return plan
    }

    @Test("a feature stays inside its wall")
    func featureFits() {
        let before = planWithDoor(from: 3, to: 3.9)
        let doesNotFit = PlanEditFailure.featureDoesNotFit(
            featureName: "door", wallID: Fixtures.northA, wallName: "Wall 1 of Studio"
        )

        #expect(failure(from: before, to: planWithDoor(from: 3.1, to: 4.01)) == nil)
        #expect(failure(from: before, to: planWithDoor(from: 3.1, to: 4.03)) == doesNotFit)
        #expect(failure(from: before, to: planWithDoor(from: -0.03, to: 0.9)) == doesNotFit)
        #expect(failure(from: before, to: planWithDoor(from: 3, to: 3.9, height: 2.51)) == nil)
        #expect(failure(from: before, to: planWithDoor(from: 3, to: 3.9, height: 2.53)) == doesNotFit)
    }

    @Test("a wall may not shrink under a feature that fitted before")
    func wallShrinksUnderFeature() {
        let before = planWithDoor(from: 3, to: 3.9)
        var after = before
        after.walls[0].end.x = 3.5

        #expect(failure(from: before, to: after) == PlanEditFailure.featureDoesNotFit(
            featureName: "door", wallID: Fixtures.northA, wallName: "Wall 1 of Studio"
        ))
    }

    @Test("an edited feature does not overlap another one at the same heights")
    func overlap() {
        let before = planWithDoor(from: 1, to: 1.9)
        func adding(from start: Double, to end: Double, height: Double, sill: Double) -> PlanEditFailure? {
            var after = before
            after.windows = [FloorPlan.Window(
                id: Fixtures.window, wallID: Fixtures.northA, start: PlanPoint(x: start, z: 0),
                end: PlanPoint(x: end, z: 0), height: height, sillHeight: sill
            )]
            let operation = PlanEditOperation.feature(.add(
                kind: .window, id: Fixtures.window, wallID: Fixtures.northA, centerOffset: (start + end) / 2,
                width: end - start, height: height, sillHeight: sill
            ))
            return failure(from: before, to: after, operation: operation)
        }
        let overlaps = PlanEditFailure.featuresOverlap(wallID: Fixtures.northA, wallName: "Wall 1 of Studio")

        #expect(adding(from: 1.5, to: 2.5, height: 1.2, sill: 0.9) == overlaps)
        // Next to the door, and above it.
        #expect(adding(from: 1.9, to: 2.9, height: 1.2, sill: 0.9) == nil)
        #expect(adding(from: 1.5, to: 2.5, height: 0.4, sill: 2.1) == nil)
    }

    @Test("a feature on the other copy of a partition counts as an overlap")
    func overlapOnTwin() {
        let before = Fixtures.twinPartition()
        var after = before
        after.openings = [FloorPlan.Opening(
            id: Fixtures.window, wallID: Fixtures.westB,
            start: PlanPoint(x: 4.1, z: 2.4), end: PlanPoint(x: 4.1, z: 1.5), height: 2.1
        )]
        // 0.6 to 1.5 m from the wall's start at (4.1, 3).
        let operation = PlanEditOperation.feature(.add(
            kind: .opening, id: Fixtures.window, wallID: Fixtures.westB, centerOffset: 1.05,
            width: 0.9, height: 2.1, sillHeight: 0
        ))

        #expect(failure(from: before, to: after, operation: operation)
            == PlanEditFailure.featuresOverlap(wallID: Fixtures.westB, wallName: "Wall 4 of Bedroom"))
    }

    // MARK: Validator

    @Test("a new validator issue refuses the edit, one the plan already had does not")
    func validatorIssues() {
        let before = Fixtures.rectangle()
        var broken = before
        broken.objects = [object(Fixtures.table, room: Fixtures.missing)]
        var editedBroken = broken
        editedBroken.walls[0].height = 2.8
        var brokenTwice = editedBroken
        brokenTwice.objects.append(object(Fixtures.sofa, room: Fixtures.missing))
        let refused = PlanEditFailure.invalidResult("The object refers to a room that does not exist.")

        #expect(failure(from: before, to: broken) == refused)
        #expect(failure(from: broken, to: editedBroken) == nil)
        #expect(failure(from: broken, to: brokenTwice) == refused)
    }

    @Test("a plan with an old issue can be edited through the engine")
    func engineToleratesOldIssues() throws {
        var plan = Fixtures.rectangle()
        plan.objects = [object(Fixtures.table, room: Fixtures.missing)]
        let operation = PlanEditOperation.wall(
            .setLength(wallID: Fixtures.northA, meters: 4.5, movingEnd: .end, lock: false)
        )
        let outcome = try PlanEditEngine().apply(operation, to: PlanEditState(plan: plan)).get()
        let area = outcome.state.plan.rooms.first?.area

        #expect(Fixtures.isClose(area, 13.5))
    }
}
