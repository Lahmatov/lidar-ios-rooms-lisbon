import Foundation

/// The free distances around the item being dragged: from the middle of each of its four
/// sides, along that side's outward normal, to the nearest wall face or room outline edge
/// the ray hits. Pure and deterministic, in plan metres.
///
/// A side is skipped when its ray hits nothing within `maximumDistanceMeters` or starts
/// outside every room (the side sticks out of the room). A side lying flush on a wall
/// reports 0.
public enum LayoutDimensionProbe {
    /// Rays longer than this (metres) count as hitting nothing.
    public static let maximumDistanceMeters: Double = 20
    /// How far (metres) towards the item's centre a side's midpoint is moved before
    /// asking whether it is inside a room, so a side flush on the outline counts as inside.
    static let insideProbeMeters: Double = 0.001
    /// A hit this far (metres) behind the ray's start still counts (a flush side).
    static let startSlackMeters: Double = 1e-6
    static let epsilon: Double = 1e-9

    /// What the rays can hit; build it once per gesture.
    public struct Context: Hashable, Sendable {
        public var wallFaces: [LayoutSnapEngine.WallFace]
        /// Usable room outlines; a ray must start inside one.
        public var roomOutlines: [[PlanPoint]]

        public init(wallFaces: [LayoutSnapEngine.WallFace] = [], roomOutlines: [[PlanPoint]] = []) {
            self.wallFaces = wallFaces
            self.roomOutlines = roomOutlines
        }

        /// The plan's room outline edges and interior wall faces (the same lines snapping
        /// uses) and its usable room outlines.
        public init(plan: FloorPlan) {
            let outlines = plan.rooms.map(\.polygon).filter { ValidatorGeometry.isUsable($0) }
            self.init(wallFaces: LayoutSnapEngine.wallFaces(in: plan), roomOutlines: outlines)
        }
    }

    /// Up to four labels, one per side of `footprint` (four corners in
    /// `LayoutMath.footprint` order), in the order of its edges [0]→[1], [1]→[2], [2]→[3],
    /// [3]→[0]. Empty for anything but four finite corners.
    public static func dimensions(forFootprint footprint: [PlanPoint], context: Context) -> [PlanDimensionLabel] {
        guard footprint.count == 4, footprint.allSatisfy({ ValidatorGeometry.isFinite($0) }) else { return [] }
        let quarter: Double = 0.25
        let sum = footprint.reduce(PlanPoint.zero, +)
        let center = sum * quarter
        var labels: [PlanDimensionLabel] = []
        for index in footprint.indices {
            let start = footprint[index]
            let end = footprint[(index + 1) % footprint.count]
            let midpoint = PlanGeometry.point(atFraction: 0.5, from: start, to: end)
            guard let outward = PlanGeometry.direction(from: center, to: midpoint) else { continue }
            let probe = midpoint - outward * insideProbeMeters
            guard context.roomOutlines.contains(where: { PlanGeometry.contains(probe, in: $0) }) else { continue }
            guard let distance = nearestHit(from: midpoint, direction: outward, faces: context.wallFaces) else { continue }
            let hit = midpoint + outward * distance
            labels.append(PlanDimensionLabel(start: midpoint, end: hit, distanceMeters: distance))
        }
        return labels
    }

    /// Distance along the unit `direction` from `origin` to the nearest face, at most
    /// `maximumDistanceMeters`; `nil` when the ray hits nothing.
    static func nearestHit(
        from origin: PlanPoint,
        direction: PlanPoint,
        faces: [LayoutSnapEngine.WallFace]
    ) -> Double? {
        var best: Double?
        for face in faces {
            guard let distance = rayHit(from: origin, direction: direction, start: face.start, end: face.end),
                  distance <= maximumDistanceMeters
            else { continue }
            if best.map({ distance < $0 }) ?? true { best = distance }
        }
        return best
    }

    /// Where the ray `origin + t · direction` (t ≥ 0) crosses the segment `start`–`end`,
    /// as `t` (clamped to 0 for a start on the segment); `nil` when it misses or runs
    /// parallel to it.
    static func rayHit(from origin: PlanPoint, direction: PlanPoint, start: PlanPoint, end: PlanPoint) -> Double? {
        let segment = end - start
        let denominator = ValidatorGeometry.cross(direction, segment)
        guard denominator.isFinite, abs(denominator) > epsilon else { return nil }
        let toStart = start - origin
        let distance: Double = ValidatorGeometry.cross(toStart, segment) / denominator
        let fraction: Double = ValidatorGeometry.cross(toStart, direction) / denominator
        let lowerFraction: Double = -epsilon
        let upperFraction: Double = 1 + epsilon
        guard distance.isFinite, fraction.isFinite,
              fraction >= lowerFraction, fraction <= upperFraction,
              distance >= -startSlackMeters
        else { return nil }
        return Swift.max(distance, 0)
    }
}
