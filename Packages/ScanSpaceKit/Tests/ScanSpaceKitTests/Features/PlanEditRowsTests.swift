import Foundation
import Testing
@testable import ScanSpaceKit

/// The names and lock marks `PlanEditRows` finds in one pass are the ones the slower
/// per-element lookups give.
@Suite("PlanEditRows lookups")
struct PlanEditRowsTests {
    private typealias Fixture = PlanEditorVMFixture

    private let style = PlanEditRows.Style(unit: .cm, locale: Locale(identifier: "en_US_POSIX"))

    /// The fixture plus a room without a name, a wall of a room that is not in the plan
    /// and two walls between them that belong to no room.
    private func mixedPlan() -> FloorPlan {
        var plan = Fixture.plan()
        let unnamed = Fixture.id(2)
        let missingRoom = Fixture.id(3)
        plan.rooms.append(FloorPlan.Room(
            id: unnamed, name: "  ", polygon: [
                Fixture.point(7, 0), Fixture.point(9, 0), Fixture.point(9, 3), Fixture.point(7, 3),
            ]
        ))
        func wall(_ number: UInt8, roomID: UUID?, x: Double) -> FloorPlan.Wall {
            FloorPlan.Wall(
                id: Fixture.id(number), roomID: roomID, start: Fixture.point(x, 0), end: Fixture.point(x, 3),
                thickness: 0.1, height: 2.5
            )
        }
        plan.walls.append(contentsOf: [
            wall(31, roomID: unnamed, x: 7),
            wall(32, roomID: nil, x: 8),
            wall(33, roomID: missingRoom, x: 10),
            wall(34, roomID: unnamed, x: 9),
            wall(35, roomID: missingRoom, x: 11),
        ])
        return plan
    }

    @Test func wallNamesAreTheOnesOfPlanElementNaming() {
        let plan = mixedPlan()
        let names = PlanEditRows.wallNames(in: plan)

        #expect(names.count == plan.walls.count)
        for wall in plan.walls {
            #expect(names[wall.id] == PlanElementNaming.wallName(wall.id, in: plan))
        }
        #expect(names[Fixture.wall2] == "Wall 2 of Living room")
        #expect(names[Fixture.id(34)] == "Wall 2 of Room 2")
        #expect(names[Fixture.id(32)] == "Shared wall 2")
        #expect(names[Fixture.id(35)] == "Shared wall 2")
    }

    @Test func elementsCarryTheSameLabelsAsTheTitles() {
        let plan = mixedPlan()
        let state = PlanEditState(
            plan: plan, locks: [WallLengthLock(wallID: Fixture.wall2, lengthMeters: 3)]
        )

        let elements = PlanEditRows.elements(of: state, style: style)

        #expect(elements.count == plan.walls.count + plan.wallFeatures.count)
        for element in elements {
            let title = PlanEditRows.title(of: element.selection, in: plan)
            #expect(element.accessibilityLabel.hasPrefix(title + ", "))
        }
        #expect(elements.filter(\.isLocked).map(\.selection) == [.wall(Fixture.wall2)])
        #expect(elements.first { $0.selection == .wall(Fixture.wall2) }?.accessibilityLabel
            == "Wall 2 of Living room, 300.0 cm, length locked")
        #expect(elements.first { $0.selection == .feature(Fixture.doorRef) }?.accessibilityLabel
            == "Door in Wall 1 of Living room, 90.0 cm wide")
    }

    @Test func dimensionsMarkTheLockedWallsOnly() {
        let state = PlanEditState(
            plan: Fixture.plan(), locks: [WallLengthLock(wallID: Fixture.wall3, lengthMeters: 4)]
        )

        let dimensions = PlanEditRows.dimensions(of: state, style: style)

        #expect(dimensions.map(\.isLocked) == [false, false, true, false, false])
        #expect(dimensions.map(\.text) == ["400.0 cm", "300.0 cm", "400.0 cm", "300.0 cm", "300.0 cm"])
    }
}
