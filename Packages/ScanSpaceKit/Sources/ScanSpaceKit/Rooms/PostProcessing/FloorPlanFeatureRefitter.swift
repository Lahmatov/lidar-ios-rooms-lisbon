import Foundation

/// A door, window or opening as the refitter sees it.
protocol FloorPlanRefittableFeature {
    var wallID: UUID? { get set }
    var start: PlanPoint { get set }
    var end: PlanPoint { get set }
}

extension FloorPlan.Door: FloorPlanRefittableFeature {}
extension FloorPlan.Window: FloorPlanRefittableFeature {}
extension FloorPlan.Opening: FloorPlanRefittableFeature {}

/// Step 4 of the clean-up: everything that hangs on walls follows them.
///
/// - Doors, windows and openings of a wall that changed (moved, or merged into another)
///   point to the remaining wall and are projected onto its line, clamped to its span.
///   A feature that would move further than the shift cap, or collapse to less than
///   `minimumWallLength`, keeps its position (but still points to the remaining wall).
///   Features without a wall or with an unknown wall are left alone.
/// - A room corner that lay within `cornerGapMeters` of a wall end before the clean-up
///   moves with it: to the intersection of the new lines of the two nearest such walls
///   (the room's own walls first) when they are not parallel, else by the same offset
///   as the nearest end. Corners that would move further than the cap stay.
/// - Objects never move, but one that is square to the wall it stands against (the mapper
///   squares furniture to the measured walls) turns with that wall, so it stays square.
enum FloorPlanFeatureRefitter {
    /// Lookups shared by the refit functions.
    struct Context {
        /// The walls before the clean-up, in plan order.
        let originalWallList: [FloorPlan.Wall]
        let originalWalls: [UUID: FloorPlan.Wall]
        let finalWalls: [UUID: FloorPlanTrackedWall]
        let mergedInto: [UUID: UUID]
        let cornerGap: Double
        /// `maximumShiftMeters` plus the rounding slack.
        let limit: Double

        init(
            originalWalls: [FloorPlan.Wall],
            finalWalls: [FloorPlanTrackedWall],
            mergedInto: [UUID: UUID],
            settings: FloorPlanCleanupSettings
        ) {
            originalWallList = originalWalls
            self.originalWalls = Dictionary(originalWalls.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.finalWalls = Dictionary(finalWalls.map { ($0.wall.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.mergedInto = mergedInto
            cornerGap = settings.cornerGapMeters
            limit = settings.maximumShiftMeters + FloorPlanCleanupGeometry.shiftSlack
        }

        /// The id of the remaining wall `id` ended up in (itself when not merged).
        func survivingID(for id: UUID) -> UUID {
            var current = id
            var steps = 0
            while let next = mergedInto[current], next != current, steps < mergedInto.count {
                current = next
                steps += 1
            }
            return current
        }

        /// Where an original wall end is after the clean-up: the end it became, or its
        /// projection onto the remaining wall's line when it disappeared in a merge.
        func newPosition(of key: FloorPlanWallEndpointKey, originallyAt point: PlanPoint) -> PlanPoint? {
            guard let tracked = finalWalls[survivingID(for: key.wallID)] else { return nil }
            if tracked.startKey == key { return tracked.wall.start }
            if tracked.endKey == key { return tracked.wall.end }
            return FloorPlanCleanupGeometry.projection(of: point, ontoLineFrom: tracked.wall.start, to: tracked.wall.end)
        }
    }

    /// `plan` with the cleaned walls and its features and room outlines refitted.
    static func refitted(_ plan: FloorPlan, walls: [FloorPlanTrackedWall], context: Context) -> FloorPlan {
        var result = plan
        result.walls = walls.map(\.wall)
        result.doors = plan.doors.map { refit($0, context: context) }
        result.windows = plan.windows.map { refit($0, context: context) }
        result.openings = plan.openings.map { refit($0, context: context) }
        result.rooms = plan.rooms.map { refit($0, context: context) }
        result.objects = plan.objects.map { refit($0, finalWalls: result.walls, context: context) }
        return result
    }

    // MARK: Features

    static func refit<Feature: FloorPlanRefittableFeature>(_ feature: Feature, context: Context) -> Feature {
        guard let oldWallID = feature.wallID, let originalWall = context.originalWalls[oldWallID] else { return feature }
        let newWallID = context.survivingID(for: oldWallID)
        guard let tracked = context.finalWalls[newWallID] else { return feature }
        var result = feature
        result.wallID = newWallID
        let wall = tracked.wall
        let wallChanged = newWallID != oldWallID || wall.start != originalWall.start || wall.end != originalWall.end
        guard wallChanged, tracked.isUsable,
              FloorPlanCleanupGeometry.isFinite(feature.start), FloorPlanCleanupGeometry.isFinite(feature.end)
        else { return result }
        let start = FloorPlanCleanupGeometry.clampedProjection(of: feature.start, ontoSegmentFrom: wall.start, to: wall.end)
        let end = FloorPlanCleanupGeometry.clampedProjection(of: feature.end, ontoSegmentFrom: wall.start, to: wall.end)
        let startShift = PlanGeometry.distance(start, feature.start)
        let endShift = PlanGeometry.distance(end, feature.end)
        guard startShift <= context.limit, endShift <= context.limit,
              PlanGeometry.distance(start, end) >= FloorPlanCleanupGeometry.minimumWallLength
        else { return result }
        if startShift > FloorPlanCleanupGeometry.noOpDistance { result.start = start }
        if endShift > FloorPlanCleanupGeometry.noOpDistance { result.end = end }
        return result
    }

    // MARK: Objects

    /// Largest angle (degrees) to the wall of an object that counts as square to it.
    static let squareObjectToleranceDegrees: Double = 0.01
    /// Turns of at most this many degrees are not written (rounding noise).
    static let noOpDegrees: Double = 1e-6

    static func refit(
        _ object: FloorPlan.ExistingObject,
        finalWalls: [FloorPlan.Wall],
        context: Context
    ) -> FloorPlan.ExistingObject {
        func turn(to degrees: Double) -> Double {
            abs((degrees - object.rotationDegrees).remainder(dividingBy: 360))
        }
        let before = FloorPlanMapper.alignedRotationDegrees(of: object, walls: context.originalWallList)
        guard turn(to: before) <= squareObjectToleranceDegrees else { return object }
        let after = FloorPlanMapper.alignedRotationDegrees(of: object, walls: finalWalls)
        guard turn(to: after) > noOpDegrees else { return object }
        var result = object
        result.rotationDegrees = after
        return result
    }

    // MARK: Rooms

    private struct CornerCandidate {
        let isOwnWall: Bool
        let distance: Double
        let wallIndex: Int
        let isStart: Bool
        let original: PlanPoint
        let moved: PlanPoint
        let lineStart: PlanPoint
        let lineEnd: PlanPoint
    }

    static func refit(_ room: FloorPlan.Room, context: Context) -> FloorPlan.Room {
        var result = room
        result.polygon = room.polygon.map { refitCorner($0, roomID: room.id, context: context) }
        return result
    }

    private static func refitCorner(_ corner: PlanPoint, roomID: UUID, context: Context) -> PlanPoint {
        guard FloorPlanCleanupGeometry.isFinite(corner) else { return corner }
        let candidates = cornerCandidates(near: corner, roomID: roomID, context: context)
        guard let nearest = candidates.first, candidates.contains(where: { $0.moved != $0.original }) else { return corner }
        var target = corner + (nearest.moved - nearest.original)
        for other in candidates.dropFirst() {
            guard let crossing = FloorPlanCleanupGeometry.lineIntersection(
                nearest.lineStart, nearest.lineEnd, other.lineStart, other.lineEnd
            ) else { continue }
            if PlanGeometry.distance(crossing, corner) <= context.limit { target = crossing }
            break
        }
        let shift = PlanGeometry.distance(target, corner)
        guard shift.isFinite, shift <= context.limit, shift > FloorPlanCleanupGeometry.noOpDistance else { return corner }
        return target
    }

    /// Original wall ends within `cornerGap` of the corner, the room's own (or unassigned)
    /// walls first, then nearest, then in plan order.
    private static func cornerCandidates(near corner: PlanPoint, roomID: UUID, context: Context) -> [CornerCandidate] {
        var candidates: [CornerCandidate] = []
        for (index, wall) in context.originalWallList.enumerated() where FloorPlanTrackedWall(wall: wall).isUsable {
            guard let remaining = context.finalWalls[context.survivingID(for: wall.id)] else { continue }
            for isStart in [true, false] {
                let point = isStart ? wall.start : wall.end
                let distance = PlanGeometry.distance(corner, point)
                let key = FloorPlanWallEndpointKey(wallID: wall.id, isStart: isStart)
                guard distance <= context.cornerGap,
                      let moved = context.newPosition(of: key, originallyAt: point)
                else { continue }
                candidates.append(CornerCandidate(
                    isOwnWall: wall.roomID == nil || wall.roomID == roomID,
                    distance: distance,
                    wallIndex: index,
                    isStart: isStart,
                    original: point,
                    moved: moved,
                    lineStart: remaining.wall.start,
                    lineEnd: remaining.wall.end
                ))
            }
        }
        return candidates.sorted { first, second in
            (first.isOwnWall ? 0 : 1, first.distance, first.wallIndex, first.isStart ? 0 : 1)
                < (second.isOwnWall ? 0 : 1, second.distance, second.wallIndex, second.isStart ? 0 : 1)
        }
    }

    // MARK: Shift

    /// The furthest any wall end, feature end or room corner of `original` is from its
    /// place in `cleaned`.
    static func largestShift(from original: FloorPlan, to cleaned: FloorPlan, context: Context) -> Double {
        var largest = 0.0
        func include(_ a: PlanPoint, _ b: PlanPoint) {
            let distance = PlanGeometry.distance(a, b)
            if distance.isFinite { largest = Swift.max(largest, distance) }
        }
        for wall in original.walls where FloorPlanTrackedWall(wall: wall).isUsable {
            for isStart in [true, false] {
                let point = isStart ? wall.start : wall.end
                let key = FloorPlanWallEndpointKey(wallID: wall.id, isStart: isStart)
                if let moved = context.newPosition(of: key, originallyAt: point) { include(point, moved) }
            }
        }
        let featurePairs = zip(original.wallFeatures, cleaned.wallFeatures)
        for (before, after) in featurePairs {
            include(before.start, after.start)
            include(before.end, after.end)
        }
        for (before, after) in zip(original.rooms, cleaned.rooms) {
            for (old, new) in zip(before.polygon, after.polygon) { include(old, new) }
        }
        return largest
    }
}
