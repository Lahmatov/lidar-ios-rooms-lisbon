import Foundation

/// Step 2 of the clean-up: closes small gaps (and trims small overshoots) where walls
/// meet.
///
/// - Corners: ends of two different walls at most `cornerGapMeters` apart are joined,
///   nearest pairs first, each end at most once. Non-parallel walls meet at the
///   intersection of their lines. Nearly parallel walls are joined only end to end (not
///   side by side) and only when their lines are at most `collinearOffsetMeters` apart:
///   each end then moves along its own line to the point level with the gap's midpoint,
///   so exactly collinear walls meet at that midpoint.
/// - T-junctions: an end that is still free and lies within `cornerGapMeters` of another
///   wall (not parallel to it) is extended or trimmed along its own line onto that wall,
///   when the crossing point lies within the other wall's span.
///
/// Ends only slide along their own wall line, so no wall turns. Ends that already meet
/// another wall's end are left alone. Every move respects the shift cap against the
/// original plan and must leave the wall at least `minimumWallLength` long and pointing
/// the same way.
enum FloorPlanCornerCloser {
    /// One end of one wall, by index into the walls being processed.
    struct EndReference: Hashable {
        let index: Int
        let isStart: Bool
    }

    private struct CandidatePair {
        let distance: Double
        let first: Int
        let second: Int
    }

    static func close(_ walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> FloorPlanCleanupStep {
        var state = walls
        let ends = walls.indices
            .filter { walls[$0].isUsable }
            .flatMap { [EndReference(index: $0, isStart: true), EndReference(index: $0, isStart: false)] }
        var used = Set(ends.filter { meetsAnotherEnd($0, ends: ends, walls: walls) })
        var changedIDs = Set<UUID>()
        var count = 0
        var largest = 0.0

        for pair in candidatePairs(ends: ends, walls: walls, settings: settings) {
            let first = ends[pair.first]
            let second = ends[pair.second]
            guard !used.contains(first), !used.contains(second),
                  let joint = joinedPoints(first, second, walls: state, settings: settings),
                  let movedFirst = moving(first, to: joint.first, in: state, settings: settings),
                  let movedSecond = moving(second, to: joint.second, in: state, settings: settings)
            else { continue }
            let firstShift = PlanGeometry.distance(joint.first, state[first.index].point(isStart: first.isStart))
            let secondShift = PlanGeometry.distance(joint.second, state[second.index].point(isStart: second.isStart))
            guard firstShift > FloorPlanCleanupGeometry.noOpDistance || secondShift > FloorPlanCleanupGeometry.noOpDistance
            else { continue }
            for (end, moved, shift) in [(first, movedFirst, firstShift), (second, movedSecond, secondShift)]
            where shift > FloorPlanCleanupGeometry.noOpDistance {
                state[end.index] = moved
                changedIDs.insert(moved.wall.id)
                largest = Swift.max(largest, moved.shift(start: moved.wall.start, end: moved.wall.end))
            }
            used.insert(first)
            used.insert(second)
            count += 1
        }

        for end in ends where !used.contains(end) {
            guard !meetsAnotherEnd(end, ends: ends, walls: state),
                  let target = tJunctionPoint(for: end, walls: state, settings: settings),
                  PlanGeometry.distance(target, state[end.index].point(isStart: end.isStart)) > FloorPlanCleanupGeometry.noOpDistance,
                  let moved = moving(end, to: target, in: state, settings: settings)
            else { continue }
            state[end.index] = moved
            used.insert(end)
            changedIDs.insert(moved.wall.id)
            count += 1
            largest = Swift.max(largest, moved.shift(start: moved.wall.start, end: moved.wall.end))
        }
        return FloorPlanCleanupStep(walls: state, changedWallIDs: changedIDs, changedCount: count, largestShiftMeters: largest)
    }

    // MARK: Corners

    /// End pairs of different walls more than `noOpDistance` and at most `cornerGapMeters`
    /// apart, nearest first (ties in a fixed order).
    private static func candidatePairs(
        ends: [EndReference],
        walls: [FloorPlanTrackedWall],
        settings: FloorPlanCleanupSettings
    ) -> [CandidatePair] {
        var pairs: [CandidatePair] = []
        for first in ends.indices {
            for second in ends.indices where second > first && ends[second].index != ends[first].index {
                let a = walls[ends[first].index].point(isStart: ends[first].isStart)
                let b = walls[ends[second].index].point(isStart: ends[second].isStart)
                let distance = PlanGeometry.distance(a, b)
                guard distance > FloorPlanCleanupGeometry.noOpDistance, distance <= settings.cornerGapMeters else { continue }
                pairs.append(CandidatePair(distance: distance, first: first, second: second))
            }
        }
        return pairs.sorted { ($0.distance, $0.first, $0.second) < ($1.distance, $1.first, $1.second) }
    }

    /// Whether the end coincides (within `noOpDistance`) with an end of another wall.
    private static func meetsAnotherEnd(_ end: EndReference, ends: [EndReference], walls: [FloorPlanTrackedWall]) -> Bool {
        let point = walls[end.index].point(isStart: end.isStart)
        return ends.contains { other in
            other.index != end.index
                && PlanGeometry.distance(point, walls[other.index].point(isStart: other.isStart))
                <= FloorPlanCleanupGeometry.noOpDistance
        }
    }

    /// Where the two ends go to close the corner; `nil` when they must not be joined.
    private static func joinedPoints(
        _ first: EndReference,
        _ second: EndReference,
        walls: [FloorPlanTrackedWall],
        settings: FloorPlanCleanupSettings
    ) -> (first: PlanPoint, second: PlanPoint)? {
        let wallA = walls[first.index].wall
        let wallB = walls[second.index].wall
        if let corner = FloorPlanCleanupGeometry.lineIntersection(wallA.start, wallA.end, wallB.start, wallB.end) {
            return (corner, corner)
        }
        guard let directionA = PlanGeometry.direction(from: wallA.start, to: wallA.end),
              let directionB = PlanGeometry.direction(from: wallB.start, to: wallB.end)
        else { return nil }
        // Nearly parallel: only end to end, i.e. the walls run away from the gap on
        // opposite sides.
        let outwardA = first.isStart ? directionA * -1 : directionA
        let outwardB = second.isStart ? directionB * -1 : directionB
        guard PlanGeometry.dot(outwardA, outwardB) < 0 else { return nil }
        let pointA = first.isStart ? wallA.start : wallA.end
        let pointB = second.isStart ? wallB.start : wallB.end
        let lateral = abs(FloorPlanCleanupGeometry.cross(directionA, pointB - pointA))
        guard lateral <= settings.collinearOffsetMeters + FloorPlanCleanupGeometry.shiftSlack else { return nil }
        let middle = (pointA + pointB) * 0.5
        guard let onA = FloorPlanCleanupGeometry.projection(of: middle, ontoLineFrom: wallA.start, to: wallA.end),
              let onB = FloorPlanCleanupGeometry.projection(of: middle, ontoLineFrom: wallB.start, to: wallB.end)
        else { return nil }
        return (onA, onB)
    }

    // MARK: T-junctions

    /// The point on another wall's line (within its span) that the free end should move
    /// to, for the nearest such wall within `cornerGapMeters`; `nil` when the end already
    /// lies on a wall or none qualifies.
    private static func tJunctionPoint(
        for end: EndReference,
        walls: [FloorPlanTrackedWall],
        settings: FloorPlanCleanupSettings
    ) -> PlanPoint? {
        let own = walls[end.index].wall
        let point = end.isStart ? own.start : own.end
        var best: (distance: Double, point: PlanPoint)?
        for (index, other) in walls.enumerated() where index != end.index && other.isUsable {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: other.wall.start, to: other.wall.end)
            if closest.distance <= FloorPlanCleanupGeometry.noOpDistance { return nil }
            guard closest.distance <= settings.cornerGapMeters,
                  let crossing = FloorPlanCleanupGeometry.lineIntersection(own.start, own.end, other.wall.start, other.wall.end),
                  isWithinSpan(crossing, of: other.wall)
            else { continue }
            if let current = best, current.distance <= closest.distance { continue }
            best = (closest.distance, crossing)
        }
        return best?.point
    }

    private static func isWithinSpan(_ point: PlanPoint, of wall: FloorPlan.Wall) -> Bool {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return false }
        let along = PlanGeometry.dot(point - wall.start, direction)
        let slack = FloorPlanCleanupGeometry.noOpDistance
        return along >= -slack && along <= wall.length + slack
    }

    // MARK: Moving ends

    /// The wall with `end` moved to `point`; `nil` when that would flip or collapse the
    /// wall or break the shift cap.
    private static func moving(
        _ end: EndReference,
        to point: PlanPoint,
        in walls: [FloorPlanTrackedWall],
        settings: FloorPlanCleanupSettings
    ) -> FloorPlanTrackedWall? {
        let tracked = walls[end.index]
        let start = end.isStart ? point : tracked.wall.start
        let finish = end.isStart ? tracked.wall.end : point
        guard FloorPlanCleanupGeometry.isFinite(start), FloorPlanCleanupGeometry.isFinite(finish),
              let direction = PlanGeometry.direction(from: tracked.wall.start, to: tracked.wall.end)
        else { return nil }
        let delta = finish - start
        guard delta.magnitude >= FloorPlanCleanupGeometry.minimumWallLength,
              PlanGeometry.dot(delta, direction) > 0,
              tracked.respectsShiftLimit(start: start, end: finish, limit: settings.maximumShiftMeters)
        else { return nil }
        return tracked.moved(start: start, end: finish)
    }
}
