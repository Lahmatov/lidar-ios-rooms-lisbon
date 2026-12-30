import Foundation

public enum PlanEditHitTester {
    /// What a tap or the start of a drag at `point` means, `tolerance` metres around it.
    ///
    /// In this order: a corner of the selected wall (only while a wall or one of its
    /// corners is selected, so corners are picked deliberately); a door, window or
    /// opening; a wall. `nil` on empty floor. Of several candidates the nearest wins,
    /// of equally near ones the first in the plan.
    public static func selection(
        at point: PlanPoint,
        in plan: FloorPlan,
        tolerance: Double,
        current: PlanEditSelection?
    ) -> PlanEditSelection? {
        guard isUsable(point, tolerance) else { return nil }
        if let picked = corner(at: point, in: plan, tolerance: tolerance, current: current) { return picked }
        if let found = feature(at: point, in: plan, tolerance: tolerance) { return .feature(found) }
        return wall(at: point, in: plan, tolerance: tolerance).map { .wall($0.wallID) }
    }

    /// The wall under `point` (for the add-door, add-window and add-opening tools).
    public static func wall(at point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> PlanWallHit? {
        guard isUsable(point, tolerance) else { return nil }
        var best: (hit: PlanWallHit, distance: Double)?
        for wall in plan.walls {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: wall.start, to: wall.end)
            let reach: Double = tolerance + Swift.max(wall.thickness, 0) / 2
            guard closest.distance <= reach, closest.distance < (best?.distance ?? .infinity) else { continue }
            let hit = PlanWallHit(wallID: wall.id, offset: closest.fraction * wall.length)
            best = (hit, closest.distance)
        }
        return best?.hit
    }

    private static func isUsable(_ point: PlanPoint, _ tolerance: Double) -> Bool {
        point.x.isFinite && point.z.isFinite && tolerance.isFinite && tolerance >= 0
    }

    private static func corner(
        at point: PlanPoint,
        in plan: FloorPlan,
        tolerance: Double,
        current: PlanEditSelection?
    ) -> PlanEditSelection? {
        let selectedID: UUID
        switch current {
        case .wall(let id): selectedID = id
        case .corner(let id, _): selectedID = id
        case .feature, nil: return nil
        }
        guard let wall = plan.wall(id: selectedID) else { return nil }
        let toStart = PlanGeometry.distance(point, wall.start)
        let toEnd = PlanGeometry.distance(point, wall.end)
        guard Swift.min(toStart, toEnd) <= tolerance else { return nil }
        return .corner(wallID: wall.id, end: toStart <= toEnd ? .start : .end)
    }

    private static func feature(at point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> PlanFeatureRef? {
        var best: (ref: PlanFeatureRef, distance: Double)?
        for feature in plan.wallFeatures {
            let distance = PlanGeometry.closestPoint(to: point, onSegmentFrom: feature.start, to: feature.end).distance
            guard distance <= tolerance, distance < (best?.distance ?? .infinity) else { continue }
            best = (PlanFeatureRef(kind: feature.kind, id: feature.id), distance)
        }
        return best?.ref
    }
}
