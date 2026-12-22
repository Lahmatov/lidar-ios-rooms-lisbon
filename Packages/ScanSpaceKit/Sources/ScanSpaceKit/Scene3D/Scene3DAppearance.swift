import Foundation

// Materials of the layout's 3D scene as data (Phase 6, docs/adr/0002).
//
// The renderer asks `Scene3DAppearance` for the finish of every surface by plan id, so
// Phase 7 (wall and floor finishes) only fills `overrides`; the scene code stays as it is.

/// A surface of the plan that can carry its own finish.
public enum PlanSurfaceRef: Hashable, Sendable {
    /// Every piece of the wall with this `FloorPlan.Wall.id`.
    case wall(UUID)
    /// The floor of the room with this `FloorPlan.Room.id`.
    case floor(UUID)
}

/// How a surface looks: a base colour and how matt it is (physically based).
public struct SurfaceFinish: Hashable, Sendable {
    public static let roughnessRange: ClosedRange<Double> = 0...1

    public var color: FurnitureColor
    /// 0 is a mirror, 1 fully matt. Clamped to `roughnessRange`; non-finite becomes 1.
    public var roughness: Double

    public init(color: FurnitureColor, roughness: Double) {
        self.color = color
        self.roughness = Self.clampedRoughness(roughness)
    }

    private static func clampedRoughness(_ value: Double) -> Double {
        guard value.isFinite else { return roughnessRange.upperBound }
        return Swift.min(Swift.max(value, roughnessRange.lowerBound), roughnessRange.upperBound)
    }
}

/// The finishes of the 3D scene: one default per kind of element plus optional
/// per-surface overrides. A value type, so the view can compare it cheaply and rebuild
/// only when it changes.
public struct Scene3DAppearance: Equatable, Sendable {
    public var wallDefault: SurfaceFinish
    public var floorDefault: SurfaceFinish
    /// Door leaves.
    public var doorDefault: SurfaceFinish
    /// Scanned furniture and fixtures (`FloorPlan.ExistingObject`): the main colour of
    /// their procedural models, and of the box of a category without a model.
    public var objectDefault: SurfaceFinish
    /// Finishes for single walls and floors (Phase 7). Empty today.
    public var overrides: [PlanSurfaceRef: SurfaceFinish]

    public init(
        wallDefault: SurfaceFinish = Scene3DAppearance.standardWall,
        floorDefault: SurfaceFinish = Scene3DAppearance.standardFloor,
        doorDefault: SurfaceFinish = Scene3DAppearance.standardDoor,
        objectDefault: SurfaceFinish = Scene3DAppearance.standardObject,
        overrides: [PlanSurfaceRef: SurfaceFinish] = [:]
    ) {
        self.wallDefault = wallDefault
        self.floorDefault = floorDefault
        self.doorDefault = doorDefault
        self.objectDefault = objectDefault
        self.overrides = overrides
    }

    /// Warm white, matt walls.
    public static let standardWall = SurfaceFinish(
        color: FurnitureColor(red: 0.93, green: 0.92, blue: 0.89), roughness: 0.9
    )
    /// Light oak.
    public static let standardFloor = SurfaceFinish(
        color: FurnitureColor(red: 0.78, green: 0.67, blue: 0.53), roughness: 0.7
    )
    /// Mid-tone wood.
    public static let standardDoor = SurfaceFinish(
        color: FurnitureColor(red: 0.62, green: 0.48, blue: 0.34), roughness: 0.6
    )
    /// Neutral grey for the scanned objects, so they read as "already there".
    public static let standardObject = SurfaceFinish(
        color: FurnitureColor(red: 0.62, green: 0.63, blue: 0.65), roughness: 0.8
    )

    /// Every default, no overrides.
    public static let standard = Scene3DAppearance()

    /// The override for `surface`, else the default of its kind.
    public func finish(for surface: PlanSurfaceRef) -> SurfaceFinish {
        if let override = overrides[surface] { return override }
        switch surface {
        case .wall: return wallDefault
        case .floor: return floorDefault
        }
    }

    /// A copy with `finish` on `surface`.
    public func setting(_ finish: SurfaceFinish, for surface: PlanSurfaceRef) -> Scene3DAppearance {
        var copy = self
        copy.overrides[surface] = finish
        return copy
    }

    /// A copy where `surface` uses its default again.
    public func removingOverride(for surface: PlanSurfaceRef) -> Scene3DAppearance {
        var copy = self
        copy.overrides[surface] = nil
        return copy
    }
}
