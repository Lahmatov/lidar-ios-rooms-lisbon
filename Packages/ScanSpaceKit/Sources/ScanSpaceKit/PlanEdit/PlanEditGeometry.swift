import Foundation

/// A stretch along a wall, in metres from the wall's `start`. `lower <= upper`.
public struct PlanWallExtent: Equatable, Sendable {
    public var lower: Double
    public var upper: Double

    public init(lower: Double, upper: Double) {
        self.lower = Swift.min(lower, upper)
        self.upper = Swift.max(lower, upper)
    }

    public var center: Double { (lower + upper) / 2 }
    public var width: Double { upper - lower }

    /// Whether the two stretches share more than `tolerance` metres.
    public func overlaps(_ other: PlanWallExtent, tolerance: Double = 1e-6) -> Bool {
        Swift.min(upper, other.upper) - Swift.max(lower, other.lower) > tolerance
    }
}

/// Geometry shared by the plan editing code (the wall editor, the feature editor, the
/// invariants and the editor's view model), so all of them measure the same way.
public enum PlanEditGeometry {
    // MARK: Along a wall

    /// How far `point` is along the wall's line, in metres from the wall's `start`
    /// (negative before the start, more than the length beyond the end). 0 for a wall
    /// without a direction.
    public static func offset(of point: PlanPoint, along wall: some PlanSpan) -> Double {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return 0 }
        return PlanGeometry.dot(point - wall.start, direction)
    }

    /// The point on the wall's line `offset` metres from its `start`; the start itself
    /// for a wall without a direction.
    public static func point(atOffset offset: Double, along wall: some PlanSpan) -> PlanPoint {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else { return wall.start }
        return wall.start + direction * offset
    }

    /// Signed distance of `point` from the wall's line in metres: positive on the
    /// `.right` side seen from `start` to `end`, negative on the `.left` side.
    public static func signedDistance(of point: PlanPoint, from wall: some PlanSpan) -> Double {
        guard let direction = PlanGeometry.direction(from: wall.start, to: wall.end) else {
            return PlanGeometry.distance(point, wall.start)
        }
        let normal = PlanGeometry.normal(of: direction, side: .right)
        return PlanGeometry.dot(point - wall.start, normal)
    }

    /// The stretch of the wall a door, window or opening takes.
    public static func extent(of span: some PlanSpan, on wall: some PlanSpan) -> PlanWallExtent {
        PlanWallExtent(lower: offset(of: span.start, along: wall), upper: offset(of: span.end, along: wall))
    }

    // MARK: Segments and outlines

    /// Whether the segments `a`–`b` and `c`–`d` cross or touch: a proper crossing, or an
    /// end of one within `tolerance` metres of the other.
    public static func segmentsTouch(
        _ a: PlanPoint, _ b: PlanPoint, _ c: PlanPoint, _ d: PlanPoint, tolerance: Double = 1e-6
    ) -> Bool {
        let d1 = orientation(c, d, a)
        let d2 = orientation(c, d, b)
        let d3 = orientation(a, b, c)
        let d4 = orientation(a, b, d)
        if d1 * d2 < 0, d3 * d4 < 0 { return true }
        if PlanGeometry.closestPoint(to: a, onSegmentFrom: c, to: d).distance <= tolerance { return true }
        if PlanGeometry.closestPoint(to: b, onSegmentFrom: c, to: d).distance <= tolerance { return true }
        if PlanGeometry.closestPoint(to: c, onSegmentFrom: a, to: b).distance <= tolerance { return true }
        if PlanGeometry.closestPoint(to: d, onSegmentFrom: a, to: b).distance <= tolerance { return true }
        return false
    }

    /// Whether the outline is a simple polygon: at least three corners, every corner
    /// finite, no two corners in a row on the same spot and no two edges that cross or
    /// touch (edges next to each other share their corner, which does not count).
    public static func isSimple(_ polygon: [PlanPoint], tolerance: Double = 1e-6) -> Bool {
        let count = polygon.count
        guard count >= 3 else { return false }
        for index in 0..<count {
            let point = polygon[index]
            guard point.x.isFinite, point.z.isFinite else { return false }
            let next = polygon[(index + 1) % count]
            if PlanGeometry.distance(point, next) <= tolerance { return false }
        }
        guard count > 3 else { return true }
        for first in 0..<count {
            let firstEnd = (first + 1) % count
            for second in (first + 1)..<count {
                let secondEnd = (second + 1) % count
                // Neighbours share a corner.
                if second == firstEnd || secondEnd == first { continue }
                if segmentsTouch(
                    polygon[first], polygon[firstEnd], polygon[second], polygon[secondEnd], tolerance: tolerance
                ) {
                    return false
                }
            }
        }
        return true
    }

    /// Twice the signed area of the triangle `a`, `b`, `c`.
    private static func orientation(_ a: PlanPoint, _ b: PlanPoint, _ c: PlanPoint) -> Double {
        (b.x - a.x) * (c.z - a.z) - (b.z - a.z) * (c.x - a.x)
    }
}

/// Names of plan elements for messages, the property panel and VoiceOver. A wall has no
/// name of its own in the file, so it is numbered within its room in plan order.
public enum PlanElementNaming {
    /// The room's name, or "Room 3" (its position in the plan) when it has none.
    public static func roomName(_ roomID: UUID, in plan: FloorPlan) -> String {
        guard let index = plan.rooms.firstIndex(where: { $0.id == roomID }) else { return "Room" }
        let trimmed = plan.rooms[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Room \(index + 1)" : trimmed
    }

    /// "Wall 2 of Living room"; "Shared wall 1" for a wall without a room; "Wall" for an
    /// id that is not in the plan.
    public static func wallName(_ wallID: UUID, in plan: FloorPlan) -> String {
        guard let wall = plan.wall(id: wallID) else { return "Wall" }
        var number = 0
        for other in plan.walls where other.roomID == wall.roomID {
            number += 1
            if other.id == wallID { break }
        }
        if let roomID = wall.roomID, plan.room(id: roomID) != nil {
            return "Wall \(number) of \(roomName(roomID, in: plan))"
        }
        return "Shared wall \(number)"
    }

    /// "door", "window" or "opening".
    public static func featureName(_ kind: FloorPlan.WallFeature.Kind) -> String {
        kind.rawValue
    }
}
