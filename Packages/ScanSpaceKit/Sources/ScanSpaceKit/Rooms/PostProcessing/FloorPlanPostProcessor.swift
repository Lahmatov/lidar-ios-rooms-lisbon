import Foundation

/// The app's floor plan clean-up: straightens nearly parallel and perpendicular walls,
/// closes small gaps at corners and merges collinear wall segments, within
/// `FloorPlanCleanupSettings`.
///
/// Pipeline (each step in its own file, all pure functions on `FloorPlanTrackedWall`s):
/// 1. `FloorPlanWallStraightener`: finds the plan's main direction and turns walls within
///    the angle tolerance of it (or its perpendicular) about their midpoints onto it.
/// 2. `FloorPlanCornerCloser`: joins wall ends that almost meet at a corner, and extends
///    an end onto a wall it almost touches (T-junction). Ends only slide along their own
///    wall line, so no wall turns.
/// 3. `FloorPlanWallMerger`: merges collinear touching segments of the same room.
/// 4. `FloorPlanFeatureRefitter`: puts doors, windows and openings back on their (moved
///    or merged) wall and moves room corners with the wall ends they sat on.
///
/// Steps 1–3 repeat (at most `FloorPlanCleanupGeometry.maximumPasses` times) until a pass
/// changes nothing, so the result is a fixed point and a second run changes nothing.
/// Every move is measured against the ORIGINAL plan: a correction that would take any
/// point further than `maximumShiftMeters` from where it started is skipped. Moves of
/// `FloorPlanCleanupGeometry.noOpDistance` or less are never written, so a clean plan
/// comes back bit-for-bit equal.
///
/// Known limit: when a correction was skipped only because earlier steps had used up part
/// of a point's shift budget, a second run (which starts a fresh budget) may apply it.
public struct FloorPlanPostProcessor: FloorPlanPostProcessing {
    public let settings: FloorPlanCleanupSettings

    public init(settings: FloorPlanCleanupSettings = .default) {
        self.settings = settings.normalized()
    }

    public func process(_ plan: FloorPlan) -> FloorPlanCleanupResult {
        let unchanged = FloorPlanCleanupResult(plan: plan, report: .unchanged)
        guard settings.isEnabled, !plan.walls.isEmpty else { return unchanged }
        let tracked = plan.walls.map { FloorPlanTrackedWall(wall: $0) }
        let usableCount = tracked.filter(\.isUsable).count
        guard usableCount > 0, usableCount <= FloorPlanCleanupGeometry.maximumWallCount else { return unchanged }

        let outcome = runPasses(on: tracked)
        guard outcome.report.changedAnything else { return unchanged }

        let context = FloorPlanFeatureRefitter.Context(
            originalWalls: plan.walls,
            finalWalls: outcome.walls,
            mergedInto: outcome.mergedInto,
            settings: settings
        )
        let cleaned = FloorPlanFeatureRefitter.refitted(plan, walls: outcome.walls, context: context)
        let largestShift = FloorPlanFeatureRefitter.largestShift(from: plan, to: cleaned, context: context)
        // Defensive: every step already respects the cap; never hand out a plan that does not.
        let bound = settings.maximumShiftMeters + FloorPlanCleanupGeometry.shiftSlack
        guard largestShift.isFinite, largestShift <= bound else { return unchanged }

        var report = outcome.report
        report.largestShiftMeters = largestShift
        return FloorPlanCleanupResult(plan: cleaned, report: report)
    }

    private struct PassOutcome {
        var walls: [FloorPlanTrackedWall]
        var mergedInto: [UUID: UUID]
        var report: FloorPlanCleanupReport
    }

    private func runPasses(on original: [FloorPlanTrackedWall]) -> PassOutcome {
        var walls = original
        var mergedInto: [UUID: UUID] = [:]
        var straightenedIDs = Set<UUID>()
        var closedGapCount = 0
        var mergedWallCount = 0
        for _ in 0..<FloorPlanCleanupGeometry.maximumPasses {
            let straightened = FloorPlanWallStraightener.straighten(walls, settings: settings)
            let closed = FloorPlanCornerCloser.close(straightened.walls, settings: settings)
            let merged = FloorPlanWallMerger.merge(closed.walls, settings: settings)
            let changes = straightened.changedCount + closed.changedCount + merged.step.changedCount
            guard changes > 0 else { break }
            straightenedIDs.formUnion(straightened.changedWallIDs)
            closedGapCount += closed.changedCount
            mergedWallCount += merged.step.changedCount
            mergedInto = FloorPlanWallMerger.combined(mergedInto, with: merged.mergedInto)
            walls = merged.step.walls
        }
        let report = FloorPlanCleanupReport(
            straightenedWallCount: straightenedIDs.count,
            closedGapCount: closedGapCount,
            mergedWallCount: mergedWallCount
        )
        return PassOutcome(walls: walls, mergedInto: mergedInto, report: report)
    }
}

// MARK: - Shared geometry

/// Constants and small helpers shared by the clean-up steps (plan metres and radians).
enum FloorPlanCleanupGeometry {
    /// Moves of at most this many metres are not applied (rounding noise), so a clean plan
    /// comes back equal and a second run changes nothing.
    static let noOpDistance: Double = 1e-9
    /// Angular deviations (radians) at or below this count as already straight.
    static let noOpAngle: Double = 1e-9
    /// Added to every limit comparison (metres) so rounding never rejects a move that is
    /// exactly at a limit.
    static let shiftSlack: Double = 1e-9
    /// Walls shorter than this (metres, like `FloorPlanMapper.minimumWidth`) or with
    /// non-finite ends are degenerate: they pass through untouched and are ignored.
    static let minimumWallLength: Double = 0.001
    /// `|sin|` of the angle between two walls below which they count as nearly parallel
    /// (about 5.7°, like the mapper): their lines are not intersected.
    static let parallelSine: Double = 0.1
    /// Straighten–close–merge passes per run; the loop stops as soon as a pass changes nothing.
    static let maximumPasses = 4
    /// Plans with more usable walls are returned unchanged (the steps are quadratic or
    /// worse in the wall count; real scans have tens of walls).
    static let maximumWallCount = 500
    /// A quarter turn in radians: directions are compared modulo 90°.
    static let quarterTurn: Double = .pi / 2

    static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    /// z-component of the 3D cross product: `|a||b| sin(angle)`.
    static func cross(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        a.x * b.z - a.z * b.x
    }

    /// Direction angle of the wall from `start` to `end`, `atan2(dz, dx)`.
    static func angle(of wall: FloorPlan.Wall) -> Double {
        atan2(wall.end.z - wall.start.z, wall.end.x - wall.start.x)
    }

    /// `angle − main` folded into −45°…45°.
    static func deviation(of angle: Double, from main: Double) -> Double {
        (angle - main).remainder(dividingBy: quarterTurn)
    }

    /// Distance from `point` to the infinite line through `start` and `end`; infinite for
    /// a degenerate line.
    static func lineDistance(from point: PlanPoint, toLineFrom start: PlanPoint, to end: PlanPoint) -> Double {
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return .infinity }
        return abs(cross(direction, point - start))
    }

    /// The foot of the perpendicular from `point` to the line through `start` and `end`.
    static func projection(of point: PlanPoint, ontoLineFrom start: PlanPoint, to end: PlanPoint) -> PlanPoint? {
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return nil }
        let along = PlanGeometry.dot(point - start, direction)
        return start + direction * along
    }

    /// `point` projected onto the segment (clamped to its ends).
    static func clampedProjection(of point: PlanPoint, ontoSegmentFrom start: PlanPoint, to end: PlanPoint) -> PlanPoint {
        let fraction = PlanGeometry.closestPoint(to: point, onSegmentFrom: start, to: end).fraction
        if fraction <= 0 { return start }
        if fraction >= 1 { return end }
        return PlanGeometry.point(atFraction: fraction, from: start, to: end)
    }

    /// Where the lines through the two segments cross; `nil` when either is degenerate or
    /// they are nearly parallel (`parallelSine`).
    static func lineIntersection(
        _ firstStart: PlanPoint, _ firstEnd: PlanPoint,
        _ secondStart: PlanPoint, _ secondEnd: PlanPoint
    ) -> PlanPoint? {
        guard let first = PlanGeometry.direction(from: firstStart, to: firstEnd),
              let second = PlanGeometry.direction(from: secondStart, to: secondEnd)
        else { return nil }
        let denominator = cross(first, second)
        guard abs(denominator) >= parallelSine else { return nil }
        let along = cross(secondStart - firstStart, second) / denominator
        let point = firstStart + first * along
        return isFinite(point) ? point : nil
    }
}

// MARK: - Tracked walls

/// One end of a wall of the plan as it was before the clean-up.
struct FloorPlanWallEndpointKey: Hashable, Sendable {
    let wallID: UUID
    let isStart: Bool
}

/// The end of a wall that was merged into another one: it no longer exists, but its
/// original position must stay within the shift cap of the merged wall's line.
struct FloorPlanAbsorbedEndpoint: Equatable, Sendable {
    let key: FloorPlanWallEndpointKey
    let originalPoint: PlanPoint
}

/// A wall during the clean-up, remembering where each of its current ends came from.
struct FloorPlanTrackedWall: Equatable, Sendable {
    var wall: FloorPlan.Wall
    /// Which original wall end the current `start` / `end` is (they differ after a merge).
    var startKey: FloorPlanWallEndpointKey
    var endKey: FloorPlanWallEndpointKey
    var originalStart: PlanPoint
    var originalEnd: PlanPoint
    var absorbed: [FloorPlanAbsorbedEndpoint]

    init(wall: FloorPlan.Wall) {
        self.wall = wall
        startKey = FloorPlanWallEndpointKey(wallID: wall.id, isStart: true)
        endKey = FloorPlanWallEndpointKey(wallID: wall.id, isStart: false)
        originalStart = wall.start
        originalEnd = wall.end
        absorbed = []
    }

    init(
        wall: FloorPlan.Wall,
        startKey: FloorPlanWallEndpointKey,
        endKey: FloorPlanWallEndpointKey,
        originalStart: PlanPoint,
        originalEnd: PlanPoint,
        absorbed: [FloorPlanAbsorbedEndpoint]
    ) {
        self.wall = wall
        self.startKey = startKey
        self.endKey = endKey
        self.originalStart = originalStart
        self.originalEnd = originalEnd
        self.absorbed = absorbed
    }

    /// Finite ends at least `minimumWallLength` apart.
    var isUsable: Bool {
        FloorPlanCleanupGeometry.isFinite(wall.start) && FloorPlanCleanupGeometry.isFinite(wall.end)
            && wall.length >= FloorPlanCleanupGeometry.minimumWallLength
    }

    func point(isStart: Bool) -> PlanPoint {
        isStart ? wall.start : wall.end
    }

    func originalPoint(isStart: Bool) -> PlanPoint {
        isStart ? originalStart : originalEnd
    }

    /// Whether giving the wall these ends keeps every point it stands for within `limit`
    /// of its original position: both ends, and the absorbed ends of merged walls (whose
    /// new position is their projection onto the new line).
    func respectsShiftLimit(start: PlanPoint, end: PlanPoint, limit: Double) -> Bool {
        let bound = limit + FloorPlanCleanupGeometry.shiftSlack
        guard PlanGeometry.distance(start, originalStart) <= bound,
              PlanGeometry.distance(end, originalEnd) <= bound
        else { return false }
        return absorbed.allSatisfy {
            FloorPlanCleanupGeometry.lineDistance(from: $0.originalPoint, toLineFrom: start, to: end) <= bound
        }
    }

    /// The furthest either end would be from its original position with these ends.
    func shift(start: PlanPoint, end: PlanPoint) -> Double {
        Swift.max(PlanGeometry.distance(start, originalStart), PlanGeometry.distance(end, originalEnd))
    }

    func moved(start: PlanPoint, end: PlanPoint) -> FloorPlanTrackedWall {
        var copy = self
        copy.wall.start = start
        copy.wall.end = end
        return copy
    }
}

/// What one clean-up step did to the walls.
struct FloorPlanCleanupStep: Equatable, Sendable {
    var walls: [FloorPlanTrackedWall]
    /// Walls the step moved (straightened, extended, or kept by a merge).
    var changedWallIDs: Set<UUID>
    /// Straightened walls, closed gaps or removed walls, depending on the step.
    var changedCount: Int
    /// The furthest any end the step moved is from its original position.
    var largestShiftMeters: Double

    static func unchanged(_ walls: [FloorPlanTrackedWall]) -> FloorPlanCleanupStep {
        FloorPlanCleanupStep(walls: walls, changedWallIDs: [], changedCount: 0, largestShiftMeters: 0)
    }
}
