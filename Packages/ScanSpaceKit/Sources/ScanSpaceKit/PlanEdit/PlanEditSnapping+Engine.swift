import Foundation

public enum PlanEditSnapEngine {
    /// Walls turned at most this far (degrees) from the moved wall count as parallel.
    static let parallelToleranceDegrees: Double = 2
    /// Shorter distances (metres) have no direction to snap an angle to.
    static let epsilon: Double = 1e-9

    /// Snaps a free point: a corner being dragged, or an end of a wall being drawn.
    ///
    /// In this order: onto an existing corner (a wall end or a room corner) within the
    /// threshold; else onto an existing wall or room outline within the threshold; else
    /// onto the line through one of `anchors` at a snapped angle, when the point is
    /// within the threshold of that line. A wall and an angle line that both apply snap
    /// to their crossing point. Never moves the point further than the threshold.
    ///
    /// - Parameters:
    ///   - anchors: the fixed points the walls to `point` start from (the other ends of
    ///     the walls joined at a dragged corner; the start of a wall being drawn).
    ///   - ignoredWallIDs: walls that move with the point and must not attract it.
    public static func snap(
        _ point: PlanPoint,
        anchors: [PlanPoint],
        in plan: FloorPlan,
        ignoredWallIDs: Set<UUID>,
        settings: PlanEditSnapSettings
    ) -> PlanEditPointSnap {
        let threshold = settings.thresholdMeters
        guard isActive(settings), isFinite(point) else { return PlanEditPointSnap(point: point) }
        let targets = SnapTargets(plan: plan, ignoredWallIDs: ignoredWallIDs)
        if let corner = nearestCorner(to: point, in: targets.corners, within: threshold) {
            let guide = PlanEditGuide(kind: .corner, start: corner, end: corner)
            return PlanEditPointSnap(point: corner, guides: [guide])
        }
        let line = nearestLine(to: point, in: targets.lines, within: threshold)
        let angle = nearestAngle(to: point, anchors: anchors, plan: plan, settings: settings)
        guard let line else {
            guard let angle else { return PlanEditPointSnap(point: point) }
            return PlanEditPointSnap(point: angle.point, guides: [angle.guide])
        }
        let wallGuide = PlanEditGuide(kind: .wall, start: line.segment.start, end: line.segment.end)
        if let angle, let meeting = crossing(of: angle, and: line.segment),
           PlanGeometry.distance(meeting, point) <= threshold {
            let angleGuide = PlanEditGuide(kind: .angle, start: angle.anchor, end: meeting)
            return PlanEditPointSnap(point: meeting, guides: [wallGuide, angleGuide])
        }
        return PlanEditPointSnap(point: line.point, guides: [wallGuide])
    }

    static func isActive(_ settings: PlanEditSnapSettings) -> Bool {
        settings.isEnabled && settings.thresholdMeters.isFinite && settings.thresholdMeters > 0
    }

    private static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    // MARK: Targets

    private struct Segment {
        var start: PlanPoint
        var end: PlanPoint

        func distance(to point: PlanPoint) -> Double {
            PlanGeometry.closestPoint(to: point, onSegmentFrom: start, to: end).distance
        }
    }

    /// The corners and lines a point may snap to, in plan order. Room corners and edges
    /// that belong to an ignored wall move with it, so they are left out.
    private struct SnapTargets {
        var corners: [PlanPoint] = []
        var lines: [Segment] = []

        init(plan: FloorPlan, ignoredWallIDs: Set<UUID>) {
            let tolerance = PlanEditLimits.joinTolerance
            var ignored: [Segment] = []
            for wall in plan.walls {
                let segment = Segment(start: wall.start, end: wall.end)
                if ignoredWallIDs.contains(wall.id) {
                    ignored.append(segment)
                } else {
                    corners.append(contentsOf: [wall.start, wall.end])
                    lines.append(segment)
                }
            }
            for room in plan.rooms {
                for (index, corner) in room.polygon.enumerated() {
                    let next = room.polygon[(index + 1) % room.polygon.count]
                    let movesAlong = ignored.contains { segment in
                        PlanGeometry.distance(corner, segment.start) <= tolerance
                            || PlanGeometry.distance(corner, segment.end) <= tolerance
                    }
                    if !movesAlong { corners.append(corner) }
                    let liesOnIgnored = ignored.contains { segment in
                        segment.distance(to: corner) <= tolerance && segment.distance(to: next) <= tolerance
                    }
                    if !liesOnIgnored { lines.append(Segment(start: corner, end: next)) }
                }
            }
        }
    }

    private static func nearestCorner(
        to point: PlanPoint,
        in corners: [PlanPoint],
        within threshold: Double
    ) -> PlanPoint? {
        var best: (corner: PlanPoint, distance: Double)?
        for corner in corners {
            let distance = PlanGeometry.distance(point, corner)
            guard distance <= threshold, distance < (best?.distance ?? .infinity) else { continue }
            best = (corner, distance)
        }
        return best?.corner
    }

    private static func nearestLine(
        to point: PlanPoint,
        in lines: [Segment],
        within threshold: Double
    ) -> (segment: Segment, point: PlanPoint)? {
        var best: (segment: Segment, point: PlanPoint, distance: Double)?
        for segment in lines {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: segment.start, to: segment.end)
            guard closest.distance <= threshold, closest.distance < (best?.distance ?? .infinity) else { continue }
            let foot = PlanGeometry.point(atFraction: closest.fraction, from: segment.start, to: segment.end)
            best = (segment, foot, closest.distance)
        }
        return best.map { ($0.segment, $0.point) }
    }

    // MARK: Angles

    private struct AngleSnap {
        var anchor: PlanPoint
        var direction: PlanPoint
        var point: PlanPoint
        var distance: Double

        var guide: PlanEditGuide {
            PlanEditGuide(kind: .angle, start: anchor, end: point)
        }
    }

    /// The projection of `point` onto the nearest snapped-angle line through an anchor,
    /// when that line is within the threshold.
    private static func nearestAngle(
        to point: PlanPoint,
        anchors: [PlanPoint],
        plan: FloorPlan,
        settings: PlanEditSnapSettings
    ) -> AngleSnap? {
        let step: Double = settings.angleStepDegrees * .pi / 180
        guard step.isFinite, step > 0 else { return nil }
        // `rotationDegrees` turns the opposite way to `atan2(dz, dx)`.
        let main: Double = -FloorPlanAxisAligner.mainRotationDegrees(of: plan) * .pi / 180
        var best: AngleSnap?
        for anchor in anchors where isFinite(anchor) {
            let delta = point - anchor
            guard delta.magnitude > epsilon else { continue }
            let steps = ((atan2(delta.z, delta.x) - main) / step).rounded()
            let angle: Double = main + steps * step
            let direction = PlanPoint(x: cos(angle), z: sin(angle))
            let along = PlanGeometry.dot(delta, direction)
            guard along > epsilon else { continue }
            let projected = anchor + direction * along
            let distance = PlanGeometry.distance(point, projected)
            guard distance <= settings.thresholdMeters, distance < (best?.distance ?? .infinity) else { continue }
            best = AngleSnap(anchor: anchor, direction: direction, point: projected, distance: distance)
        }
        return best
    }

    /// Where the angle line crosses the segment; `nil` when they are parallel or cross
    /// outside the segment or behind the anchor.
    private static func crossing(of angle: AngleSnap, and segment: Segment) -> PlanPoint? {
        let edge = segment.end - segment.start
        let denominator: Double = angle.direction.x * edge.z - angle.direction.z * edge.x
        guard abs(denominator) > epsilon else { return nil }
        let offset = segment.start - angle.anchor
        let along: Double = (offset.x * edge.z - offset.z * edge.x) / denominator
        guard along > epsilon else { return nil }
        let crossing = angle.anchor + angle.direction * along
        guard segment.distance(to: crossing) <= PlanEditLimits.joinTolerance else { return nil }
        return crossing
    }
}
