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
    /// A locked item cannot be moved, turned or removed in the editor until it is
    /// unlocked (Phase 6). Stored only when `true`, so older layout files stay valid and
    /// files without locked items are unchanged.
    public var isLocked: Bool

    public init(
        id: UUID = UUID(),
        itemID: UUID,
        position: PlanPoint,
        rotationDegrees: Double = 0,
        roomID: UUID? = nil,
        isLocked: Bool = false
    ) {
        self.id = id
        self.itemID = itemID
        self.position = position
        self.rotationDegrees = rotationDegrees
        self.roomID = roomID
        self.isLocked = isLocked
    }

    public var rotationRadians: Double { rotationDegrees * .pi / 180 }

    private enum CodingKeys: String, CodingKey {
        case id, itemID, position, rotationDegrees, roomID, isLocked
    }

    /// `roomID` and `isLocked` may be missing (files written before Phase 6 have no `isLocked`).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        itemID = try container.decode(UUID.self, forKey: .itemID)
        position = try container.decode(PlanPoint.self, forKey: .position)
        rotationDegrees = try container.decode(Double.self, forKey: .rotationDegrees)
        roomID = try container.decodeIfPresent(UUID.self, forKey: .roomID)
        isLocked = try container.decodeIfPresent(Bool.self, forKey: .isLocked) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(itemID, forKey: .itemID)
        try container.encode(position, forKey: .position)
        try container.encode(rotationDegrees, forKey: .rotationDegrees)
        try container.encodeIfPresent(roomID, forKey: .roomID)
        if isLocked {
            try container.encode(true, forKey: .isLocked)
        }
    }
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
