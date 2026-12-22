import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutValidator settings, determinism and robustness")
struct LayoutValidatorRobustnessTests {
    typealias Support = ValidatorTestSupport

    // MARK: Switching checks off

    /// One layout per check that breaks exactly that check (and maybe others).
    static func breaking(_ check: LayoutValidationCheck) -> (FloorPlan, [ResolvedPlacement]) {
        switch check {
        case .roomBounds:
            return (Support.rectanglePlan(), [Support.entry(Support.wardrobe(), x: 0.45, z: 1, id: 1)])
        case .walls:
            let partition = Support.wall(Support.partitionID, PlanPoint(x: 2.5, z: 0), PlanPoint(x: 2.5, z: 2))
            return (Support.rectanglePlan(extraWalls: [partition]), [Support.entry(Support.wardrobe(), x: 2.5, z: 1, id: 1)])
        case .overlaps:
            return (Support.rectanglePlan(), [
                Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1),
                Support.entry(Support.wardrobe(4), x: 1.5, z: 1, id: 2),
            ])
        case .doors:
            let box = Support.item(9, .storage, width: 40, depth: 40, height: 80)
            return (Support.rectanglePlan(doors: [Support.southDoor()]), [Support.entry(box, x: 3.4, z: 3.6, id: 1)])
        case .clearance:
            return (Support.rectanglePlan(), [
                Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1),
                Support.entry(Support.wardrobe(4), x: 1, z: 2, id: 2),
            ])
        case .reachability:
            let cupboard = Support.item(30, .storage, width: 40, depth: 40, height: 80, front: .negativeZ)
            return (Support.rectanglePlan(), [Support.entry(cupboard, x: 2.5, z: 0.5, id: 1)])
        case .windows:
            return (Support.rectanglePlan(windows: [Support.northWindow()]), [Support.entry(Support.wardrobe(), x: 1.8, z: 0.3, id: 1)])
        case .access:
            let sofa = Support.item(42, .sofa, width: 200, depth: 90, height: 80, front: .negativeZ)
            return (Support.rectanglePlan(), [Support.entry(sofa, x: 2.5, z: 0.45, id: 1)])
        }
    }

    @Test("each check reports its violations when on and is silent when removed", arguments: LayoutValidationCheck.allCases)
    func checkCanBeSwitchedOff(check: LayoutValidationCheck) {
        let (plan, entries) = Self.breaking(check)
        var withoutCheck = LayoutValidatorSettings.default
        withoutCheck.enabledChecks.remove(check)

        let on = Support.validate(plan, entries)
        let off = Support.validate(plan, entries, settings: withoutCheck)

        #expect(on.violations.contains { $0.kind.check == check })
        #expect(!off.violations.contains { $0.kind.check == check })
    }

    @Test("with every check off nothing is reported")
    func everythingOff() {
        let (plan, entries) = Self.breaking(.overlaps)

        let report = Support.validate(plan, entries, settings: Support.settings(only: []))

        #expect(report.isValid)
    }

    // MARK: Determinism

    static func messyLayout() -> (FloorPlan, [ResolvedPlacement]) {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()], windows: [Support.northWindow()])
        let entries = [
            Support.entry(Support.wardrobe(), x: 1.8, z: 0.3, id: 1),
            Support.entry(Support.wardrobe(4), x: 2.3, z: 0.3, id: 2),
            Support.entry(Support.wardrobe(5), x: 1.8, z: 1.3, id: 3),
            Support.entry(Support.item(9, .storage, width: 40, depth: 40, height: 80), x: 3.4, z: 3.6, id: 4),
            Support.entry(Support.wardrobe(6), x: 0.45, z: 3, id: 5),
        ]
        return (plan, entries)
    }

    @Test("the same input gives equal reports with identical texts")
    func sameInputSameReport() {
        let (plan, entries) = Self.messyLayout()

        let first = Support.validate(plan, entries)
        let second = Support.validate(plan, entries)

        #expect(!first.isValid)
        #expect(first == second)
        #expect(first.violations.map(\.message) == second.violations.map(\.message))
    }

    /// Kind, feature, room and the placements regardless of their order.
    static func signature(_ violation: LayoutViolation) -> String {
        let placements = violation.placementIDs.map(\.uuidString).sorted().joined(separator: "+")
        let feature = violation.featureID?.uuidString ?? "-"
        let room = violation.roomID?.uuidString ?? "-"
        return [violation.kind.rawValue, placements, feature, room].joined(separator: "|")
    }

    @Test("violations follow the placement order of the layout")
    func orderFollowsPlacements() {
        let (plan, entries) = Self.messyLayout()
        let labels: [UUID: String] = [Support.roomID: "room r1 \"Living room\"", Support.doorID: "door d1"]
        let reversedEntries = Array(entries.reversed())

        let forward = Support.validate(plan, entries, featureLabels: labels)
        let backward = Support.validate(plan, reversedEntries, featureLabels: labels)

        #expect(Set(forward.violations.map(Self.signature)) == Set(backward.violations.map(Self.signature)))
        let forwardOverlaps = forward.violations(of: .itemOverlap).map(\.placementIDs)
        let backwardOverlaps = backward.violations(of: .itemOverlap).map(\.placementIDs)
        #expect(forwardOverlaps.first == [Support.placementID(1), Support.placementID(2)])
        #expect(backwardOverlaps.first == [Support.placementID(2), Support.placementID(1)])
    }

    @Test("shuffling the plan's elements keeps the same violations when labels are given")
    func shuffledPlan() {
        let (plan, entries) = Self.messyLayout()
        var shuffled = plan
        shuffled.walls.reverse()
        let labels: [UUID: String] = [
            Support.roomID: "room r1 \"Living room\"", Support.doorID: "door d1", Support.windowID: "window w1",
        ]

        let original = Support.validate(plan, entries, featureLabels: labels)
        let reordered = Support.validate(shuffled, entries, featureLabels: labels)

        #expect(original == reordered)
    }

    // MARK: Degenerate input

    @Test("rooms with fewer than three corners or no area are ignored without crashing")
    func degenerateRooms() {
        let plan = FloorPlan(rooms: [
            FloorPlan.Room(id: Support.roomID, name: "Line", polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 5, z: 0)]),
            FloorPlan.Room(
                id: Support.secondRoomID, name: "Flat",
                polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 1, z: 0), PlanPoint(x: 2, z: 0)]
            ),
            FloorPlan.Room(id: Support.lRoomID, name: "", polygon: []),
        ])
        let entry = Support.entry(Support.wardrobe(), x: 1, z: 0, id: 1, roomID: Support.roomID)

        let report = Support.validate(plan, [entry])

        #expect(Support.kinds(report) == [.outsideRoom])
    }

    @Test("non-finite coordinates and sizes never crash", arguments: [Double.nan, .infinity, -.infinity])
    func nonFiniteValues(value: Double) {
        let badRoom = FloorPlan.Room(
            id: Support.secondRoomID, name: "Broken",
            polygon: [PlanPoint(x: value, z: 0), PlanPoint(x: 9, z: 0), PlanPoint(x: 9, z: 4)]
        )
        var plan = Support.rectanglePlan(
            doors: [FloorPlan.Door(start: PlanPoint(x: value, z: 4), end: PlanPoint(x: 1, z: 4), height: 2)],
            windows: [FloorPlan.Window(start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: value), height: 1, sillHeight: value)],
            openings: [FloorPlan.Opening(start: PlanPoint(x: 0, z: value), end: PlanPoint(x: 0, z: 1), height: 2)],
            extraWalls: [Support.wall(Support.partitionID, PlanPoint(x: value, z: 1), PlanPoint(x: 2, z: 2))],
            objects: [
                FloorPlan.ExistingObject(
                    category: PlanObjectCategory.sink, center: PlanPoint(x: value, z: 1),
                    width: 0.5, depth: value, height: 0.9, rotationDegrees: value
                ),
            ]
        )
        plan.rooms.append(badRoom)
        let badSize = Support.item(50, .bed, width: value, depth: 200, height: value)
        let entries = [
            Support.entry(Support.wardrobe(), x: value, z: 1, id: 1),
            Support.entry(Support.wardrobe(4), x: 1, z: 1, rotation: value, id: 2),
            Support.entry(badSize, x: 2, z: 2, id: 3),
            Support.entry(Support.wardrobe(5), x: 3.5, z: 1.5, id: 4),
        ]
        var settings = LayoutValidatorSettings.default
        settings.minClearanceMeters = value
        settings.gridResolutionMeters = value

        let report = Support.validate(plan, entries, settings: settings)

        // Only the usable wardrobe is checked, and it stands freely in the room.
        #expect(report.violations.allSatisfy { $0.placementIDs.allSatisfy { $0 == Support.placementID(4) } })
    }

    @Test("zero-size items, zero-length doors, windows and walls are skipped")
    func zeroLengths() {
        let point = PlanPoint(x: 2, z: 4)
        let plan = Support.rectanglePlan(
            doors: [FloorPlan.Door(start: point, end: point, height: 2, swing: DoorSwing(hinge: .start, side: .left))],
            windows: [FloorPlan.Window(start: point, end: point, height: 1, sillHeight: 0.9)],
            openings: [FloorPlan.Opening(start: point, end: point, height: 2)],
            extraWalls: [Support.wall(Support.partitionID, PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 2))]
        )
        let flat = Support.item(51, .storage, width: 0, depth: 40, height: 80)
        let entries = [
            Support.entry(flat, x: 2, z: 2, id: 1),
            Support.entry(Support.wardrobe(), x: 2, z: 3.69, id: 2),
        ]

        let report = Support.validate(plan, entries)

        #expect(report.violations.allSatisfy { !$0.placementIDs.contains(Support.placementID(1)) })
        #expect(report.violations(of: .doorSwingBlocked).isEmpty)
        #expect(report.violations(of: .wallCollision).isEmpty)
        #expect(report.violations(of: .windowBlocked).isEmpty)
    }

    @Test("a placement whose room id points to a missing room uses the room around its centre")
    func missingRoomID() {
        let entry = Support.entry(Support.wardrobe(), x: 2.5, z: 0.3, id: 1, roomID: RoomTestIDs.id(250))

        let report = Support.validate(Support.rectanglePlan(), [entry])

        #expect(report.isValid)
    }

    @Test("200 placements are validated quickly")
    func manyPlacements() {
        let side: Double = 20
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: side, z: 0), PlanPoint(x: side, z: side), PlanPoint(x: 0, z: side),
        ]
        let door = FloorPlan.Door(start: PlanPoint(x: 9, z: side), end: PlanPoint(x: 10, z: side), height: 2)
        let plan = FloorPlan(rooms: [FloorPlan.Room(id: Support.roomID, name: "Hall", polygon: corners)], doors: [door])
        let cupboard = Support.item(30, .storage, width: 50, depth: 50, height: 80)
        var entries: [ResolvedPlacement] = []
        for index in 0..<200 {
            let column: Double = Double(index % 15)
            let row: Double = Double(index / 15)
            let x: Double = 0.8 + column * 1.3
            let z: Double = 0.8 + row * 1.3
            let placement = FurniturePlacement(itemID: cupboard.id, position: PlanPoint(x: x, z: z))
            entries.append(ResolvedPlacement(placement: placement, item: cupboard))
        }
        let clock = ContinuousClock()

        let start = clock.now
        let report = Support.validate(plan, entries)
        let elapsed = clock.now - start

        #expect(report.violations(of: .itemOverlap).isEmpty)
        #expect(report.violations(of: .outsideRoom).isEmpty)
        #expect(elapsed < .seconds(20))
    }

    @Test("the bundled sample apartment with an empty layout is valid")
    func sampleApartment() throws {
        let plan = try SampleFloorPlan.apartment()

        let report = Support.validate(plan, [])

        #expect(report.isValid)
    }

    @Test("a single bed in the sample bedroom against the wall is valid")
    func sampleApartmentBed() throws {
        let plan = try SampleFloorPlan.apartment()
        let bed = Support.item(40, .bed, width: 90, depth: 200, height: 50)
        // Bedroom x 5…8.5, z 0…3.2: the bed (x 7.6…8.5, z 0…2) stands in the north-east
        // corner with its +x side on the east wall and its −x side free.
        let entry = Support.entry(bed, x: 8.05, z: 1.0, id: 1)

        let report = Support.validate(plan, [entry], only: [.roomBounds, .walls, .overlaps, .access])

        #expect(report.isValid)
    }
}
