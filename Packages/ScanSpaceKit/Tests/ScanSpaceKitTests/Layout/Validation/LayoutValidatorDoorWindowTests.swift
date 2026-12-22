import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutValidator doors and windows")
struct LayoutValidatorDoorWindowTests {
    typealias Support = ValidatorTestSupport

    static func box(_ number: UInt8 = 9) -> FurnitureItem {
        Support.item(number, .storage, width: 40, depth: 40, height: 80)
    }

    static func cupboard(_ number: UInt8 = 10) -> FurnitureItem {
        Support.item(number, .storage, width: 60, depth: 60, height: 80)
    }

    // MARK: Swing with a known side

    @Test("an item inside a known door swing blocks it")
    func insideSwing() throws {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()])
        // The hinge is at the door's start (3, 4) and the open leaf points to (3, 3.1).
        // The box (x 3.2…3.6, z 3.4…3.8) lies inside that quarter circle.
        let entry = Support.entry(Self.box(), x: 3.4, z: 3.6, id: 1)

        let report = Support.validate(plan, [entry], only: [.doors])

        #expect(Support.kinds(report) == [.doorSwingBlocked])
        let violation = try #require(report.violations.first)
        #expect(violation.featureID == Support.doorID)
        #expect(violation.roomID == Support.roomID)
        #expect(violation.message.contains("door 1"))
        #expect(violation.message.contains("0.90 m"))
        #expect(violation.message.contains("x: 3.00, y: 4.00"))
        #expect(violation.message.contains("at least"))
        #expect(violation.message.contains("away from door 1"))
        #expect(violation.userDescription.contains("door"))
        #expect(violation.region.count >= 3)
    }

    @Test("door labels from the feature labels are used")
    func doorFeatureLabel() {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()])
        let entry = Support.entry(Self.box(), x: 3.4, z: 3.6, id: 1)

        let report = Support.validate(
            plan, [entry],
            settings: Support.settings(only: [.doors]),
            featureLabels: [Support.doorID: "door d2"]
        )

        #expect(report.violations.first?.message.contains("door d2") == true)
    }

    @Test("an item just outside the swing arc is free")
    func justOutsideArc() {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()])
        // Nearest corner (3.67, 3.33) is 0.95 m from the hinge (3, 4) on the diagonal.
        let entry = Support.entry(Self.box(), x: 3.87, z: 3.13, id: 1)

        let report = Support.validate(plan, [entry], only: [.doors])

        #expect(report.isValid)
    }

    @Test("on the side the door does not swing to, only the doorway strip must stay free")
    func nonSwingSide() throws {
        // The door at x = 4 swings into room B (+x); room A only keeps the 0.375 m doorway.
        let plan = Support.twoRoomPlan()
        let beyondStrip = Support.entry(Self.cupboard(), x: 3.3, z: 1.95, id: 1)
        let inStrip = Support.entry(Self.cupboard(11), x: 3.5, z: 1.95, id: 2)

        let free = Support.validate(plan, [beyondStrip], only: [.doors])
        let blocked = Support.validate(plan, [inStrip], only: [.doors])

        #expect(free.isValid)
        #expect(Support.kinds(blocked) == [.doorwayBlocked])
        let violation = try #require(blocked.violations.first)
        #expect(violation.featureID == Support.doorID)
        #expect(violation.roomID == Support.roomID)
        #expect(violation.message.contains("0.17 m") || violation.message.contains("0.18 m"))
    }

    @Test("an item in the swing reports the swing only, not the doorway as well")
    func oneViolationPerDoor() {
        let plan = Support.twoRoomPlan()
        // x 4.0…4.6 in room B, right in front of the door: inside the sector and the strip.
        let entry = Support.entry(Self.cupboard(), x: 4.3, z: 1.95, id: 1)

        let report = Support.validate(plan, [entry], only: [.doors])

        #expect(Support.kinds(report) == [.doorSwingBlocked])
    }

    // MARK: Unknown swing

    @Test("a door with an unknown swing keeps its width free on both sides")
    func unknownSwingBlocksBothSides() {
        let plan = Support.twoRoomPlan(swing: nil)
        let roomASide = Support.entry(Self.cupboard(), x: 3.3, z: 1.95, id: 1)
        let roomBSide = Support.entry(Self.cupboard(11), x: 4.7, z: 1.95, id: 2)
        let farAway = Support.entry(Self.cupboard(12), x: 2.5, z: 1.95, id: 3)

        let report = Support.validate(plan, [roomASide, roomBSide, farAway], only: [.doors])

        #expect(Support.kinds(report) == [.doorSwingBlocked, .doorSwingBlocked])
        #expect(report.violations.map(\.placementIDs) == [[Support.placementID(1)], [Support.placementID(2)]])
        #expect(report.violations.first?.message.contains("unknown") == true)
    }

    // MARK: Openings

    @Test("an item in front of a passage opening blocks the doorway")
    func openingDoorway() throws {
        let plan = Support.twoRoomPlan(useOpening: true)
        let entry = Support.entry(Self.cupboard(), x: 3.5, z: 1.95, id: 1)

        let report = Support.validate(plan, [entry], only: [.doors])

        #expect(Support.kinds(report) == [.doorwayBlocked])
        let violation = try #require(report.violations.first)
        #expect(violation.featureID == Support.openingID)
        #expect(violation.message.contains("opening 1"))
    }

    @Test("an opening with a high sill is not a doorway")
    func highSillOpening() {
        let plan = Support.twoRoomPlan(useOpening: true, openingSill: 0.9)
        let entry = Support.entry(Self.cupboard(), x: 3.5, z: 1.95, id: 1)

        let report = Support.validate(plan, [entry], only: [.doors])

        #expect(report.isValid)
    }

    // MARK: Windows

    @Test("a tall wardrobe in front of a window blocks it")
    func tallWardrobeBlocksWindow() throws {
        let plan = Support.rectanglePlan(windows: [Support.northWindow()])
        // x 1.3…2.3, z 0…0.6, 2 m tall.
        let entry = Support.entry(Support.wardrobe(), x: 1.8, z: 0.3, id: 1)

        let report = Support.validate(plan, [entry], only: [.windows])

        #expect(Support.kinds(report) == [.windowBlocked])
        let violation = try #require(report.violations.first)
        #expect(violation.featureID == Support.windowID)
        #expect(violation.roomID == Support.roomID)
        #expect(violation.message.contains("window 1"))
        #expect(violation.message.contains("2.00 m"))
        #expect(violation.message.contains("0.50 m"))
        #expect(violation.userDescription.contains("200 cm"))
        #expect(violation.userDescription.contains("window"))
    }

    @Test("a low sideboard below the sill does not block the window")
    func lowSideboard() {
        let plan = Support.rectanglePlan(windows: [Support.northWindow()])
        let sideboard = Support.item(12, .storage, width: 100, depth: 40, height: 80)
        let entry = Support.entry(sideboard, x: 1.8, z: 0.2, id: 1)

        let report = Support.validate(plan, [entry], only: [.windows])

        #expect(report.isValid)
    }

    @Test("a tall wardrobe beyond the window distance does not block it")
    func beyondWindowDistance() {
        let plan = Support.rectanglePlan(windows: [Support.northWindow()])
        // z 0.55…1.15: 5 cm beyond the 0.5 m zone.
        let entry = Support.entry(Support.wardrobe(), x: 1.8, z: 0.85, id: 1)

        let report = Support.validate(plan, [entry], only: [.windows])

        #expect(report.isValid)
    }

    @Test("an item taller than the threshold but below a high sill does not block the window")
    func belowHighSill() {
        let window = FloorPlan.Window(
            id: Support.windowID, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.6, z: 0),
            height: 0.6, sillHeight: 1.5
        )
        let shelf = Support.item(13, .bookshelf, width: 100, depth: 30, height: 140)
        let entry = Support.entry(shelf, x: 1.8, z: 0.15, id: 1)

        let report = Support.validate(Support.rectanglePlan(windows: [window]), [entry], only: [.windows])

        #expect(report.isValid)
    }

    // MARK: Open-plan boundaries

    /// Two 4 × 4 m rooms whose shared side (x = 4) is one 4 m wide opening.
    static func openPlan() -> FloorPlan {
        var plan = Support.twoRoomPlan()
        plan.doors = []
        plan.openings = [
            FloorPlan.Opening(
                id: Support.openingID, wallID: Support.sharedWallID,
                start: PlanPoint(x: 4, z: 0), end: PlanPoint(x: 4, z: 4), height: 2.5
            ),
        ]
        return plan
    }

    @Test("furniture in a part of a wide opening leaves enough room to pass")
    func wideOpeningPartlyCovered() {
        // x 3.3…3.9, z 0…1.8: 2.2 m of the opening stay free.
        let shelf = Support.item(40, .storage, width: 60, depth: 180, height: 80)

        let report = Support.validate(Self.openPlan(), [Support.entry(shelf, x: 3.6, z: 0.9, id: 1)], only: [.doors])

        #expect(report.isValid)
    }

    @Test("a wide opening without a 0.75 m passage is blocked")
    func wideOpeningClosed() {
        // z 0…1.8 and 2.2…4.0: only 0.4 m between them.
        let shelf = Support.item(40, .storage, width: 60, depth: 180, height: 80)
        let entries = [
            Support.entry(shelf, x: 3.6, z: 0.9, id: 1),
            Support.entry(shelf, x: 3.6, z: 3.1, id: 2),
        ]

        let report = Support.validate(Self.openPlan(), entries, only: [.doors])

        #expect(Support.kinds(report) == [.doorwayBlocked, .doorwayBlocked])
    }

    @Test("furniture in the middle of a wide opening does not cut the rooms off")
    func wideOpeningStaysReachable() {
        // z 1.5…2.5 in front of the opening's middle; both sides stay open.
        let shelf = Support.item(41, .table, width: 40, depth: 100, height: 75)

        let report = Support.validate(
            Self.openPlan(), [Support.entry(shelf, x: 3.7, z: 2, id: 1)], only: [.reachability]
        )

        #expect(report.isValid)
    }
}
