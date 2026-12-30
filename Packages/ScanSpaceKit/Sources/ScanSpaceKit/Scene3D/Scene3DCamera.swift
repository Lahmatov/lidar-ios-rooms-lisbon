import Foundation
import simd

// Camera presets of the layout's 3D view (Phase 6, docs/adr/0002). Pure maths on the
// plan's bounds, so the view only animates the camera node to the returned pose.

/// The three standard views of a plan.
public enum Scene3DCameraPreset: String, CaseIterable, Sendable {
    /// Straight down, the whole plan in view (like the 2D plan, with heights).
    case top
    /// From the front, about 45 degrees down: the open-top model view.
    case perspective
    /// At eye height inside the largest room, looking at its centre.
    case walkthrough
}

/// Where the camera stands and looks, in scene metres (+Y up, plan x/z).
public struct Scene3DCameraPose: Equatable, Sendable {
    public var eye: SIMD3<Double>
    public var target: SIMD3<Double>
    /// The world direction that is "up" on screen; `(0, 0, -1)` for the top view (where
    /// +Y would be parallel to the view direction), so the plan's top edge is at the top.
    public var up: SIMD3<Double>
    /// Vertical field of view in degrees.
    public var fieldOfViewDegrees: Double
    public var nearClip: Double
    public var farClip: Double

    public init(
        eye: SIMD3<Double>,
        target: SIMD3<Double>,
        up: SIMD3<Double>,
        fieldOfViewDegrees: Double,
        nearClip: Double,
        farClip: Double
    ) {
        self.eye = eye
        self.target = target
        self.up = up
        self.fieldOfViewDegrees = fieldOfViewDegrees
        self.nearClip = nearClip
        self.farClip = farClip
    }
}

public enum Scene3DCamera {
    /// SceneKit's default vertical field of view, as the Phase 5 view used.
    public static let perspectiveFieldOfViewDegrees: Double = 60
    /// Narrower, so the straight-down view has little perspective distortion.
    public static let topFieldOfViewDegrees: Double = 40
    /// Wider, to see more of a room from inside.
    public static let walkthroughFieldOfViewDegrees: Double = 75
    /// Standing eye height.
    public static let eyeHeightMeters: Double = 1.6
    /// Height of the point looked at in the walkthrough (slightly down, to see the floor).
    public static let walkthroughTargetHeightMeters: Double = 1.0

    /// Extra room around the plan in the top view (10 %).
    static let topMargin: Double = 1.1
    /// Smallest top-view distance above the walls, for a tiny or empty plan.
    static let minimumTopDistance: Double = 1
    /// The walkthrough eye stands this fraction of the way from the room's centre to its
    /// farthest corner.
    static let walkthroughInset: Double = 0.8
    /// Below this ceiling (eye height + 10 cm) the eye is lowered to 90 % of it.
    static let lowCeilingFactor: Double = 0.9
    /// Grid used to find a point inside a room whose centroid lies outside (L shapes).
    static let interiorSearchSteps = 12
    static let fallbackBounds = PlanBounds(minX: -1, minZ: -1, maxX: 1, maxZ: 1)

    /// The pose of `preset` for a plan with `bounds` and walls up to `maxHeight` metres.
    ///
    /// - Parameters:
    ///   - roomOutlines: `FloorPlan.Room.polygon`s; the walkthrough uses the largest one
    ///     (the bounds when there is none).
    ///   - aspectRatio: viewport width / height, so the top view fits both axes.
    public static func pose(
        for preset: Scene3DCameraPreset,
        bounds: PlanBounds?,
        maxHeight: Double,
        roomOutlines: [[PlanPoint]] = [],
        aspectRatio: Double = 1
    ) -> Scene3DCameraPose {
        let safeBounds = sanitized(bounds)
        let height = maxHeight.isFinite ? Swift.max(maxHeight, 0) : 0
        switch preset {
        case .perspective:
            return perspectivePose(bounds: safeBounds, height: height)
        case .top:
            let aspect = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 1
            return topPose(bounds: safeBounds, height: height, aspectRatio: aspect)
        case .walkthrough:
            return walkthroughPose(bounds: safeBounds, height: height, roomOutlines: roomOutlines)
        }
    }

    /// The largest of the plan's width, depth and height in metres (at least 1), used for
    /// clipping planes and zoom steps.
    public static func extent(bounds: PlanBounds?, maxHeight: Double) -> Double {
        let safeBounds = sanitized(bounds)
        let height = maxHeight.isFinite ? Swift.max(maxHeight, 0) : 0
        let largest = Swift.max(safeBounds.width, Swift.max(safeBounds.depth, height))
        return largest.isFinite && largest > 0 ? largest : 1
    }

    /// The outline with the largest area among those with three or more finite corners
    /// and a positive area; `nil` when there is none.
    public static func largestRoomOutline(in outlines: [[PlanPoint]]) -> [PlanPoint]? {
        var best: (outline: [PlanPoint], area: Double)?
        for outline in outlines where outline.count >= 3 && outline.allSatisfy(isFinite) {
            let area = PlanGeometry.area(of: outline)
            guard area.isFinite, area > 1e-9 else { continue }
            if best.map({ area > $0.area }) ?? true {
                best = (outline, area)
            }
        }
        return best?.outline
    }

    // MARK: Presets

    private static func perspectivePose(bounds: PlanBounds, height: Double) -> Scene3DCameraPose {
        let span = extent(bounds: bounds, maxHeight: height)
        let halfHeight: Double = height / 2
        let target = SIMD3<Double>(bounds.center.x, halfHeight, bounds.center.z)
        let distance: Double = span * 1.6
        let offset: Double = distance * Double(0.5).squareRoot()
        let eye = SIMD3<Double>(target.x, target.y + offset, target.z + offset)
        return Scene3DCameraPose(
            eye: eye,
            target: target,
            up: SIMD3<Double>(0, 1, 0),
            fieldOfViewDegrees: perspectiveFieldOfViewDegrees,
            nearClip: span * 0.01,
            farClip: span * 20
        )
    }

    private static func topPose(bounds: PlanBounds, height: Double, aspectRatio: Double) -> Scene3DCameraPose {
        let halfAngle: Double = topFieldOfViewDegrees * .pi / 360
        let tangent: Double = tan(halfAngle)
        let halfDepth: Double = bounds.depth / 2 * topMargin
        let halfWidth: Double = bounds.width / 2 * topMargin
        let depthDistance: Double = halfDepth / tangent
        let widthDistance: Double = halfWidth / (tangent * aspectRatio)
        let distance = Swift.max(minimumTopDistance, Swift.max(depthDistance, widthDistance))
        let eyeHeight: Double = height + distance
        let span = extent(bounds: bounds, maxHeight: height)
        return Scene3DCameraPose(
            eye: SIMD3<Double>(bounds.center.x, eyeHeight, bounds.center.z),
            target: SIMD3<Double>(bounds.center.x, 0, bounds.center.z),
            up: SIMD3<Double>(0, 0, -1),
            fieldOfViewDegrees: topFieldOfViewDegrees,
            nearClip: distance * 0.05,
            farClip: eyeHeight * 4 + span
        )
    }

    private static func walkthroughPose(
        bounds: PlanBounds, height: Double, roomOutlines: [[PlanPoint]]
    ) -> Scene3DCameraPose {
        let outline = largestRoomOutline(in: roomOutlines) ?? rectangle(of: bounds)
        let center = interiorPoint(of: outline) ?? bounds.center
        let eyePoint = eyePosition(in: outline, center: center)
        let ceilingLimit: Double = eyeHeightMeters + 0.1
        let isLowCeiling = height > 0 && height < ceilingLimit
        let eyeY: Double = isLowCeiling ? height * lowCeilingFactor : eyeHeightMeters
        let targetRatio: Double = walkthroughTargetHeightMeters / eyeHeightMeters
        let targetY: Double = eyeY * targetRatio
        let span = extent(bounds: bounds, maxHeight: height)
        return Scene3DCameraPose(
            eye: SIMD3<Double>(eyePoint.x, eyeY, eyePoint.z),
            target: SIMD3<Double>(center.x, targetY, center.z),
            up: SIMD3<Double>(0, 1, 0),
            fieldOfViewDegrees: walkthroughFieldOfViewDegrees,
            nearClip: 0.05,
            farClip: span * 10 + 10
        )
    }

    // MARK: Walkthrough helpers

    /// The area centroid when it lies inside the outline, else the inside grid point
    /// nearest to it (L- and U-shaped rooms); `nil` when no point is found inside.
    static func interiorPoint(of outline: [PlanPoint]) -> PlanPoint? {
        guard let centroid = PlanGeometry.centroid(of: outline) else { return nil }
        if PlanGeometry.contains(centroid, in: outline) { return centroid }
        guard let box = PlanBounds(points: outline) else { return nil }
        var best: (point: PlanPoint, distance: Double)?
        let steps = interiorSearchSteps
        for row in 0..<steps {
            for column in 0..<steps {
                let fractionX: Double = (Double(column) + 0.5) / Double(steps)
                let fractionZ: Double = (Double(row) + 0.5) / Double(steps)
                let candidate = PlanPoint(x: box.minX + box.width * fractionX, z: box.minZ + box.depth * fractionZ)
                guard PlanGeometry.contains(candidate, in: outline) else { continue }
                let distance = PlanGeometry.distance(candidate, centroid)
                if best.map({ distance < $0.distance }) ?? true {
                    best = (candidate, distance)
                }
            }
        }
        return best?.point
    }

    /// A point inside the outline towards its farthest corner, so the camera looks across
    /// the room; a fixed offset from the centre when no such point is inside.
    static func eyePosition(in outline: [PlanPoint], center: PlanPoint) -> PlanPoint {
        let corners = outline.sorted { PlanGeometry.distance($0, center) > PlanGeometry.distance($1, center) }
        for corner in corners {
            let candidate = center + (corner - center) * walkthroughInset
            if PlanGeometry.distance(candidate, center) > 0.01, PlanGeometry.contains(candidate, in: outline) {
                return candidate
            }
        }
        return PlanPoint(x: center.x, z: center.z + 1)
    }

    // MARK: Sanitising

    private static func sanitized(_ bounds: PlanBounds?) -> PlanBounds {
        guard let bounds else { return fallbackBounds }
        let values = [bounds.minX, bounds.minZ, bounds.maxX, bounds.maxZ]
        guard values.allSatisfy(\.isFinite), bounds.maxX >= bounds.minX, bounds.maxZ >= bounds.minZ else {
            return fallbackBounds
        }
        return bounds
    }

    private static func rectangle(of bounds: PlanBounds) -> [PlanPoint] {
        [
            PlanPoint(x: bounds.minX, z: bounds.minZ), PlanPoint(x: bounds.maxX, z: bounds.minZ),
            PlanPoint(x: bounds.maxX, z: bounds.maxZ), PlanPoint(x: bounds.minX, z: bounds.maxZ),
        ]
    }

    private static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }
}
