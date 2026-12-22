import Foundation

// Which walls hide the inside of the plan from the camera (Phase 6, docs/adr/0002).
// Pure plan geometry, so the 3D view's render delegate only sets node opacities.

/// How the 3D view draws walls.
public enum Scene3DWallDisplayMode: String, CaseIterable, Sendable {
    /// Walls between the camera and the plan's centre fade, the others stay opaque.
    case cutAway
    /// Every wall is semi-transparent.
    case seeThrough
    /// Every wall is opaque.
    case solid

    /// Opacity of a cut-away wall.
    public static let cutAwayOpacity: Double = 0.15
    /// Opacity of every wall in `seeThrough`.
    public static let seeThroughOpacity: Double = 0.4

    public func opacity(isFacingCamera: Bool) -> Double {
        switch self {
        case .cutAway: isFacingCamera ? Self.cutAwayOpacity : 1
        case .seeThrough: Self.seeThroughOpacity
        case .solid: 1
        }
    }

    /// The mode after this one, for a single toggle button.
    public var next: Scene3DWallDisplayMode {
        switch self {
        case .cutAway: .seeThrough
        case .seeThrough: .solid
        case .solid: .cutAway
        }
    }

    /// `true` when the opacity depends on where the camera is.
    public var needsCamera: Bool { self == .cutAway }
}

/// A wall's reference line in plan metres, as handed to the render thread.
public struct Scene3DWallSegment: Hashable, Sendable {
    public var id: UUID
    public var start: PlanPoint
    public var end: PlanPoint

    public init(id: UUID, start: PlanPoint, end: PlanPoint) {
        self.id = id
        self.start = start
        self.end = end
    }
}

public enum Scene3DWallVisibility {
    /// Distances below this (metres) count as "on the line".
    static let lineTolerance: Double = 1e-6
    /// How far (metres, in the plan) the camera must move before walls are re-evaluated.
    public static let movementThresholdMeters: Double = 0.02

    /// `true` when the wall's line separates the camera from the plan's centre, i.e. the
    /// wall stands between the viewer and the inside of the plan. `false` for a degenerate
    /// or non-finite wall, and when the camera or the centre lies on the wall's line
    /// (e.g. an inner wall through the centre is never cut away).
    public static func isFacingCamera(
        camera: PlanPoint, wallStart: PlanPoint, wallEnd: PlanPoint, planCenter: PlanPoint
    ) -> Bool {
        guard [camera, wallStart, wallEnd, planCenter].allSatisfy(isFinite),
              let direction = PlanGeometry.direction(from: wallStart, to: wallEnd)
        else { return false }
        let cameraSide = signedDistance(of: camera, from: wallStart, direction: direction)
        let centerSide = signedDistance(of: planCenter, from: wallStart, direction: direction)
        guard abs(cameraSide) > lineTolerance, abs(centerSide) > lineTolerance else { return false }
        return (cameraSide > 0) != (centerSide > 0)
    }

    /// The ids of the walls facing the camera (see `isFacingCamera`).
    public static func facingWallIDs(
        camera: PlanPoint, walls: [Scene3DWallSegment], planCenter: PlanPoint
    ) -> Set<UUID> {
        var result = Set<UUID>()
        for wall in walls
        where isFacingCamera(camera: camera, wallStart: wall.start, wallEnd: wall.end, planCenter: planCenter) {
            result.insert(wall.id)
        }
        return result
    }

    /// The plan's usable walls (finite, longer than a millimetre).
    public static func segments(of plan: FloorPlan) -> [Scene3DWallSegment] {
        plan.walls.compactMap { wall in
            guard isFinite(wall.start), isFinite(wall.end), wall.length > 0.001 else { return nil }
            return Scene3DWallSegment(id: wall.id, start: wall.start, end: wall.end)
        }
    }

    /// The wall each door, window and opening sits in, so its panel fades with that wall.
    /// Features without a known wall are left out.
    public static func wallIDsByFeature(of plan: FloorPlan) -> [UUID: UUID] {
        let wallIDs = Set(plan.walls.map { $0.id })
        var result: [UUID: UUID] = [:]
        for feature in plan.wallFeatures {
            guard let wallID = feature.wallID, wallIDs.contains(wallID) else { continue }
            result[feature.id] = wallID
        }
        return result
    }

    /// `true` for the first frame and once the camera moved more than `threshold`
    /// metres; `false` for a non-finite camera position.
    public static func needsUpdate(
        previousCamera: PlanPoint?, camera: PlanPoint, threshold: Double = movementThresholdMeters
    ) -> Bool {
        guard isFinite(camera) else { return false }
        guard let previousCamera, isFinite(previousCamera) else { return true }
        return PlanGeometry.distance(previousCamera, camera) > threshold
    }

    // MARK: Helpers

    private static func signedDistance(of point: PlanPoint, from origin: PlanPoint, direction: PlanPoint) -> Double {
        let offset = point - origin
        return direction.x * offset.z - direction.z * offset.x
    }

    private static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }
}
