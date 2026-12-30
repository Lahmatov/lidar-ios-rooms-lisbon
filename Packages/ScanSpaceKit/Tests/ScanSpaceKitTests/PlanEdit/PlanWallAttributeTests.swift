import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Plan wall editor: height and thickness")
struct PlanWallAttributeTests {
    private typealias Fixtures = PlanWallEditFixtures

    @Test("the height of all listed walls changes, nothing else")
    func heightOfSeveralWalls() throws {
        let before = Fixtures.rectangle()
        let outcome = try Fixtures.accepted(
            .setHeight(wallIDs: [Fixtures.northA, Fixtures.southA], meters: 2.8), in: Fixtures.state(before),
            areas: [Fixtures.roomA: 12]
        )
        let plan = outcome.state.plan

        #expect(plan.walls.map(\.height) == [2.8, 2.5, 2.8, 2.5])
        #expect(outcome.changedWallIDs == [Fixtures.northA, Fixtures.southA])
        #expect(plan.rooms == before.rooms)
        #expect(plan.walls.map(\.start) == before.walls.map(\.start))
    }

    @Test("the thickness of all listed walls changes")
    func thicknessOfSeveralWalls() throws {
        let plan = try Fixtures.accepted(
            .setThickness(wallIDs: [Fixtures.eastA, Fixtures.westA], meters: 0.25),
            in: Fixtures.state(Fixtures.rectangle()), areas: [Fixtures.roomA: 12]
        ).state.plan

        #expect(plan.walls.map(\.thickness) == [0.1, 0.25, 0.1, 0.25])
    }

    @Test("a locked wall can change its height and thickness")
    func lockedWall() throws {
        let locked = Fixtures.state(Fixtures.rectangle(), locking: [Fixtures.northA])
        let state = try Fixtures.accepted(
            .setHeight(wallIDs: [Fixtures.northA], meters: 3), in: locked, areas: [Fixtures.roomA: 12]
        ).state

        #expect(state.locks == locked.locks)
    }

    @Test("one unknown wall refuses the whole change")
    func unknownWall() {
        let state = Fixtures.state(Fixtures.rectangle())
        let wallIDs = [Fixtures.northA, Fixtures.missing]

        #expect(Fixtures.refusal(of: .setHeight(wallIDs: wallIDs, meters: 2.8), in: state)
            == PlanEditFailure.wallNotFound)
        #expect(Fixtures.refusal(of: .setThickness(wallIDs: wallIDs, meters: 0.2), in: state)
            == PlanEditFailure.wallNotFound)
    }

    @Test("values out of range and values that are no numbers are refused")
    func invalidValues() {
        let state = Fixtures.state(Fixtures.rectangle())
        let wallIDs = [Fixtures.northA]

        for value in [0, 0.29, 10.1] {
            #expect(Fixtures.refusal(of: .setHeight(wallIDs: wallIDs, meters: value), in: state)
                == PlanEditFailure.valueOutOfRange(.wallHeight))
        }
        for value in [0, 0.019, 1.01] {
            #expect(Fixtures.refusal(of: .setThickness(wallIDs: wallIDs, meters: value), in: state)
                == PlanEditFailure.valueOutOfRange(.wallThickness))
        }
        #expect(Fixtures.refusal(of: .setHeight(wallIDs: wallIDs, meters: Double.nan), in: state)
            == PlanEditFailure.valueNotFinite(.wallHeight))
        #expect(Fixtures.refusal(of: .setThickness(wallIDs: wallIDs, meters: Double.infinity), in: state)
            == PlanEditFailure.valueNotFinite(.wallThickness))
    }

    @Test("a wall cannot become lower than its door")
    func lowerThanDoor() {
        // The door is 2.1 m high.
        let state = Fixtures.state(Fixtures.sharedPartition())
        let refusal = Fixtures.refusal(of: .setHeight(wallIDs: [Fixtures.partition], meters: 2), in: state)

        #expect(refusal == PlanEditFailure.featureDoesNotFit(
            featureName: "door", wallID: Fixtures.partition, wallName: "Shared wall 1"
        ))
    }
}
