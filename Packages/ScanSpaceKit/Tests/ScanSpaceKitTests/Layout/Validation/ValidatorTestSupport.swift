import Foundation
@testable import ScanSpaceKit

/// Fixtures for the `LayoutValidator` tests: hand-made plans with fixed ids, items and a
/// `validate` shortcut. Plan metres, x to the right, z down on screen.
enum ValidatorTestSupport {
    // MARK: Ids

    static let roomID = RoomTestIDs.id(201)
    static let secondRoomID = RoomTestIDs.id(202)
    static let lRoomID = RoomTestIDs.id(203)
    static let northWallID = RoomTestIDs.id(210)
    static let eastWallID = RoomTestIDs.id(211)
    static let southWallID = RoomTestIDs.id(212)
    static let westWallID = RoomTestIDs.id(213)
    static let sharedWallID = RoomTestIDs.id(214)
    static let partitionID = RoomTestIDs.id(215)
    static let doorID = RoomTestIDs.id(220)
    static let secondDoorID = RoomTestIDs.id(221)
    static let openingID = RoomTestIDs.id(222)
    static let windowID = RoomTestIDs.id(230)
    static let sinkID = RoomTestIDs.id(240)
    static let scannedSofaID = RoomTestIDs.id(241)

    static func itemID(_ number: UInt8) -> UUID { RoomTestIDs.id(number) }
    static func placementID(_ number: UInt8) -> UUID { RoomTestIDs.id(100 + number) }

    // MARK: Plans

    /// The 5 × 4 m room with its corner at the origin.
    static let rectangleCorners: [PlanPoint] = [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 5, z: 0), PlanPoint(x: 5, z: 4), PlanPoint(x: 0, z: 4),
    ]

    static func wall(_ id: UUID, _ start: PlanPoint, _ end: PlanPoint, roomID: UUID? = nil) -> FloorPlan.Wall {
        FloorPlan.Wall(id: id, roomID: roomID, start: start, end: end, thickness: 0.1, height: 2.5)
    }

    /// The four boundary walls of the 5 × 4 room.
    static func rectangleWalls() -> [FloorPlan.Wall] {
        let corners = rectangleCorners
        return [
            wall(northWallID, corners[0], corners[1], roomID: roomID),
            wall(eastWallID, corners[1], corners[2], roomID: roomID),
            wall(southWallID, corners[2], corners[3], roomID: roomID),
            wall(westWallID, corners[3], corners[0], roomID: roomID),
        ]
    }

    /// A rectangular room 5 m along x and 4 m along z with four boundary walls.
    static func rectanglePlan(
        doors: [FloorPlan.Door] = [],
        windows: [FloorPlan.Window] = [],
        openings: [FloorPlan.Opening] = [],
        extraWalls: [FloorPlan.Wall] = [],
        objects: [FloorPlan.ExistingObject] = []
    ) -> FloorPlan {
        FloorPlan(
            rooms: [FloorPlan.Room(id: roomID, name: "Living room", polygon: rectangleCorners)],
            walls: rectangleWalls() + extraWalls,
            doors: doors,
            windows: windows,
            openings: openings,
            objects: objects
        )
    }

    /// An L-shaped room: 4 × 2 m along the top plus 2 × 2 m below its left half. The
    /// inner corner is at (2, 2).
    static func lShapedPlan() -> FloorPlan {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 2),
            PlanPoint(x: 2, z: 2), PlanPoint(x: 2, z: 4), PlanPoint(x: 0, z: 4),
        ]
        return FloorPlan(rooms: [FloorPlan.Room(id: lRoomID, name: "Hall", polygon: corners)])
    }

    /// Two 4 × 4 m rooms side by side: room A x 0…4, room B x 4…8, sharing the wall at
    /// x = 4, connected by a 0.9 m door (or opening) from (4, 1.5) to (4, 2.4).
    static func twoRoomPlan(
        swing: DoorSwing? = DoorSwing(hinge: .start, side: .left),
        useOpening: Bool = false,
        openingSill: Double = 0
    ) -> FloorPlan {
        let roomA = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 4), PlanPoint(x: 0, z: 4)]
        let roomB = [PlanPoint(x: 4, z: 0), PlanPoint(x: 8, z: 0), PlanPoint(x: 8, z: 4), PlanPoint(x: 4, z: 4)]
        let walls = [
            wall(northWallID, PlanPoint(x: 0, z: 0), PlanPoint(x: 8, z: 0)),
            wall(eastWallID, PlanPoint(x: 8, z: 0), PlanPoint(x: 8, z: 4), roomID: secondRoomID),
            wall(southWallID, PlanPoint(x: 8, z: 4), PlanPoint(x: 0, z: 4)),
            wall(westWallID, PlanPoint(x: 0, z: 4), PlanPoint(x: 0, z: 0), roomID: roomID),
            wall(sharedWallID, PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 4)),
        ]
        let start = PlanPoint(x: 4, z: 1.5)
        let end = PlanPoint(x: 4, z: 2.4)
        let doors: [FloorPlan.Door] = useOpening
            ? []
            : [FloorPlan.Door(id: doorID, wallID: sharedWallID, start: start, end: end, height: 2, swing: swing)]
        let openings: [FloorPlan.Opening] = useOpening
            ? [FloorPlan.Opening(id: openingID, wallID: sharedWallID, start: start, end: end, height: 2, sillHeight: openingSill)]
            : []
        return FloorPlan(
            rooms: [
                FloorPlan.Room(id: roomID, name: "Living room", polygon: roomA),
                FloorPlan.Room(id: secondRoomID, name: "Bedroom", polygon: roomB),
            ],
            walls: walls,
            doors: doors,
            openings: openings
        )
    }

    /// A 0.9 m door in the south wall (z = 4) from x 3.0 to 3.9, hinged at its start and
    /// swinging into the room (−z).
    static func southDoor(id: UUID = doorID, swing: DoorSwing? = DoorSwing(hinge: .start, side: .left)) -> FloorPlan.Door {
        FloorPlan.Door(
            id: id, wallID: southWallID,
            start: PlanPoint(x: 3, z: 4), end: PlanPoint(x: 3.9, z: 4),
            height: 2, swing: swing
        )
    }

    /// A 1.6 m window in the north wall (z = 0) from x 1.0 to 2.6 with a 0.9 m sill.
    static func northWindow() -> FloorPlan.Window {
        FloorPlan.Window(
            id: windowID, wallID: northWallID,
            start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.6, z: 0),
            height: 1.2, sillHeight: 0.9
        )
    }

    // MARK: Items

    static func item(
        _ number: UInt8,
        _ category: FurnitureCategory,
        width: Double,
        depth: Double,
        height: Double,
        front: FurnitureFront = .positiveZ,
        name: String? = nil
    ) -> FurnitureItem {
        FurnitureItem(
            id: itemID(number),
            name: name ?? category.displayName,
            category: category,
            widthCm: width,
            depthCm: depth,
            heightCm: height,
            front: front,
            source: .generic
        )
    }

    static func wardrobe(_ number: UInt8 = 1) -> FurnitureItem {
        item(number, .wardrobe, width: 100, depth: 60, height: 200)
    }

    static func table(_ number: UInt8 = 2, width: Double = 60, depth: Double = 100) -> FurnitureItem {
        item(number, .table, width: width, depth: depth, height: 75)
    }

    static func chair(_ number: UInt8 = 3) -> FurnitureItem {
        item(number, .chair, width: 45, depth: 45, height: 90)
    }

    static func entry(
        _ item: FurnitureItem,
        x: Double,
        z: Double,
        rotation: Double = 0,
        id number: UInt8,
        roomID: UUID? = nil
    ) -> ResolvedPlacement {
        let placement = FurniturePlacement(
            id: placementID(number),
            itemID: item.id,
            position: PlanPoint(x: x, z: z),
            rotationDegrees: rotation,
            roomID: roomID
        )
        return ResolvedPlacement(placement: placement, item: item)
    }

    // MARK: Validating

    static func settings(only checks: Set<LayoutValidationCheck>) -> LayoutValidatorSettings {
        LayoutValidatorSettings(enabledChecks: checks)
    }

    static func input(
        _ plan: FloorPlan,
        _ placements: [ResolvedPlacement],
        settings: LayoutValidatorSettings = .default,
        featureLabels: [UUID: String] = [:]
    ) -> LayoutValidationInput {
        LayoutValidationInput(plan: plan, resolved: placements, settings: settings, featureLabels: featureLabels)
    }

    static func validate(
        _ plan: FloorPlan,
        _ placements: [ResolvedPlacement],
        settings: LayoutValidatorSettings = .default,
        featureLabels: [UUID: String] = [:]
    ) -> LayoutValidationReport {
        LayoutValidator().validate(input(plan, placements, settings: settings, featureLabels: featureLabels))
    }

    static func validate(
        _ plan: FloorPlan,
        _ placements: [ResolvedPlacement],
        only checks: Set<LayoutValidationCheck>
    ) -> LayoutValidationReport {
        validate(plan, placements, settings: settings(only: checks))
    }

    /// The kinds of the report's violations, in report order.
    static func kinds(_ report: LayoutValidationReport) -> [LayoutViolationKind] {
        report.violations.map(\.kind)
    }
}
