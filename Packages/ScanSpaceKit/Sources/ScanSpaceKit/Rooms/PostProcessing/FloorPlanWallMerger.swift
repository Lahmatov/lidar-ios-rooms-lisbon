import Foundation

/// Step 3 of the clean-up: merges collinear segments of one wall.
///
/// Two walls merge when they belong to the same room (or both to none), are parallel
/// within `angleToleranceDegrees`, every end of each lies at most `collinearOffsetMeters`
/// from the other's line, their spans overlap or leave a gap of at most `cornerGapMeters`
/// (never across a real gap), and their heights agree within `heightToleranceMeters` (a
/// half-height wall in line with a full one stays its own wall). The merged wall keeps the
/// first wall's id, room and direction; its line is the length-weighted average of both
/// lines (the first wall's line exactly when they coincide), it spans both walls, and it
/// takes the larger height and thickness. The merge is skipped when any end (including the
/// inner ends that disappear) would end up further than the shift cap from where it started.
///
/// Repeats until no pair merges, so three or more segments end up as one.
enum FloorPlanWallMerger {
    /// Largest height difference (metres) between two segments of one wall; scans measure
    /// the same wall's segments a few centimetres apart.
    static let heightToleranceMeters: Double = 0.2

    struct Result: Equatable, Sendable {
        var step: FloorPlanCleanupStep
        /// Removed wall id → id of the wall it was merged into (always a remaining wall).
        var mergedInto: [UUID: UUID]
    }

    private struct MergeEnd {
        let along: Double
        let key: FloorPlanWallEndpointKey
        let original: PlanPoint
    }

    static func merge(_ walls: [FloorPlanTrackedWall], settings: FloorPlanCleanupSettings) -> Result {
        var state = walls
        var mergedInto: [UUID: UUID] = [:]
        var changedIDs = Set<UUID>()
        var count = 0
        var largest = 0.0
        while let merge = firstMerge(in: state, settings: settings) {
            let keptID = state[merge.first].wall.id
            let removedID = state[merge.second].wall.id
            mergedInto = mergedInto.mapValues { $0 == removedID ? keptID : $0 }
            mergedInto[removedID] = keptID
            state[merge.first] = merge.wall
            state.remove(at: merge.second)
            changedIDs.insert(keptID)
            changedIDs.remove(removedID)
            count += 1
            largest = Swift.max(largest, merge.wall.shift(start: merge.wall.wall.start, end: merge.wall.wall.end))
        }
        let step = FloorPlanCleanupStep(walls: state, changedWallIDs: changedIDs, changedCount: count, largestShiftMeters: largest)
        return Result(step: step, mergedInto: mergedInto)
    }

    /// `earlier` followed by `later`: every removed id points to a wall that remains.
    static func combined(_ earlier: [UUID: UUID], with later: [UUID: UUID]) -> [UUID: UUID] {
        var result = later
        for (removed, kept) in earlier {
            result[removed] = later[kept] ?? kept
        }
        return result
    }

    /// The first pair (in wall order) that can be merged, with the merged wall.
    private static func firstMerge(
        in walls: [FloorPlanTrackedWall],
        settings: FloorPlanCleanupSettings
    ) -> (first: Int, second: Int, wall: FloorPlanTrackedWall)? {
        for first in walls.indices {
            for second in walls.indices where second > first {
                guard canMerge(walls[first], walls[second], settings: settings),
                      let merged = mergedWall(walls[first], walls[second], settings: settings)
                else { continue }
                return (first, second, merged)
            }
        }
        return nil
    }

    static func canMerge(_ first: FloorPlanTrackedWall, _ second: FloorPlanTrackedWall, settings: FloorPlanCleanupSettings) -> Bool {
        let a = first.wall
        let b = second.wall
        guard first.isUsable, second.isUsable, a.roomID == b.roomID, haveMatchingHeights(a, b),
              let directionA = PlanGeometry.direction(from: a.start, to: a.end),
              let directionB = PlanGeometry.direction(from: b.start, to: b.end)
        else { return false }
        let sine = Swift.min(abs(FloorPlanCleanupGeometry.cross(directionA, directionB)), 1)
        let tolerance: Double = settings.angleToleranceDegrees * .pi / 180
        guard asin(sine) <= tolerance + FloorPlanCleanupGeometry.noOpAngle else { return false }
        let offset = settings.collinearOffsetMeters + FloorPlanCleanupGeometry.shiftSlack
        let isCloseToA = [b.start, b.end].allSatisfy {
            FloorPlanCleanupGeometry.lineDistance(from: $0, toLineFrom: a.start, to: a.end) <= offset
        }
        let isCloseToB = [a.start, a.end].allSatisfy {
            FloorPlanCleanupGeometry.lineDistance(from: $0, toLineFrom: b.start, to: b.end) <= offset
        }
        guard isCloseToA, isCloseToB else { return false }
        let alongStart = PlanGeometry.dot(b.start - a.start, directionA)
        let alongEnd = PlanGeometry.dot(b.end - a.start, directionA)
        let lower = Swift.min(alongStart, alongEnd)
        let upper = Swift.max(alongStart, alongEnd)
        let gap = Swift.max(lower - a.length, -upper)
        return gap <= settings.cornerGapMeters + FloorPlanCleanupGeometry.shiftSlack
    }

    /// Heights within `heightToleranceMeters`; a height that is not finite matches any.
    private static func haveMatchingHeights(_ a: FloorPlan.Wall, _ b: FloorPlan.Wall) -> Bool {
        guard a.height.isFinite, b.height.isFinite else { return true }
        return abs(a.height - b.height) <= heightToleranceMeters + FloorPlanCleanupGeometry.shiftSlack
    }

    /// The two walls as one, or `nil` when that would break the shift cap.
    static func mergedWall(
        _ first: FloorPlanTrackedWall,
        _ second: FloorPlanTrackedWall,
        settings: FloorPlanCleanupSettings
    ) -> FloorPlanTrackedWall? {
        let a = first.wall
        let b = second.wall
        guard let direction = PlanGeometry.direction(from: a.start, to: a.end) else { return nil }
        let normal = PlanPoint(x: -direction.z, z: direction.x)
        let offsetA = PlanGeometry.dot(a.midpoint, normal)
        let offsetB = PlanGeometry.dot(b.midpoint, normal)
        let offset: Double
        if abs(offsetA - offsetB) <= FloorPlanCleanupGeometry.noOpDistance {
            offset = offsetA
        } else {
            let totalLength: Double = a.length + b.length
            let weighted: Double = offsetA * a.length + offsetB * b.length
            offset = weighted / totalLength
        }
        let ends = [
            MergeEnd(along: PlanGeometry.dot(a.start, direction), key: first.startKey, original: first.originalStart),
            MergeEnd(along: PlanGeometry.dot(a.end, direction), key: first.endKey, original: first.originalEnd),
            MergeEnd(along: PlanGeometry.dot(b.start, direction), key: second.startKey, original: second.originalStart),
            MergeEnd(along: PlanGeometry.dot(b.end, direction), key: second.endKey, original: second.originalEnd),
        ]
        guard let lowest = ends.indices.min(by: { ends[$0].along < ends[$1].along }),
              let highest = ends.indices.max(by: { ends[$0].along < ends[$1].along }),
              lowest != highest
        else { return nil }
        let start = direction * ends[lowest].along + normal * offset
        let end = direction * ends[highest].along + normal * offset
        let innerEnds = ends.indices
            .filter { $0 != lowest && $0 != highest }
            .map { FloorPlanAbsorbedEndpoint(key: ends[$0].key, originalPoint: ends[$0].original) }
        var wall = a
        wall.start = start
        wall.end = end
        wall.height = larger(a.height, b.height)
        wall.thickness = larger(a.thickness, b.thickness)
        let merged = FloorPlanTrackedWall(
            wall: wall,
            startKey: ends[lowest].key,
            endKey: ends[highest].key,
            originalStart: ends[lowest].original,
            originalEnd: ends[highest].original,
            absorbed: first.absorbed + second.absorbed + innerEnds
        )
        guard merged.isUsable,
              merged.respectsShiftLimit(start: start, end: end, limit: settings.maximumShiftMeters)
        else { return nil }
        return merged
    }

    /// The larger finite value (the first when neither is finite).
    private static func larger(_ first: Double, _ second: Double) -> Double {
        guard second.isFinite else { return first }
        guard first.isFinite else { return second }
        return Swift.max(first, second)
    }
}
