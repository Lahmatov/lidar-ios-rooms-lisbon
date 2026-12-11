import Foundation

/// Step 1 of the clean-up: the plan's main direction, and turning nearly aligned walls
/// onto it.
///
/// Main direction: walls are compared modulo 90°, so averages use the quadrupled angle
/// (0°, 90°, 180° and 270° all map to 0° and reinforce each other), weighted by length.
/// To stay robust against a few odd walls, every wall seeds a cluster (the walls that
/// would be straightened onto the seed's direction); the heaviest cluster wins and its
/// length-weighted quadrupled-angle mean is refined a few times. A wall belongs to a
/// cluster only when it could actually be straightened onto it (within the angle
/// tolerance and the shift cap), so walls that stay skewed never pull the main direction
/// away from the straightened ones; that keeps a second run a no-op.
enum FloorPlanWallStraightener {
    /// Refinement rounds after the heaviest cluster is chosen.
    static let refinementCount = 3
    /// Cluster weights (metres of wall) closer than this count as a tie; the earlier
    /// seed wins, which keeps the result deterministic.
    static let scoreTieMeters: Double = 1e-9
    /// A main direction this close to 0 (radians) is snapped to exactly 0, so walls of an
    /// axis-aligned plan end up exactly axis-aligned.
    static let axisSnapRadians: Double = 1e-12

    static func straighten(_ walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> FloorPlanCleanupStep {
        guard let main = mainDirectionRadians(of: walls, settings: settings) else { return .unchanged(walls) }
        var result = walls
        var changedIDs = Set<UUID>()
        var count = 0
        var largest = 0.0
        for index in result.indices where result[index].isUsable {
            let tracked = result[index]
            guard let target = straightened(tracked, mainRadians: main, settings: settings) else { continue }
            result[index] = tracked.moved(start: target.start, end: target.end)
            changedIDs.insert(tracked.wall.id)
            count += 1
            largest = Swift.max(largest, tracked.shift(start: target.start, end: target.end))
        }
        return FloorPlanCleanupStep(walls: result, changedWallIDs: changedIDs, changedCount: count, largestShiftMeters: largest)
    }

    /// The main direction in radians, in −45°…45°; `nil` without usable walls.
    static func mainDirectionRadians(of walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> Double? {
        let candidates = walls.filter(\.isUsable)
        guard !candidates.isEmpty else { return nil }
        var best: (main: Double, score: Double)?
        for seed in candidates {
            let main = refined(FloorPlanCleanupGeometry.angle(of: seed.wall), walls: candidates, settings: settings)
            let score = clusterLength(around: main, walls: candidates, settings: settings)
            if let current = best, score <= current.score + scoreTieMeters { continue }
            best = (main, score)
        }
        guard var main = best?.main else { return nil }
        for _ in 0..<refinementCount {
            main = refined(main, walls: candidates, settings: settings)
        }
        main = main.remainder(dividingBy: FloorPlanCleanupGeometry.quarterTurn)
        guard main.isFinite else { return nil }
        return abs(main) < axisSnapRadians ? 0 : main
    }

    /// The new ends of the wall turned about its midpoint onto the main direction or its
    /// perpendicular (whichever is closest, keeping the wall's sense); `nil` when the wall
    /// is already straight, outside the angle tolerance, or would move beyond the cap.
    static func straightened(
        _ tracked: FloorPlanTrackedWall,
        mainRadians main: Double,
        settings: FloorPlanCleanupSettings
    ) -> (start: PlanPoint, end: PlanPoint)? {
        let wall = tracked.wall
        guard tracked.isUsable, let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return nil }
        let deviation = FloorPlanCleanupGeometry.deviation(of: FloorPlanCleanupGeometry.angle(of: wall), from: main)
        let tolerance: Double = settings.angleToleranceDegrees * .pi / 180
        guard abs(deviation) <= tolerance + FloorPlanCleanupGeometry.noOpAngle,
              abs(deviation) > FloorPlanCleanupGeometry.noOpAngle
        else { return nil }
        let target = closestAxis(to: direction, mainRadians: main)
        let halfLength: Double = wall.length / 2
        let midpoint = wall.midpoint
        let start = midpoint - target * halfLength
        let end = midpoint + target * halfLength
        guard FloorPlanCleanupGeometry.isFinite(start), FloorPlanCleanupGeometry.isFinite(end),
              tracked.respectsShiftLimit(start: start, end: end, limit: settings.maximumShiftMeters)
        else { return nil }
        return (start, end)
    }

    /// Of the four unit vectors along and across the main direction, the one closest to
    /// `direction`. Built from `cos`/`sin` of the main angle so that a main direction of
    /// exactly 0 gives exactly axis-aligned vectors.
    static func closestAxis(to direction: PlanPoint, mainRadians main: Double) -> PlanPoint {
        let along = PlanPoint(x: cos(main), z: sin(main))
        let across = PlanPoint(x: -along.z, z: along.x)
        let choices = [along, across, along * -1, across * -1]
        var best = along
        var bestDot = -Double.infinity
        for choice in choices {
            let alignment = PlanGeometry.dot(choice, direction)
            if alignment > bestDot {
                bestDot = alignment
                best = choice
            }
        }
        return best
    }

    // MARK: Clusters

    /// Whether the wall would be straightened onto `main` (or already is).
    private static func isInCluster(_ tracked: FloorPlanTrackedWall, around main: Double, settings: FloorPlanCleanupSettings) -> Bool {
        let deviation = FloorPlanCleanupGeometry.deviation(of: FloorPlanCleanupGeometry.angle(of: tracked.wall), from: main)
        let tolerance: Double = settings.angleToleranceDegrees * .pi / 180
        guard abs(deviation) <= tolerance + FloorPlanCleanupGeometry.noOpAngle else { return false }
        if abs(deviation) <= FloorPlanCleanupGeometry.noOpAngle { return true }
        return straightened(tracked, mainRadians: main, settings: settings) != nil
    }

    private static func clusterLength(around main: Double, walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> Double {
        walls.reduce(0.0) { total, tracked in
            isInCluster(tracked, around: main, settings: settings) ? total + tracked.wall.length : total
        }
    }

    /// The length-weighted quadrupled-angle mean of the cluster around `main`; `main`
    /// itself when the cluster is empty or its directions cancel out.
    private static func refined(_ main: Double, walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> Double {
        var sumCos = 0.0
        var sumSin = 0.0
        for tracked in walls where isInCluster(tracked, around: main, settings: settings) {
            let length = tracked.wall.length
            let quadrupled: Double = 4 * FloorPlanCleanupGeometry.angle(of: tracked.wall)
            sumCos += length * cos(quadrupled)
            sumSin += length * sin(quadrupled)
        }
        let magnitude = (sumCos * sumCos + sumSin * sumSin).squareRoot()
        guard magnitude.isFinite, magnitude > 1e-12 else { return main }
        return atan2(sumSin, sumCos) / 4
    }
}
