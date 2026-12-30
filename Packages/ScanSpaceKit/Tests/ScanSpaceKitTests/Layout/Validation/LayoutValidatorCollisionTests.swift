import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutValidator room bounds, walls and overlaps")
struct LayoutValidatorCollisionTests {
    typealias Support = ValidatorTestSupport

    static let collisionChecks: Set<LayoutValidationCheck> = [.roomBounds, .walls, .overlaps]

    // MARK: Empty layout

    @Test("an empty layout in a room with a door is valid with every check on")
    func emptyLayoutIsValid() {
        let plan = Support.rectanglePlan(doors: [Support.southDoor()], windows: [Support.northWindow()])

        let report = Support.validate(plan, [])

        #expect(report.isValid)
        #expect(report == .valid)
    }

    // MARK: Room bounds

    @Test("an item flush against a wall is inside the room")
    func flushAgainstWallIsValid() {
        // x 0…1, z 0…0.6: touching the north and west walls.
        let wardrobe = Support.entry(Support.wardrobe(), x: 0.5, z: 0.3, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [wardrobe], only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("an item 5 cm through a wall is outside the room, with the measured protrusion")
    func fiveCentimetresThroughWall() throws {
        // x −0.05…0.95.
        let wardrobe = Support.entry(Support.wardrobe(), x: 0.45, z: 1, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [wardrobe], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.outsideRoom])
        let violation = try #require(report.violations.first)
        #expect(violation.placementIDs == [Support.placementID(1)])
        #expect(violation.itemIDs == [Support.itemID(1)])
        #expect(violation.roomID == Support.roomID)
        #expect(violation.message.contains("placement 1 (\"Wardrobe\")"))
        #expect(violation.message.contains("0.05 m"))
        #expect(violation.message.contains("room \"Living room\""))
        #expect(violation.message.contains("x: 0.45, y: 1.00"))
        #expect(violation.userDescription.contains("Wardrobe"))
        #expect(violation.userDescription.contains("Living room"))
        #expect(violation.userDescription.contains("5 cm"))
        #expect(!violation.region.isEmpty)
    }

    @Test("boundary walls never produce a wall collision")
    func boundaryWallsAreNotObstacles() {
        let poking = Support.entry(Support.wardrobe(), x: 0.45, z: 1, id: 1)
        let flush = Support.entry(Support.wardrobe(4), x: 4.5, z: 3.7, id: 2)

        let report = Support.validate(Support.rectanglePlan(), [poking, flush], only: Self.collisionChecks)

        #expect(report.violations(of: .wallCollision).isEmpty)
        #expect(Support.kinds(report) == [.outsideRoom])
    }

    @Test("a square rotated 45 degrees in the middle of the room is inside")
    func rotatedInside() {
        let box = Support.item(5, .storage, width: 100, depth: 100, height: 80)
        let entry = Support.entry(box, x: 2.5, z: 2, rotation: 45, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [entry], only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a square rotated 45 degrees in a corner pokes out of the room")
    func rotatedPokingOutOfCorner() {
        // Half diagonal 0.71 m from a centre 0.5 m from both walls.
        let box = Support.item(5, .storage, width: 100, depth: 100, height: 80)
        let entry = Support.entry(box, x: 0.5, z: 0.5, rotation: 45, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [entry], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.outsideRoom])
        #expect(report.violations.first?.message.contains("0.21 m") == true)
    }

    @Test("an item fitting into the inner corner of an L-shaped room is inside")
    func lShapedInnerCornerFit() {
        let box = Support.item(5, .storage, width: 100, depth: 100, height: 80)
        // x 1…2, z 1…2: touches the inner corner (2, 2).
        let entry = Support.entry(box, x: 1.5, z: 1.5, id: 1, roomID: Support.lRoomID)

        let report = Support.validate(Support.lShapedPlan(), [entry], only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a long item straddling the inner corner of an L-shaped room is outside, though all corners are inside")
    func lShapedInnerCornerStraddle() throws {
        // 1.5 × 0.2 m turned 45°, centred on (2.1, 2.1): its corners lie in both arms of
        // the L, its middle crosses the cut-out.
        let plank = Support.item(6, .bookshelf, width: 150, depth: 20, height: 80)
        let entry = Support.entry(plank, x: 2.1, z: 2.1, rotation: 45, id: 1, roomID: Support.lRoomID)

        let report = Support.validate(Support.lShapedPlan(), [entry], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.outsideRoom])
        let violation = try #require(report.violations.first)
        #expect(violation.roomID == Support.lRoomID)
        #expect(violation.message.contains("crosses the outline"))
        #expect(violation.message.contains("room \"Hall\""))
    }

    @Test("an item whose centre is outside every room is not inside any room")
    func centreOutsideEveryRoom() throws {
        let entry = Support.entry(Support.wardrobe(), x: 7, z: 2, id: 1)

        let report = Support.validate(Support.rectanglePlan(), [entry], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.outsideRoom])
        let violation = try #require(report.violations.first)
        #expect(violation.roomID == nil)
        #expect(violation.message.contains("not inside any room"))
        #expect(violation.userDescription.contains("not inside any room"))
    }

    // MARK: Walls and fixed objects

    @Test("an item crossing an interior partition collides with the wall")
    func partitionCrossed() throws {
        let partition = Support.wall(Support.partitionID, PlanPoint(x: 2.5, z: 0), PlanPoint(x: 2.5, z: 2))
        let plan = Support.rectanglePlan(extraWalls: [partition])
        // x 2…3 straddles the partition at x = 2.5.
        let entry = Support.entry(Support.wardrobe(), x: 2.5, z: 1, id: 1)

        let report = Support.validate(plan, [entry], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.wallCollision])
        let violation = try #require(report.violations.first)
        #expect(violation.featureID == Support.partitionID)
        #expect(violation.message.contains("x: 2.50, y: 0.00"))
        #expect(violation.message.contains("0.50 m"))
    }

    @Test("an item flush against an interior partition and one beyond its end are valid")
    func partitionFlushAndBeyondEnd() {
        let partition = Support.wall(Support.partitionID, PlanPoint(x: 2.5, z: 0), PlanPoint(x: 2.5, z: 2))
        let plan = Support.rectanglePlan(extraWalls: [partition])
        let flush = Support.entry(Support.wardrobe(), x: 3.0, z: 1, id: 1)
        let beyond = Support.entry(Support.wardrobe(4), x: 2.5, z: 3, id: 2)

        let report = Support.validate(plan, [flush, beyond], only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a fixed sink is an obstacle while a scanned sofa is ignored")
    func fixedObjectCollision() throws {
        let sink = FloorPlan.ExistingObject(
            id: Support.sinkID, category: PlanObjectCategory.sink, roomID: Support.roomID,
            center: PlanPoint(x: 2.5, z: 0.3), width: 0.8, depth: 0.6, height: 0.9
        )
        let sofa = FloorPlan.ExistingObject(
            id: Support.scannedSofaID, category: PlanObjectCategory.sofa, roomID: Support.roomID,
            center: PlanPoint(x: 2.5, z: 2.5), width: 2.0, depth: 0.9, height: 0.8
        )
        let plan = Support.rectanglePlan(objects: [sink, sofa])
        let onSink = Support.entry(Support.wardrobe(), x: 2.5, z: 0.5, id: 1)
        let onSofa = Support.entry(Support.wardrobe(4), x: 2.5, z: 2.5, id: 2)

        let report = Support.validate(plan, [onSink, onSofa], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.fixedObjectCollision])
        let violation = try #require(report.violations.first)
        #expect(violation.placementIDs == [Support.placementID(1)])
        #expect(violation.featureID == Support.sinkID)
        #expect(violation.message.contains("fixed object 1 (sink)"))
        #expect(violation.userDescription.contains("sink"))
    }

    @Test("fixed objects are named by the feature labels when given")
    func fixedObjectUsesFeatureLabel() {
        let sink = FloorPlan.ExistingObject(
            id: Support.sinkID, category: PlanObjectCategory.sink,
            center: PlanPoint(x: 2.5, z: 0.3), width: 0.8, depth: 0.6, height: 0.9
        )
        let entry = Support.entry(Support.wardrobe(), x: 2.5, z: 0.5, id: 1)

        let report = Support.validate(
            Support.rectanglePlan(objects: [sink]),
            [entry],
            settings: Support.settings(only: Self.collisionChecks),
            featureLabels: [Support.sinkID: "fixed object f1 (sink)", Support.roomID: "room r1 \"Living room\""]
        )

        #expect(report.violations.first?.message.contains("fixed object f1 (sink)") == true)
    }

    // MARK: Overlaps

    @Test("two overlapping wardrobes are reported once, in layout order")
    func overlap() throws {
        let first = Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1)
        let second = Support.entry(Support.wardrobe(4), x: 1.5, z: 1, id: 2)

        let report = Support.validate(Support.rectanglePlan(), [first, second], only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.itemOverlap])
        let violation = try #require(report.violations.first)
        #expect(violation.placementIDs == [Support.placementID(1), Support.placementID(2)])
        #expect(violation.itemIDs == [Support.itemID(1), Support.itemID(4)])
        #expect(violation.message.contains("placement 1"))
        #expect(violation.message.contains("placement 2"))
        #expect(violation.message.contains("0.50 m"))
        #expect(violation.region.count >= 3)
    }

    @Test("two wardrobes exactly touching do not overlap")
    func exactlyTouching() {
        let first = Support.entry(Support.wardrobe(), x: 1, z: 1, id: 1)
        let second = Support.entry(Support.wardrobe(4), x: 2, z: 1, id: 2)

        let report = Support.validate(Support.rectanglePlan(), [first, second], only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a television standing on a TV unit is allowed")
    func televisionOnUnit() {
        let unit = Support.item(7, .tvUnit, width: 160, depth: 40, height: 50)
        let tv = Support.item(8, .television, width: 120, depth: 10, height: 70)
        let entries = [
            Support.entry(unit, x: 2.5, z: 3.5, id: 1),
            Support.entry(tv, x: 2.5, z: 3.5, id: 2),
        ]

        let report = Support.validate(Support.rectanglePlan(), entries, only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a television half off its TV unit overlaps it")
    func televisionHalfOff() {
        let unit = Support.item(7, .tvUnit, width: 160, depth: 40, height: 50)
        let tv = Support.item(8, .television, width: 120, depth: 10, height: 70)
        let entries = [
            Support.entry(unit, x: 2.5, z: 3.5, id: 1),
            Support.entry(tv, x: 3.5, z: 3.5, id: 2),
        ]

        let report = Support.validate(Support.rectanglePlan(), entries, only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.itemOverlap])
    }

    // MARK: Rugs and chairs under tables

    @Test("furniture may stand on a rug, a door may open over it and people walk on it")
    func rugIsNoObstacle() {
        let rug = Support.item(20, .other, width: 200, depth: 300, height: 1, name: "Rug")
        let sofa = Support.item(21, .sofa, width: 200, depth: 90, height: 80)
        let entries = [
            // z 0.5…3.5, inside the door's swing (up to z 3.1).
            Support.entry(rug, x: 2.5, z: 2, id: 1),
            Support.entry(sofa, x: 2.5, z: 1.2, id: 2),
        ]

        let report = Support.validate(Support.rectanglePlan(doors: [Support.southDoor()]), entries)

        #expect(report.isValid)
    }

    @Test("a chair pushed partly under a table is allowed")
    func chairUnderTable() {
        // The table covers z 1.5…2.5, the chair z 2.3…2.75.
        let entries = [
            Support.entry(Support.table(), x: 2.5, z: 2, id: 1),
            Support.entry(Support.chair(), x: 2.5, z: 2.525, id: 2),
        ]

        let report = Support.validate(Support.rectanglePlan(), entries, only: Self.collisionChecks)

        #expect(report.isValid)
    }

    @Test("a chair higher than the table cannot stand completely inside it")
    func chairInsideTable() {
        let entries = [
            Support.entry(Support.table(), x: 2.5, z: 2, id: 1),
            Support.entry(Support.chair(), x: 2.5, z: 2, id: 2),
        ]

        let report = Support.validate(Support.rectanglePlan(), entries, only: Self.collisionChecks)

        #expect(Support.kinds(report) == [.itemOverlap])
    }

    // MARK: Boundary walls

    @Test("outer walls that miss the outline by a few centimetres are still outer walls", arguments: [
        // Overshoots the east wall by 10 cm; 3 cm inside the outline; slightly askew.
        (0.0, 4.0, 5.1, 4.0), (0.0, 3.97, 5.0, 3.97), (0.0, 3.95, 5.0, 4.03),
    ])
    func inexactOuterWall(startX: Double, startZ: Double, endX: Double, endZ: Double) {
        let plan = Support.rectanglePlan()
        let rooms = LayoutValidatorContext.makeRooms(plan, labels: [:])
        let wall = Support.wall(
            Support.partitionID, PlanPoint(x: startX, z: startZ), PlanPoint(x: endX, z: endZ)
        )
        #expect(LayoutValidatorContext.isBoundaryWall(wall, rooms: rooms))
    }

    @Test("a partition is an interior wall although its ends touch the outline")
    func partitionIsInterior() {
        let rooms = LayoutValidatorContext.makeRooms(Support.rectanglePlan(), labels: [:])
        let across = Support.wall(Support.partitionID, PlanPoint(x: 2.5, z: 0), PlanPoint(x: 2.5, z: 4))
        let shelfWall = Support.wall(Support.partitionID, PlanPoint(x: 0, z: 0.3), PlanPoint(x: 2, z: 0.3))
        #expect(!LayoutValidatorContext.isBoundaryWall(across, rooms: rooms))
        #expect(!LayoutValidatorContext.isBoundaryWall(shelfWall, rooms: rooms))
    }
}
