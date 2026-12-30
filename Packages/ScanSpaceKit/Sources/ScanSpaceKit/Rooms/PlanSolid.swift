import Foundation

/// An upright box of the 3D shell built from a `FloorPlan`.
///
/// Metres, +Y up, floor at `y == 0`. `center.x` / `center.z` are plan x / z.
/// `size` is along the box's local axes; `rotationRadians` turns it about +Y,
/// right-handed, so it can be assigned directly to SceneKit's `eulerAngles.y`.
public struct PlanSolid: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case wall
        case door
        case window
        case object
    }

    public var kind: Kind
    /// The id of the plan element this box comes from (several wall pieces share a wall's id).
    public var elementID: UUID
    public var center: SIMD3<Double>
    /// Local X width, Y height, local Z depth.
    public var size: SIMD3<Double>
    public var rotationRadians: Double
    /// The object's category (`.object` only).
    public var category: String?

    public init(
        kind: Kind,
        elementID: UUID,
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        rotationRadians: Double,
        category: String? = nil
    ) {
        self.kind = kind
        self.elementID = elementID
        self.center = center
        self.size = size
        self.rotationRadians = rotationRadians
        self.category = category
    }
}

/// The floor of one room, as a flat polygon at `y == 0`.
public struct PlanFloor: Equatable, Sendable {
    public var roomID: UUID
    public var polygon: [PlanPoint]

    public init(roomID: UUID, polygon: [PlanPoint]) {
        self.roomID = roomID
        self.polygon = polygon
    }
}

/// Everything the 3D view needs to draw a plan.
public struct PlanShell: Equatable, Sendable {
    public var solids: [PlanSolid]
    public var floors: [PlanFloor]
    /// Plan-space rectangle around all solids and floors; `nil` when there are none.
    public var bounds: PlanBounds?
    /// Top of the highest solid in metres (0 when there are none).
    public var maxHeight: Double

    public init(solids: [PlanSolid] = [], floors: [PlanFloor] = [], bounds: PlanBounds? = nil, maxHeight: Double = 0) {
        self.solids = solids
        self.floors = floors
        self.bounds = bounds
        self.maxHeight = maxHeight
    }

    public var isEmpty: Bool { solids.isEmpty && floors.isEmpty }
}
