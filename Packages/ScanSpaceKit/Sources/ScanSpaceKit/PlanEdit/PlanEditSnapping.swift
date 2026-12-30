import Foundation

// Snapping and hit testing of the plan editor (Phase 9), in plan metres. Pure and
// deterministic, like `LayoutSnapEngine` for furniture.
//
// The types are here; the engine is in `PlanEditSnapping+Engine.swift` and the hit
// tester in `PlanEditSnapping+HitTesting.swift` (sideways wall moves in `+Offset`).

/// How the plan editor snaps.
public struct PlanEditSnapSettings: Equatable, Sendable {
    /// `false` returns every input unchanged, without guides.
    public var isEnabled: Bool
    /// How close (metres) a point must be to a corner, a wall or the line of a snapped
    /// angle to snap onto it. The view model derives it from the plan's scale on screen,
    /// so snapping feels the same on every plan size.
    public var thresholdMeters: Double
    /// Walls snap to multiples of this angle, measured against the plan's main direction
    /// (`FloorPlanAxisAligner.mainRotationDegrees(of:)`).
    public var angleStepDegrees: Double

    public init(isEnabled: Bool = true, thresholdMeters: Double = 0.1, angleStepDegrees: Double = 15) {
        self.isEnabled = isEnabled
        self.thresholdMeters = thresholdMeters
        self.angleStepDegrees = angleStepDegrees
    }

    public static let `default` = PlanEditSnapSettings()
}

/// A snapped point with the guides to draw.
public struct PlanEditPointSnap: Equatable, Sendable {
    public var point: PlanPoint
    public var guides: [PlanEditGuide]

    public init(point: PlanPoint, guides: [PlanEditGuide] = []) {
        self.point = point
        self.guides = guides
    }
}

/// A snapped sideways move of a wall with the guides to draw.
public struct PlanEditOffsetSnap: Equatable, Sendable {
    /// Metres along the wall's normal, as `PlanWallOperation.moveAlongNormal` takes them.
    public var meters: Double
    public var guides: [PlanEditGuide]

    public init(meters: Double, guides: [PlanEditGuide] = []) {
        self.meters = meters
        self.guides = guides
    }
}

/// A wall under a point, with where along the wall the point is.
public struct PlanWallHit: Equatable, Sendable {
    public var wallID: UUID
    /// Metres from the wall's `start`, clamped to the wall.
    public var offset: Double

    public init(wallID: UUID, offset: Double) {
        self.wallID = wallID
        self.offset = offset
    }
}
