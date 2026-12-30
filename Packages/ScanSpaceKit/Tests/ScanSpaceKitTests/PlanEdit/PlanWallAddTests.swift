import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: adding walls")
struct PlanWallAddTests {
    private typealias Fixtures = PlanWallEditFixtures

    /// Across the 4 x 3 m rectangle at x = 1.5.
    static let splitAtOneAndAHalf = addWall(from: PlanPoint(x: 1.5, z: 0), to: PlanPoint(x: 1.5, z: 3))

    private static func addWall(
        id: UUID = PlanWallEditFixtures.newWall,
        from start: PlanPoint,
        to end: PlanPoint,
        thickness: Double = 0.1,
        height: Double = 2.5,
        newRoomID: UUID = PlanWallEditFixtures.newRoom
    ) -> PlanWallOperation {
        .addWall(id: id, start: start, end: end, thickness: thickness, height: height, newRoomID: newRoomID)
    }

    private static func object(_ id: UUID, x: Double, z: Double) -> FloorPlan.ExistingObject {
        FloorPlan.ExistingObject(
            id: id, category: PlanObjectCategory.table, roomID: PlanWallEditFixtures.roomA,
            center: PlanPoint(x: x, z: z), width: 0.5, depth: 0.5, height: 0.7
        )
    }

    // MARK: Splitting

    @Test("a wall across a room splits it; the larger part keeps the room")
    func splitRectangle() throws {
        var before = Fixtures.rectangle()
        before.objects = [Self.object(Fixtures.sofa, x: 0.7, z: 1.5), Self.object(Fixtures.table, x: 3, z: 1.5)]
        // 2.5 x 3 and 1.5 x 3.
        let outcome = try Fixtures.accepted(
            Self.splitAtOneAndAHalf, in: Fixtures.state(before),
            areas: [Fixtures.roomA: 7.5, Fixtures.newRoom: 4.5]
        )
        let plan = outcome.state.plan
        let roomIDs = plan.walls.map(\.roomID)
        let wall = try #require(plan.wall(id: Fixtures.newWall))

        #expect(plan.rooms.map(\.name) == ["Studio", "Studio 2"])
        Fixtures.expectCorners(of: Fixtures.roomA, are: [(1.5, 0), (4, 0), (4, 3), (1.5, 3)], in: plan)
        Fixtures.expectCorners(of: Fixtures.newRoom, are: [(0, 0), (1.5, 0), (1.5, 3), (0, 3)], in: plan)
        // North and south border both parts and stay, west borders only the new one.
        #expect(roomIDs == [Fixtures.roomA, Fixtures.roomA, Fixtures.roomA, Fixtures.newRoom, nil])
        #expect(plan.objects.map(\.roomID) == [Fixtures.newRoom, Fixtures.roomA])
        Fixtures.expectRuns(Fixtures.newWall, from: (1.5, 0), to: (1.5, 3), in: plan)
        #expect(Fixtures.isClose(wall.thickness, 0.1))
        #expect(Fixtures.isClose(wall.height, 2.5))
        #expect(outcome.finishChanges == [.roomSplit(roomID: Fixtures.roomA, newRoomID: Fixtures.newRoom)])
        #expect(outcome.removedIDs.isEmpty)
        #expect(outcome.changedRoomIDs == [Fixtures.roomA, Fixtures.newRoom])
    }

    @Test("equal halves do not depend on the direction the wall is drawn in")
    func equalHalves() throws {
        let state = Fixtures.state(Fixtures.rectangle())
        let areas = [Fixtures.roomA: 6.0, Fixtures.newRoom: 6.0]
        let down = Self.addWall(from: PlanPoint(x: 2, z: 0), to: PlanPoint(x: 2, z: 3))
        let up = Self.addWall(from: PlanPoint(x: 2, z: 3), to: PlanPoint(x: 2, z: 0))
        let first = try Fixtures.accepted(down, in: state, areas: areas).state.plan
        let second = try Fixtures.accepted(up, in: state, areas: areas).state.plan

        // The part with the outline's first corner (0, 0) keeps the room.
        Fixtures.expectCorners(of: Fixtures.roomA, are: [(0, 0), (2, 0), (2, 3), (0, 3)], in: first)
        #expect(first.rooms == second.rooms)
    }

    @Test("a wall between two corners splits an L-shaped room into its rectangles")
    func splitLShape() throws {
        let operation = Self.addWall(from: PlanPoint(x: 2, z: 2), to: PlanPoint(x: 0, z: 2))
        let plan = try Fixtures.accepted(
            operation, in: Fixtures.state(Fixtures.lShape()), areas: [Fixtures.roomA: 10, Fixtures.newRoom: 4]
        ).state.plan

        #expect(plan.wall(id: Fixtures.innerVertical)?.roomID == Fixtures.newRoom)
        #expect(plan.wall(id: Fixtures.southA)?.roomID == Fixtures.newRoom)
        #expect(plan.wall(id: Fixtures.innerHorizontal)?.roomID == Fixtures.roomA)
        // The west wall runs along both parts.
        #expect(plan.wall(id: Fixtures.westA)?.roomID == Fixtures.roomA)
    }

    @Test("a wall that stands in the new part goes with it")
    func freeWallInNewPart() throws {
        var before = Fixtures.rectangle()
        before.walls.append(Fixtures.wall(Fixtures.partition, room: Fixtures.roomA, from: (0.7, 1), to: (0.7, 2)))
        let plan = try Fixtures.accepted(
            Self.splitAtOneAndAHalf, in: Fixtures.state(before),
            areas: [Fixtures.roomA: 7.5, Fixtures.newRoom: 4.5]
        ).state.plan

        #expect(plan.wall(id: Fixtures.partition)?.roomID == Fixtures.newRoom)
    }

    @Test("ends up to 2 cm off the outline are put onto it")
    func endsAreAttached() throws {
        let operation = Self.addWall(from: PlanPoint(x: 1.5, z: 0.015), to: PlanPoint(x: 1.5, z: 3.01))
        let plan = try Fixtures.accepted(
            operation, in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 7.5, Fixtures.newRoom: 4.5]
        ).state.plan
        let diagonal = Self.addWall(from: PlanPoint(x: 0.01, z: 0.01), to: PlanPoint(x: 3.99, z: 3))
        let cut = try Fixtures.accepted(
            diagonal, in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 6, Fixtures.newRoom: 6]
        ).state.plan

        Fixtures.expectRuns(Fixtures.newWall, from: (1.5, 0), to: (1.5, 3), in: plan)
        Fixtures.expectRuns(Fixtures.newWall, from: (0, 0), to: (4, 3), in: cut)
    }

    // MARK: Names

    @Test("the new part gets the next free name")
    func partNames() throws {
        func newName(in plan: FloorPlan) throws -> String {
            let outcome = try PlanEditEngine().apply(.wall(Self.splitAtOneAndAHalf), to: Fixtures.state(plan)).get()
            return try #require(outcome.state.plan.room(id: Fixtures.newRoom)).name
        }
        var taken = Fixtures.rectangle()
        taken.rooms.append(FloorPlan.Room(
            id: Fixtures.roomB, name: "Studio 2", polygon: Fixtures.outline(x: 10...12, z: 0...2)
        ))
        let plain = try newName(in: Fixtures.rectangle())
        let afterTaken = try newName(in: taken)
        let unnamed = try newName(in: Fixtures.rectangle(name: "  "))

        #expect(plain == "Studio 2")
        #expect(afterTaken == "Studio 3")
        #expect(unnamed == "Room 2")
    }

    // MARK: Without a split

    @Test("a wall that stops inside the room is simply added")
    func freeStandingWall() throws {
        let before = Fixtures.rectangle()
        let operation = Self.addWall(from: PlanPoint(x: 1.5, z: 0.5), to: PlanPoint(x: 1.5, z: 3))
        let outcome = try Fixtures.accepted(operation, in: Fixtures.state(before), areas: [Fixtures.roomA: 12])
        let plan = outcome.state.plan

        #expect(plan.rooms == before.rooms)
        #expect(Array(plan.walls.dropLast()) == before.walls)
        #expect(plan.walls.last?.roomID == Fixtures.roomA)
        #expect(outcome.finishChanges.isEmpty)
        #expect(outcome.changedWallIDs == [Fixtures.newWall])
    }

    @Test("a wall outside every room belongs to none")
    func wallOutside() throws {
        let operation = Self.addWall(from: PlanPoint(x: 10, z: 10), to: PlanPoint(x: 11, z: 10))
        let plan = try Fixtures.accepted(
            operation, in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 12]
        ).state.plan
        let wall = try #require(plan.walls.last)

        #expect(wall.id == Fixtures.newWall)
        #expect(wall.roomID == nil)
    }

    @Test("a wall across the notch of an L-shaped room does not split it")
    func wallOutsideTheOutline() throws {
        // From (5, 2) to (2, 4), both corners of the outline, but outside the room.
        let operation = Self.addWall(from: PlanPoint(x: 5, z: 2), to: PlanPoint(x: 2, z: 4))
        let outcome = try Fixtures.accepted(
            operation, in: Fixtures.state(Fixtures.lShape()), areas: [Fixtures.roomA: 14]
        )

        #expect(outcome.finishChanges.isEmpty)
        #expect(outcome.state.plan.walls.last?.roomID == nil)
    }

    @Test("a wall drawn over an outer wall does not split the room")
    func wallAlongTheOutline() throws {
        let operation = Self.addWall(from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        let outcome = try Fixtures.accepted(
            operation, in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 12]
        )

        #expect(outcome.finishChanges.isEmpty)
    }

    // MARK: Refusals

    @Test("ids that are already used are refused")
    func usedIDs() {
        let state = Fixtures.state(Fixtures.rectangle())
        let start = PlanPoint(x: 1.5, z: 0)
        let end = PlanPoint(x: 1.5, z: 3)
        let operations = [
            Self.addWall(id: Fixtures.northA, from: start, to: end),
            Self.addWall(from: start, to: end, newRoomID: Fixtures.roomA),
            Self.addWall(from: start, to: end, newRoomID: Fixtures.newWall),
        ]

        for operation in operations {
            let refusal = Fixtures.refusal(of: operation, in: state)
            #expect(refusal == PlanEditFailure.invalidResult("The id of the new element is already used."))
        }
    }

    @Test("unusable positions and sizes are refused")
    func invalidInput() {
        let state = Fixtures.state(Fixtures.rectangle())
        let start = PlanPoint(x: 1.5, z: 0)
        let end = PlanPoint(x: 1.5, z: 3)
        let broken = PlanPoint(x: Double.nan, z: 0)
        let cases: [(PlanWallOperation, PlanEditFailure)] = [
            (Self.addWall(from: broken, to: end), .valueNotFinite(.position)),
            (Self.addWall(from: start, to: broken), .valueNotFinite(.position)),
            (Self.addWall(from: PlanPoint(x: 20_000, z: 0), to: end), .valueOutOfRange(.position)),
            (Self.addWall(from: start, to: end, thickness: Double.infinity), .valueNotFinite(.wallThickness)),
            (Self.addWall(from: start, to: end, thickness: 1.1), .valueOutOfRange(.wallThickness)),
            (Self.addWall(from: start, to: end, height: Double.nan), .valueNotFinite(.wallHeight)),
            (Self.addWall(from: start, to: end, height: 0.2), .valueOutOfRange(.wallHeight)),
            (Self.addWall(from: PlanPoint(x: 1, z: 1), to: PlanPoint(x: 1.04, z: 1)), .valueOutOfRange(.wallLength)),
        ]

        for (operation, expected) in cases {
            #expect(Fixtures.refusal(of: operation, in: state) == expected)
        }
    }
}
