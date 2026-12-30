import Foundation
import simd

// Plain copies of what RoomPlan reports, so the RoomPlan → `FloorPlan` mapping
// (`FloorPlanMapper`) is pure and unit-testable. The app target fills them from
// `CapturedRoom` / `CapturedStructure`; nothing here imports RoomPlan.
//
// All values are as RoomPlan delivers them: metres, +Y up, world transforms in the
// AR session's coordinate system (shared by all rooms of one multi-room scan).

/// A wall, door, window, opening or floor (`CapturedRoom.Surface`).
public struct CapturedSurfaceDTO: Equatable, Sendable {
    public enum Category: Equatable, Sendable {
        case wall
        case door(isOpen: Bool)
        case window
        case opening
        case floor
    }

    public var id: UUID
    public var category: Category
    /// Width (local X), height (local Y) and length (local Z, 0 for flat surfaces) in metres.
    public var dimensions: SIMD3<Float>
    /// World transform of the surface's centre. Local X runs along the width and
    /// local Z is the surface normal. For a wall, local Y is up.
    public var transform: simd_float4x4
    /// The surface this one is cut into (a door's wall), when RoomPlan reports it.
    public var parentID: UUID?
    /// The captured room it belongs to, when known.
    public var roomID: UUID?
    /// Corners of a non-rectangular surface (floors), in the surface's local space as
    /// RoomPlan reports them; empty for rectangular surfaces.
    public var polygonCorners: [SIMD3<Float>]

    public init(
        id: UUID = UUID(),
        category: Category,
        dimensions: SIMD3<Float>,
        transform: simd_float4x4,
        parentID: UUID? = nil,
        roomID: UUID? = nil,
        polygonCorners: [SIMD3<Float>] = []
    ) {
        self.id = id
        self.category = category
        self.dimensions = dimensions
        self.transform = transform
        self.parentID = parentID
        self.roomID = roomID
        self.polygonCorners = polygonCorners
    }
}

/// A piece of furniture or a fixture (`CapturedRoom.Object`).
public struct CapturedObjectDTO: Equatable, Sendable {
    public var id: UUID
    /// RoomPlan's category name, e.g. `sofa` (see `PlanObjectCategory`).
    public var category: String
    /// Width (local X), height (local Y) and depth (local Z) in metres.
    public var dimensions: SIMD3<Float>
    /// World transform of the bounding box's centre.
    public var transform: simd_float4x4
    public var roomID: UUID?

    public init(
        id: UUID = UUID(),
        category: String,
        dimensions: SIMD3<Float>,
        transform: simd_float4x4,
        roomID: UUID? = nil
    ) {
        self.id = id
        self.category = category
        self.dimensions = dimensions
        self.transform = transform
        self.roomID = roomID
    }
}

/// One scanned room of a structure.
public struct CapturedRoomDTO: Equatable, Sendable {
    public var id: UUID
    /// A suggested name (e.g. from RoomPlan's section label); `nil` lets the mapper
    /// number the rooms.
    public var name: String?

    public init(id: UUID = UUID(), name: String? = nil) {
        self.id = id
        self.name = name
    }
}

/// Everything a finished scan produced: one or more rooms in a shared coordinate system.
public struct CapturedStructureDTO: Equatable, Sendable {
    public var rooms: [CapturedRoomDTO]
    public var surfaces: [CapturedSurfaceDTO]
    public var objects: [CapturedObjectDTO]

    public init(
        rooms: [CapturedRoomDTO] = [],
        surfaces: [CapturedSurfaceDTO] = [],
        objects: [CapturedObjectDTO] = []
    ) {
        self.rooms = rooms
        self.surfaces = surfaces
        self.objects = objects
    }
}

/// Builds and reads the upright transforms used by the DTOs. Keeps the yaw convention
/// (right-handed rotation about +Y, see `FloorPlan`) in one place for the mapper, the
/// RoomPlan converter and tests with hand-made DTOs.
public enum CapturedPose {
    /// A transform at `position`, rotated by `yaw` radians about +Y.
    public static func matrix(position: SIMD3<Float>, yaw: Float = 0) -> simd_float4x4 {
        let cosine = cos(yaw)
        let sine = sin(yaw)
        return simd_float4x4(columns: (
            SIMD4<Float>(cosine, 0, -sine, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(sine, 0, cosine, 0),
            SIMD4<Float>(position.x, position.y, position.z, 1)
        ))
    }

    /// The translation part of `transform`.
    public static func position(of transform: simd_float4x4) -> SIMD3<Float> {
        let column = transform.columns.3
        return SIMD3<Float>(column.x, column.y, column.z)
    }

    /// Rotation about +Y in radians, in `(-π, π]`, read from where the local X axis
    /// points in the horizontal plane. 0 when that axis is (almost) vertical.
    public static func yaw(of transform: simd_float4x4) -> Float {
        let xAxis = transform.columns.0
        guard abs(xAxis.x) > 1e-6 || abs(xAxis.z) > 1e-6 else { return 0 }
        return atan2(-xAxis.z, xAxis.x)
    }
}
