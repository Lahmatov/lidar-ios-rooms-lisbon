import Foundation

extension PlanEditSnapEngine {
    /// Snaps a sideways move of a wall, so that the moved wall lands in line with a
    /// parallel wall, a wall end or a room corner within the threshold.
    ///
    /// Points that touch the wall move with it, and so does the other copy of a
    /// partition stored as two walls: none of them attracts the wall.
    public static func snapNormalOffset(
        _ meters: Double,
        ofWall wallID: UUID,
        in plan: FloorPlan,
        settings: PlanEditSnapSettings
    ) -> PlanEditOffsetSnap {
        let unchanged = PlanEditOffsetSnap(meters: meters)
        guard isActive(settings), meters.isFinite,
              let wall = plan.wall(id: wallID),
              let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
        else { return unchanged }
        var best: (offset: Double, along: Double, distance: Double)?
        for target in offsetTargets(for: wall, direction: direction, in: plan) {
            let offset = PlanEditGeometry.signedDistance(of: target, from: wall)
            let distance = abs(offset - meters)
            guard distance <= settings.thresholdMeters, distance < (best?.distance ?? .infinity) else { continue }
            best = (offset, PlanEditGeometry.offset(of: target, along: wall), distance)
        }
        guard let best else { return unchanged }
        // The guide runs along the moved wall, out to what it lines up with.
        let shift = PlanGeometry.normal(of: direction, side: .right) * best.offset
        let from: Double = Swift.min(0, best.along)
        let to: Double = Swift.max(wall.length, best.along)
        let guide = PlanEditGuide(
            kind: .wall,
            start: PlanEditGeometry.point(atOffset: from, along: wall) + shift,
            end: PlanEditGeometry.point(atOffset: to, along: wall) + shift
        )
        return PlanEditOffsetSnap(meters: best.offset, guides: [guide])
    }

    /// The points the moved wall's line may go through: ends of other walls, midpoints of
    /// parallel walls (their line) and room corners.
    private static func offsetTargets(
        for wall: FloorPlan.Wall,
        direction: PlanPoint,
        in plan: FloorPlan
    ) -> [PlanPoint] {
        let movingIDs = Set(plan.wallsCut(by: wall, wallID: wall.id).map(\.id))
        let parallelDot: Double = cos(parallelToleranceDegrees * .pi / 180)
        func staysPut(_ point: PlanPoint) -> Bool {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end)
            return closest.distance > PlanEditLimits.joinTolerance
        }
        var targets: [PlanPoint] = []
        for other in plan.walls where other.id != wall.id && !movingIDs.contains(other.id) {
            targets.append(contentsOf: [other.start, other.end].filter(staysPut))
            guard let otherDirection = PlanGeometry.direction(from: other.start, to: other.end),
                  abs(PlanGeometry.dot(direction, otherDirection)) >= parallelDot,
                  staysPut(other.midpoint)
            else { continue }
            targets.append(other.midpoint)
        }
        for room in plan.rooms {
            targets.append(contentsOf: room.polygon.filter(staysPut))
        }
        return targets
    }
}
