import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutValidator clearance and reachability")
struct LayoutValidatorClearanceTests {
    typealias Support = ValidatorTestSupport

    // MARK: Gaps between items

    @Test("a 0.40 m gap between two wardrobes is too narrow")
    func narrowGap() throws {
        // z 0.7…1.3 and 1.7…2.3.
        let first = Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1)
        let second = Support.entry(Support.wardrobe(4), x: 1, z: 2, id: 2)

        let report = Support.validate(Support.rectanglePlan(), [first, second], only: [.clearance])

        #expect(Support.kinds(report) == [.clearanceTooNarrow])
        let violation = try #require(report.violations.first)
        #expect(violation.placementIDs == [Support.placementID(1), Support.placementID(2)])
        #expect(violation.roomID == Support.roomID)
        #expect(violation.message.contains("0.40 m"))
        #expect(violation.message.contains("0.75 m"))
        #expect(violation.message.contains("0.35 m"))
        #expect(violation.message.contains("0.10 m"))
        #expect(violation.userDescription.contains("40 cm"))
        #expect(violation.userDescription.contains("75 cm"))
        #expect(violation.region.count >= 3)
    }

    @Test("items standing side by side (5 cm) or 0.80 m apart are fine", arguments: [2.05, 2.8])
    func acceptableGaps(secondX: Double) {
        let first = Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1)
        let second = Support.entry(Support.wardrobe(4), x: secondX, z: 1, id: 2)

        let report = Support.validate(Support.rectanglePlan(), [first, second], only: [.clearance])

        #expect(report.isValid)
    }

    @Test("chairs are exempt from the gap check")
    func chairsExempt() {
        let wardrobe = Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1)
        // z 1.625…2.075: 0.325 m from the wardrobe and 0.3 m from the other chair.
        let chair = Support.entry(Support.chair(), x: 1, z: 1.85, id: 2)
        let otherChair = Support.entry(Support.chair(5), x: 1.75, z: 1.85, id: 3)

        let report = Support.validate(Support.rectanglePlan(), [wardrobe, chair, otherChair], only: [.clearance])

        #expect(report.isValid)
    }

    @Test("items in different rooms are not compared")
    func differentRooms() {
        let plan = Support.twoRoomPlan()
        let left = Support.entry(Support.wardrobe(), x: 3.5, z: 0.5, rotation: 90, id: 1)
        let right = Support.entry(Support.wardrobe(4), x: 4.5, z: 0.5, rotation: 90, id: 2)

        let report = Support.validate(plan, [left, right], only: [.clearance])

        #expect(report.isValid)
    }

    // MARK: Reachability

    /// Doors in the west (x = 0) and east (x = 5) walls of the 5 × 4 room.
    static func twoDoorPlan() -> FloorPlan {
        let west = FloorPlan.Door(
            id: Support.doorID, start: PlanPoint(x: 0, z: 1.5), end: PlanPoint(x: 0, z: 2.5), height: 2
        )
        let east = FloorPlan.Door(
            id: Support.secondDoorID, start: PlanPoint(x: 5, z: 1.5), end: PlanPoint(x: 5, z: 2.5), height: 2
        )
        return Support.rectanglePlan(doors: [west, east])
    }

    /// Tables 0.6 × 1.0 m at x 3.2…3.8 covering z 0…4, without the ones at `gaps`
    /// (indices 0…3 from the top), plus a cupboard behind them facing −z.
    static func rowLayout(gaps: Set<Int> = []) -> [ResolvedPlacement] {
        var entries: [ResolvedPlacement] = []
        for index in 0..<4 where !gaps.contains(index) {
            let z: Double = Double(index) + 0.5
            let number = UInt8(index + 1)
            entries.append(Support.entry(Support.table(20 + number), x: 3.5, z: z, id: number))
        }
        let cupboard = Support.item(30, .storage, width: 40, depth: 40, height: 80, front: .negativeZ)
        entries.append(Support.entry(cupboard, x: 4.4, z: 3.75, id: 10))
        return entries
    }

    @Test("an empty room with two doors is reachable")
    func emptyRoomReachable() {
        let report = Support.validate(Self.twoDoorPlan(), [], only: [.reachability])

        #expect(report.isValid)
    }

    @Test("a row of furniture cutting the room in two makes the second door and the item behind it unreachable")
    func rowCutsRoom() throws {
        let report = Support.validate(Self.twoDoorPlan(), Self.rowLayout(), only: [.reachability])

        #expect(Support.kinds(report) == [.doorUnreachable, .itemUnreachable])
        let door = try #require(report.violations(of: .doorUnreachable).first)
        #expect(door.featureID == Support.secondDoorID)
        #expect(door.roomID == Support.roomID)
        #expect(door.placementIDs.isEmpty)
        #expect(door.message.contains("door 2"))
        #expect(door.message.contains("0.75 m"))
        let item = try #require(report.violations(of: .itemUnreachable).first)
        #expect(item.placementIDs == [Support.placementID(10)])
        // Fifth entry of the layout: four tables, then the cupboard.
        #expect(item.message.contains("placement 5"))
        #expect(item.message.contains("facing -y"))
        #expect(item.userDescription.contains("Storage"))
    }

    @Test("a gap in the row reconnects both halves")
    func gapInRow() {
        let report = Support.validate(Self.twoDoorPlan(), Self.rowLayout(gaps: [1]), only: [.reachability])

        #expect(report.isValid)
    }

    @Test("an item standing right in front of the only door makes the door unreachable")
    func doorBlockedByItem() throws {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()])
        // x 3.0…4.0, z 3.4…4.0: right in front of the door.
        let table = Support.entry(Support.table(21, width: 100, depth: 60), x: 3.5, z: 3.7, id: 1)

        let report = Support.validate(plan, [table], only: [.reachability])

        #expect(Support.kinds(report) == [.doorUnreachable])
        #expect(report.violations.first?.featureID == Support.doorID)
    }

    @Test("a room without doors uses its largest free area and reports no door")
    func roomWithoutDoors() {
        let cupboard = Support.item(30, .storage, width: 40, depth: 40, height: 80)
        let entry = Support.entry(cupboard, x: 2.5, z: 0.2, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [entry], only: [.reachability])

        #expect(report.isValid)
    }

    @Test("an item facing a wall closely cannot be reached")
    func facingWall() {
        let cupboard = Support.item(30, .storage, width: 40, depth: 40, height: 80, front: .negativeZ)
        // Front edge at z = 0.3: 0.3 m from the north wall, less than the walking width.
        let entry = Support.entry(cupboard, x: 2.5, z: 0.5, id: 1)

        let report = Support.validate(Support.rectanglePlan(doors: [Support.southDoor()]), [entry], only: [.reachability])

        #expect(Support.kinds(report) == [.itemUnreachable])
    }

    @Test("chairs do not block walking paths")
    func chairsDoNotBlock() {
        var entries = Self.rowLayout(gaps: [1])
        // Two chairs in the gap of the row.
        entries.append(Support.entry(Support.chair(), x: 3.3, z: 1.5, id: 20))
        entries.append(Support.entry(Support.chair(5), x: 3.7, z: 1.5, id: 21))

        let report = Support.validate(Self.twoDoorPlan(), entries, only: [.reachability])

        #expect(report.isValid)
    }

    // MARK: Closed rows

    /// Two 0.9 m beds side by side with 0.4 m between them and a nightstand at `standZ`.
    private static func bedRow(standZ: Double) -> [ResolvedPlacement] {
        let nightstand = Support.item(32, .storage, width: 40, depth: 40, height: 50)
        return [
            Support.entry(Support.item(30, .bed, width: 90, depth: 200, height: 50), x: 0.45, z: 1, id: 1),
            Support.entry(nightstand, x: 1.1, z: standZ, id: 2),
            Support.entry(Support.item(31, .bed, width: 90, depth: 200, height: 50), x: 1.75, z: 1, id: 3),
        ]
    }

    @Test("a nightstand that fills the gap between two beds closes it")
    func filledGap() {
        let report = Support.validate(Support.rectanglePlan(), Self.bedRow(standZ: 0.2), only: [.clearance])

        #expect(report.isValid)
    }

    @Test("a nightstand somewhere else does not close the gap between the beds")
    func unfilledGap() {
        let report = Support.validate(Support.rectanglePlan(), Self.bedRow(standZ: 3), only: [.clearance])

        #expect(Support.kinds(report) == [.clearanceTooNarrow])
        #expect(report.violations.first?.placementIDs == [Support.placementID(1), Support.placementID(3)])
    }

    // MARK: Interior doorways and full rooms

    /// The 5 × 4 room divided by a partition at x = 2.5, entered from the west.
    private static func dividedPlan(hasInteriorDoor: Bool) -> FloorPlan {
        let entrance = FloorPlan.Door(
            id: Support.doorID, wallID: Support.westWallID,
            start: PlanPoint(x: 0, z: 1.5), end: PlanPoint(x: 0, z: 2.4), height: 2
        )
        let interior = FloorPlan.Door(
            id: Support.secondDoorID, wallID: Support.partitionID,
            start: PlanPoint(x: 2.5, z: 1.5), end: PlanPoint(x: 2.5, z: 2.4), height: 2
        )
        return Support.rectanglePlan(
            doors: hasInteriorDoor ? [entrance, interior] : [entrance],
            extraWalls: [Support.wall(Support.partitionID, PlanPoint(x: 2.5, z: 0), PlanPoint(x: 2.5, z: 4))]
        )
    }

    @Test("a door in a partition leads to the other half of the room", arguments: [true, false])
    func partitionWithDoor(hasInteriorDoor: Bool) {
        let entry = Support.entry(Support.wardrobe(), x: 4, z: 0.3, id: 1)

        let report = Support.validate(
            Self.dividedPlan(hasInteriorDoor: hasInteriorDoor), [entry], only: [.reachability]
        )

        let expected: [LayoutViolationKind] = hasInteriorDoor ? [] : [.itemUnreachable]
        #expect(Support.kinds(report) == expected)
    }

    @Test("a bed that fills the room makes its door and itself unreachable")
    func noFreeCellLeft() {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 1.6, z: 0), PlanPoint(x: 1.6, z: 2.2), PlanPoint(x: 0, z: 2.2),
        ]
        let door = FloorPlan.Door(
            id: Support.doorID, start: PlanPoint(x: 0.3, z: 2.2), end: PlanPoint(x: 1.2, z: 2.2), height: 2
        )
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: Support.roomID, name: "Closet", polygon: corners)],
            doors: [door]
        )
        let bed = Support.item(33, .bed, width: 140, depth: 200, height: 50)

        let report = Support.validate(plan, [Support.entry(bed, x: 0.8, z: 1.05, id: 1)], only: [.reachability])

        #expect(Support.kinds(report) == [.doorUnreachable, .itemUnreachable])
    }
}
