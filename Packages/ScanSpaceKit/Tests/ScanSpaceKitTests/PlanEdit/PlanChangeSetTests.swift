import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanChangeSet")
struct PlanChangeSetTests {
    /// Four walls (ids 201 to 204) around 4 x 3 m, with a door in the first one.
    private static let scanned: FloorPlan = {
        var plan = EstimateExportTestSupport.rectanglePlan(width: 4, depth: 3)
        plan.doors = [FloorPlan.Door(
            id: RoomTestIDs.id(210), wallID: RoomTestIDs.id(201),
            start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 1.9, z: 0), height: 2
        )]
        return plan
    }()

    private static func addedWall(_ number: UInt8) -> FloorPlan.Wall {
        FloorPlan.Wall(
            id: RoomTestIDs.id(number), start: PlanPoint(x: 0, z: 1), end: PlanPoint(x: 2, z: 1),
            thickness: 0.1, height: 2.5
        )
    }

    @Test("equal plans differ in nothing")
    func equalPlans() {
        let changes = PlanChangeSet.make(scanned: Self.scanned, edited: Self.scanned)
        #expect(changes == PlanChangeSet.none)
        #expect(changes.isEmpty)
        #expect(changes.hasNoWallWorks)
    }

    @Test("a deleted wall is demolished and its door removed")
    func deletedWall() {
        var edited = Self.scanned
        edited.walls.removeFirst()
        edited.doors = []

        let changes = PlanChangeSet.make(scanned: Self.scanned, edited: edited)

        #expect(changes.demolishedWalls == [Self.scanned.walls[0]])
        #expect(changes.demolishedWallIDs == [RoomTestIDs.id(201)])
        #expect(changes.newWalls.isEmpty)
        #expect(changes.removedFeatures.map { $0.id } == [RoomTestIDs.id(210)])
        #expect(!changes.hasNoWallWorks)
        #expect(!changes.isEmpty)
    }

    @Test("added walls are new, in the edited plan's order")
    func addedWalls() {
        var edited = Self.scanned
        edited.walls.append(Self.addedWall(221))
        edited.walls.append(Self.addedWall(220))

        let changes = PlanChangeSet.make(scanned: Self.scanned, edited: edited)

        #expect(changes.newWallIDs == [RoomTestIDs.id(220), RoomTestIDs.id(221)])
        #expect(changes.newWalls.map { $0.id } == [RoomTestIDs.id(221), RoomTestIDs.id(220)])
        #expect(changes.demolishedWalls.isEmpty)
    }

    @Test("demolished walls keep the scan's order")
    func demolishedOrder() {
        var edited = Self.scanned
        edited.walls = [Self.scanned.walls[1]]

        let changes = PlanChangeSet.make(scanned: Self.scanned, edited: edited)

        let ids = changes.demolishedWalls.map { $0.id }
        #expect(ids == [RoomTestIDs.id(201), RoomTestIDs.id(203), RoomTestIDs.id(204)])
    }

    @Test("moved, resized and raised walls are corrections, not wall works")
    func corrections() {
        var edited = Self.scanned
        edited.walls[0].start = PlanPoint(x: 0, z: -0.2)
        edited.walls[1].end = PlanPoint(x: 4, z: 3.5)
        edited.walls[2].height = 2.7

        let changes = PlanChangeSet.make(scanned: Self.scanned, edited: edited)

        let expected: Set<UUID> = [RoomTestIDs.id(201), RoomTestIDs.id(202), RoomTestIDs.id(203)]
        #expect(changes.correctedWallIDs == expected)
        #expect(changes.hasNoWallWorks)
        #expect(!changes.isEmpty)
        #expect(WallWorksSummary.make(changes: changes) == WallWorksSummary.none)
    }
}
