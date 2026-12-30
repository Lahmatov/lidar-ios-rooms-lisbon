import Foundation
import Testing
@testable import ScanSpaceKit

private typealias Fixtures = PlanFeatureFixtures

private func perform(
    _ operation: PlanFeatureOperation,
    on plan: FloorPlan
) -> Result<PlanEditOutcome, PlanEditFailure> {
    PlanEditEngine().apply(.feature(operation), to: PlanEditState(plan: plan))
}

/// The plan after an accepted operation, checked: valid, storable, and with walls,
/// rooms and locks untouched.
private func accepted(_ operation: PlanFeatureOperation, on plan: FloorPlan) throws -> FloorPlan {
    let state = try perform(operation, on: plan).get().state
    let result = state.plan
    #expect(FloorPlanValidator.issues(in: result) == [])
    let reread = try FloorPlanCodec.decode(FloorPlanCodec.encode(result))
    #expect(reread == result)
    #expect(result.walls == plan.walls)
    #expect(result.rooms == plan.rooms)
    #expect(state.locks == [])
    return result
}

private func expectSpan(_ span: some PlanSpan, _ start: PlanPoint, _ end: PlanPoint) {
    let startError = Fixtures.distance(span.start, start)
    let endError = Fixtures.distance(span.end, end)
    #expect(startError < 1e-9)
    #expect(endError < 1e-9)
}

private func addOperation(
    _ kind: FloorPlan.WallFeature.Kind,
    id: UUID = Fixtures.added,
    wall: UUID = Fixtures.south,
    center: Double,
    width: Double? = nil,
    height: Double? = nil,
    sill: Double? = nil
) -> PlanFeatureOperation {
    .add(
        kind: kind, id: id, wallID: wall, centerOffset: center,
        width: width ?? PlanFeatureDefaults.width(of: kind),
        height: height ?? PlanFeatureDefaults.height(of: kind),
        sillHeight: sill ?? PlanFeatureDefaults.sillHeight(of: kind)
    )
}

private let doorRef = PlanFeatureRef(kind: .door, id: Fixtures.door)
private let windowRef = PlanFeatureRef(kind: .window, id: Fixtures.window)

/// A window on `wallID` covering the offsets 1.4 to 2.6.
private func planWithWindow(on wallID: UUID = Fixtures.south) throws -> FloorPlan {
    try accepted(addOperation(.window, id: Fixtures.window, wall: wallID, center: 2), on: Fixtures.room())
}

struct PlanFeatureAddTests {
    @Test func addsADoorWithoutSwingAlongTheWall() throws {
        let plan = try accepted(addOperation(.door, center: 1), on: Fixtures.room())

        let door = try #require(plan.doors.first)
        expectSpan(door, Fixtures.point(0.55, 0), Fixtures.point(1.45, 0))
        #expect(door.wallID == Fixtures.south)
        #expect(door.swing == nil)
        #expect(door.isOpen == nil)
    }

    @Test func addsAWindowInTheDirectionOfABackwardsWall() throws {
        let plan = try accepted(addOperation(.window, wall: Fixtures.north, center: 1), on: Fixtures.room())

        let window = try #require(plan.windows.first)
        expectSpan(window, Fixtures.point(3.6, 3), Fixtures.point(2.4, 3))
        #expect(window.sillHeight == 0.9)
    }

    @Test func addsAnOpening() throws {
        let plan = try accepted(addOperation(.opening, wall: Fixtures.east, center: 1.5), on: Fixtures.room())

        let opening = try #require(plan.openings.first)
        expectSpan(opening, Fixtures.point(4, 1.05), Fixtures.point(4, 1.95))
    }

    @Test func refusesBadValues() {
        let plan = Fixtures.room()
        let cases: [(PlanFeatureOperation, PlanEditFailure)] = [
            (addOperation(.door, center: .infinity), .valueNotFinite(.position)),
            (addOperation(.door, center: 1, width: .nan), .valueNotFinite(.featureWidth)),
            (addOperation(.door, center: 1, width: 0.1), .valueOutOfRange(.featureWidth)),
            (addOperation(.door, center: 1, height: 11), .valueOutOfRange(.featureHeight)),
            (addOperation(.window, center: 1, sill: -0.1), .valueOutOfRange(.sillHeight)),
            (addOperation(.door, center: 1, sill: 0.1), .valueOutOfRange(.sillHeight)),
            (addOperation(.door, wall: Fixtures.extra, center: 1), .wallNotFound),
        ]
        for (operation, expected) in cases {
            #expect(perform(operation, on: plan) == .failure(expected))
        }
    }

    @Test func refusesAnIDThatIsAlreadyUsed() {
        let result = perform(addOperation(.door, id: Fixtures.east, center: 1), on: Fixtures.room())

        #expect(result == .failure(.invalidResult("The id is used by more than one element.")))
    }

    @Test func refusesAWindowTallerThanTheWall() {
        let result = perform(addOperation(.window, center: 2, height: 1.7), on: Fixtures.room())

        #expect(result == .failure(.featureDoesNotFit(
            featureName: "window", wallID: Fixtures.south, wallName: "Wall 1 of Study"
        )))
    }

    @Test func refusesTwoOverlappingDoors() throws {
        let plan = try accepted(addOperation(.door, id: Fixtures.door, center: 1), on: Fixtures.room())

        let result = perform(addOperation(.door, center: 1.5), on: plan)

        #expect(result == .failure(.featuresOverlap(wallID: Fixtures.south, wallName: "Wall 1 of Study")))
    }

    @Test func allowsAHighWindowAboveALowOpening() throws {
        let low = try accepted(
            addOperation(.opening, id: Fixtures.opening, center: 2, height: 1), on: Fixtures.room()
        )

        let plan = try accepted(addOperation(.window, center: 2, height: 0.8, sill: 1.2), on: low)

        #expect(plan.windows.count == 1)
    }

    @Test func refusesAnOverlapAcrossATwinPartition() throws {
        let plan = try accepted(
            addOperation(.door, id: Fixtures.door, wall: Fixtures.east, center: 1), on: Fixtures.twinPartition()
        )

        // The copy runs from z = 3 to 0, so offset 2 on it is z = 1.
        let result = perform(addOperation(.window, wall: Fixtures.partitionCopy, center: 2), on: plan)

        guard case .failure(.featuresOverlap(let wallID, _)) = result else {
            Issue.record("Expected an overlap, got \(result)")
            return
        }
        #expect(wallID == Fixtures.partitionCopy)
    }
}

struct PlanFeatureChangeTests {
    @Test func movesAFeatureAndKeepsItsOrientation() throws {
        var plan = Fixtures.room()
        plan.doors = [FloorPlan.Door(
            id: Fixtures.door, wallID: Fixtures.south,
            start: Fixtures.point(1.45, 0), end: Fixtures.point(0.55, 0),
            height: 2.1, swing: DoorSwing(hinge: .end, side: .right)
        )]

        let moved = try accepted(.move(doorRef, centerOffset: 3), on: plan)

        let door = try #require(moved.doors.first)
        expectSpan(door, Fixtures.point(3.45, 0), Fixtures.point(2.55, 0))
        #expect(door.swing == DoorSwing(hinge: .end, side: .right))
    }

    @Test(arguments: [
        (PlanFeatureAnchor.center, 1.2, 2.8),
        (PlanFeatureAnchor.nearWallStart, 1.4, 3.0),
        (PlanFeatureAnchor.nearWallEnd, 1.0, 2.6),
    ])
    func resizesAroundTheAnchor(anchor: PlanFeatureAnchor, lower: Double, upper: Double) throws {
        let plan = try accepted(.resize(windowRef, width: 1.6, anchor: anchor), on: planWithWindow())

        let window = try #require(plan.windows.first)
        expectSpan(window, Fixtures.point(lower, 0), Fixtures.point(upper, 0))
    }

    @Test(arguments: [
        (PlanFeatureAnchor.center, 1.2, 2.8),
        (PlanFeatureAnchor.nearWallStart, 1.4, 3.0),
        (PlanFeatureAnchor.nearWallEnd, 1.0, 2.6),
    ])
    func resizesOnABackwardsWall(anchor: PlanFeatureAnchor, lower: Double, upper: Double) throws {
        let start = try planWithWindow(on: Fixtures.north)

        let plan = try accepted(.resize(windowRef, width: 1.6, anchor: anchor), on: start)

        let window = try #require(plan.windows.first)
        expectSpan(window, Fixtures.point(4 - lower, 3), Fixtures.point(4 - upper, 3))
    }

    @Test func refusesAMovePastTheWallEnd() throws {
        let plan = try accepted(addOperation(.door, id: Fixtures.door, center: 1), on: Fixtures.room())

        let result = perform(.move(doorRef, centerOffset: 3.8), on: plan)

        #expect(result == .failure(.featureDoesNotFit(
            featureName: "door", wallID: Fixtures.south, wallName: "Wall 1 of Study"
        )))
    }

    @Test func setsHeightAndSillHeight() throws {
        let taller = try accepted(.setHeight(windowRef, meters: 1.5), on: planWithWindow())
        let lower = try accepted(.setSillHeight(windowRef, meters: 0.5), on: taller)

        let window = try #require(lower.windows.first)
        #expect(window.height == 1.5)
        #expect(window.sillHeight == 0.5)
    }

    @Test func refusesBadChanges() throws {
        let plan = try planWithWindow()
        let cases: [(PlanFeatureOperation, PlanEditFailure)] = [
            (.move(windowRef, centerOffset: .nan), .valueNotFinite(.position)),
            (.move(windowRef, centerOffset: 20_000), .valueOutOfRange(.position)),
            (.resize(windowRef, width: 25, anchor: .center), .valueOutOfRange(.featureWidth)),
            (.setHeight(windowRef, meters: .infinity), .valueNotFinite(.featureHeight)),
            (.setSillHeight(windowRef, meters: 9.9), .valueOutOfRange(.sillHeight)),
            (.move(doorRef, centerOffset: 1), .featureNotFound),
            (.delete(PlanFeatureRef(kind: .door, id: Fixtures.window)), .featureNotFound),
            (.flipDoorSwing(doorID: Fixtures.window, flip: .side), .featureNotFound),
        ]
        for (operation, expected) in cases {
            #expect(perform(operation, on: plan) == .failure(expected))
        }
    }

    @Test func refusesASillHeightForADoor() throws {
        let plan = try accepted(addOperation(.door, id: Fixtures.door, center: 1), on: Fixtures.room())

        let result = perform(.setSillHeight(doorRef, meters: 0.2), on: plan)

        #expect(result == .failure(.notSupported("A door starts at the floor, so it has no sill height.")))
    }

    @Test func flipsAnUnknownSwingFromTheDefault() throws {
        let plan = try accepted(addOperation(.door, id: Fixtures.door, center: 1), on: Fixtures.room())

        let side = try accepted(.flipDoorSwing(doorID: Fixtures.door, flip: .side), on: plan)
        let hinge = try accepted(.flipDoorSwing(doorID: Fixtures.door, flip: .hinge), on: plan)

        #expect(side.doors.first?.swing == DoorSwing(hinge: .start, side: .right))
        #expect(hinge.doors.first?.swing == DoorSwing(hinge: .end, side: .left))
    }

    @Test(arguments: DoorSwing.Hinge.allCases, DoorSwing.Side.allCases)
    func flipsEveryKnownSwing(hinge: DoorSwing.Hinge, side: DoorSwing.Side) throws {
        var plan = try accepted(addOperation(.door, id: Fixtures.door, center: 1), on: Fixtures.room())
        plan.doors = plan.doors.map { door in
            var changed = door
            changed.swing = DoorSwing(hinge: hinge, side: side)
            return changed
        }
        let otherSide: DoorSwing.Side = side == .left ? .right : .left
        let otherHinge: DoorSwing.Hinge = hinge == .start ? .end : .start

        let sideFlipped = try accepted(.flipDoorSwing(doorID: Fixtures.door, flip: .side), on: plan)
        let hingeFlipped = try accepted(.flipDoorSwing(doorID: Fixtures.door, flip: .hinge), on: plan)

        #expect(sideFlipped.doors.first?.swing == DoorSwing(hinge: hinge, side: otherSide))
        #expect(hingeFlipped.doors.first?.swing == DoorSwing(hinge: otherHinge, side: side))
    }

    @Test func deletesAFeature() throws {
        let plan = try accepted(.delete(windowRef), on: planWithWindow())

        #expect(plan.windows == [])
    }

    @Test func aFeatureWithoutAWallCanOnlyBeDeleted() throws {
        var plan = Fixtures.room()
        plan.doors = [FloorPlan.Door(
            id: Fixtures.door, start: Fixtures.point(1, 1), end: Fixtures.point(2, 1), height: 2.1
        )]
        let refusal = PlanEditFailure.notSupported(
            "This door is not attached to a wall. Delete it and add a new one."
        )

        #expect(perform(.move(doorRef, centerOffset: 1), on: plan) == .failure(refusal))
        #expect(perform(.setHeight(doorRef, meters: 2), on: plan) == .failure(refusal))
        #expect(perform(.flipDoorSwing(doorID: Fixtures.door, flip: .side), on: plan) == .failure(refusal))
        let deleted = try accepted(.delete(doorRef), on: plan)
        #expect(deleted.doors == [])
    }

    @Test func anOverhangingFeatureElsewhereDoesNotBlockEditing() throws {
        var plan = Fixtures.room()
        plan.windows = [FloorPlan.Window(
            id: Fixtures.window, wallID: Fixtures.east,
            start: Fixtures.point(4, 2.5), end: Fixtures.point(4, 3.5), height: 1, sillHeight: 1
        )]

        let result = perform(addOperation(.door, center: 1), on: plan)

        let edited = try result.get().state.plan
        #expect(edited.doors.count == 1)
        #expect(edited.windows == plan.windows)
    }

    @Test func movesTheSharedPartitionDoorOfTheSample() throws {
        let sample = try SampleFloorPlan.apartment()
        let door = try #require(sample.doors.first)
        let wallID = try #require(door.wallID)

        let plan = try accepted(.move(PlanFeatureRef(kind: .door, id: door.id), centerOffset: 1), on: sample)

        let moved = try #require(plan.doors.first)
        expectSpan(moved, Fixtures.point(5, 0.6), Fixtures.point(5, 1.4))
        let cut = plan.wallsCut(by: moved, wallID: wallID).map(\.id)
        #expect(cut == [wallID])
    }
}
