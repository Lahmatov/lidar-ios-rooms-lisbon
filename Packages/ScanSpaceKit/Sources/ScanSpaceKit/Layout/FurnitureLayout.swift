import Foundation

/// One catalog item standing somewhere in a room scan's plan.
///
/// Uses the conventions of `FloorPlan`: `position` is the centre of the item's
/// footprint in plan metres, `rotationDegrees` turns it about +Y (right-handed), so an
/// item's width axis points to `(cos r, −sin r)` and its depth axis to `(sin r, cos r)`
/// in plan `(x, z)`. Items always stand on the floor.
///
/// A placement only refers to its item by id. The item's size and footprint are looked
/// up in the `FurnitureCatalog` when needed (`LayoutMath.resolve`); a placement whose
/// item was deleted is kept in the file and reported as missing.
public struct FurniturePlacement: Codable, Identifiable, Hashable, Sendable {
    /// Identity of this placement (the same item can be placed several times).
    public var id: UUID
    public var itemID: UUID
    public var position: PlanPoint
    public var rotationDegrees: Double
    /// The room the item stands in (`FloorPlan.Room.id`), when its centre is inside one.
    public var roomID: UUID?

    public init(
        id: UUID = UUID(),
        itemID: UUID,
        position: PlanPoint,
        rotationDegrees: Double = 0,
        roomID: UUID? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.roomID = roomID
    }

    public var rotationRadians: Double { rotationDegrees * .pi / 180 }
}

/// A named furniture arrangement of one room scan, stored as
/// `Documents/Rooms/<uuid>/layouts/<name>.json`. A scan can have several.
///
/// Placements are drawn in array order, so the last one is on top.
public struct FurnitureLayout: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The user-visible name; unique within one scan (compared without case).
    public var name: String
    public var placements: [FurniturePlacement]

    public init(
        name: String,
        placements: [FurniturePlacement] = [],
        schemaVersion: Int = FurnitureLayout.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.placements = placements
    }

    public var isEmpty: Bool { placements.isEmpty }

    public func placement(id: UUID) -> FurniturePlacement? {
        placements.first { $0.id == id }
    }

    /// A copy with the placement of the same id replaced; unchanged when there is none.
    public func replacing(_ placement: FurniturePlacement) -> FurnitureLayout {
        var copy = self
        if let index = copy.placements.firstIndex(where: { $0.id == placement.id }) {
            copy.placements[index] = placement
        }
        return copy
    }

    /// A copy with `placement` added on top.
    public func adding(_ placement: FurniturePlacement) -> FurnitureLayout {
        var copy = self
        copy.placements.append(placement)
        return copy
    }

    /// A copy without the placement of this id.
    public func removing(id: UUID) -> FurnitureLayout {
        var copy = self
        copy.placements.removeAll { $0.id == id }
        return copy
    }
}
