import Foundation

/// A part of a room outline that was cut by a straight line. The outline runs from one end
/// of the cut round to the other, so its closing edge (last corner to first) is the cut.
struct PlanOutlinePart: Equatable, Sendable {
    var polygon: [PlanPoint]

    var area: Double { PlanGeometry.area(of: polygon) }

    /// The edges that were edges of the whole outline.
    var edgesWithoutCut: [PlanOutlineEdge] {
        zip(polygon, polygon.dropFirst()).map { PlanOutlineEdge(start: $0, end: $1) }
    }
}

struct PlanOutlineSplit: Equatable, Sendable {
    var larger: PlanOutlinePart
    var smaller: PlanOutlinePart
}

// Attaching new walls to the plan and cutting room outlines in two.
extension PlanTopology {
    /// Areas (square metres) that differ by less count as equal.
    static let areaNoise: Double = 1e-9

    // MARK: Attaching

    /// `point`, or the place within `PlanEditLimits.joinTolerance` of it that a new wall
    /// attaches to: a room corner, else a wall end, else the nearest point on an outline,
    /// else on a wall.
    func attached(_ point: PlanPoint) -> PlanPoint {
        let roomCorners = plan.rooms.flatMap(\.polygon)
        if let corner = PlanTopology.nearest(of: roomCorners, to: point) { return corner }
        let wallEnds = plan.walls.flatMap { [$0.start, $0.end] }
        if let wallEnd = PlanTopology.nearest(of: wallEnds, to: point) { return wallEnd }
        let outlines = plan.rooms.flatMap { PlanTopology.edges(of: $0.polygon) }
        let onOutline = outlines.map { PlanTopology.closestPoint(to: point, on: $0) }
        if let place = PlanTopology.nearest(of: onOutline, to: point) { return place }
        let onWalls = plan.walls.map { PlanTopology.closestPoint(to: point, on: $0) }
        return PlanTopology.nearest(of: onWalls, to: point) ?? point
    }

    /// The closest candidate within the join tolerance; the first of equally close ones.
    private static func nearest(of candidates: [PlanPoint], to point: PlanPoint) -> PlanPoint? {
        let closest = candidates.min { first, second in
            PlanGeometry.distance(first, point) < PlanGeometry.distance(second, point)
        }
        guard let closest, isJoined(closest, point) else { return nil }
        return closest
    }

    private static func closestPoint(to point: PlanPoint, on line: some PlanSpan) -> PlanPoint {
        let fraction = PlanGeometry.closestPoint(to: point, onSegmentFrom: line.start, to: line.end).fraction
        return PlanGeometry.point(atFraction: fraction, from: line.start, to: line.end)
    }

    static func edges(of polygon: [PlanPoint]) -> [PlanOutlineEdge] {
        polygon.indices.map { index in
            PlanOutlineEdge(start: polygon[index], end: polygon[(index + 1) % polygon.count])
        }
    }

    // MARK: Cutting an outline

    /// Cuts the outline along the straight line between two points on it. Points that are
    /// not corners yet become corners of both parts.
    ///
    /// - Returns: `nil` when an end is not on the outline, when the line does not run
    ///   through the inside from end to end, or when a part would have no usable area.
    static func split(_ polygon: [PlanPoint], from start: PlanPoint, to end: PlanPoint) -> PlanOutlineSplit? {
        guard let withStart = inserting(start, into: polygon),
              let outline = inserting(end, into: withStart),
              let startIndex = nearestIndex(of: outline, to: start),
              let endIndex = nearestIndex(of: outline, to: end),
              startIndex != endIndex
        else { return nil }
        let first = Swift.min(startIndex, endIndex)
        let last = Swift.max(startIndex, endIndex)
        let between = PlanOutlinePart(polygon: Array(outline[first...last]))
        let around = PlanOutlinePart(polygon: Array(outline[last...]) + Array(outline[...first]))
        // A line outside the room cuts nothing off: one "part" then runs the wrong way round.
        let turn: Double = PlanGeometry.signedArea(of: between.polygon) * PlanGeometry.signedArea(of: around.polygon)
        guard turn > 0, isUsable(between), isUsable(around) else { return nil }
        // Equal halves: the part with the outline's first corner counts as the larger one, so
        // the result does not depend on the direction the wall was drawn in.
        if between.area > around.area + areaNoise {
            return PlanOutlineSplit(larger: between, smaller: around)
        }
        return PlanOutlineSplit(larger: around, smaller: between)
    }

    private static func isUsable(_ part: PlanOutlinePart) -> Bool {
        part.area >= PlanEditLimits.minimumRoomArea && PlanEditGeometry.isSimple(part.polygon)
    }

    /// The outline with `point` as a corner: unchanged when it has a corner there, `nil` when
    /// the point is not on it.
    private static func inserting(_ point: PlanPoint, into polygon: [PlanPoint]) -> [PlanPoint]? {
        guard polygon.count >= 3 else { return nil }
        if polygon.contains(where: { isJoined($0, point) }) { return polygon }
        let distances = edges(of: polygon).map { edge in
            PlanGeometry.closestPoint(to: point, onSegmentFrom: edge.start, to: edge.end).distance
        }
        guard let shortest = distances.min(), shortest <= PlanEditLimits.joinTolerance,
              let edgeIndex = distances.firstIndex(of: shortest)
        else { return nil }
        var outline = polygon
        outline.insert(point, at: edgeIndex + 1)
        return outline
    }

    private static func nearestIndex(of polygon: [PlanPoint], to point: PlanPoint) -> Int? {
        polygon.indices.min { first, second in
            PlanGeometry.distance(polygon[first], point) < PlanGeometry.distance(polygon[second], point)
        }
    }

    // MARK: Which part a wall belongs to

    /// Whether a wall of the room borders only the smaller part. A wall that borders neither
    /// (it stands inside the room) goes by its middle.
    static func bordersOnlySmallerPart(_ wall: FloorPlan.Wall, of split: PlanOutlineSplit) -> Bool {
        let borders = borderLength(of: wall, along: split.smaller.edgesWithoutCut)
        let bordersLarger = borderLength(of: wall, along: split.larger.edgesWithoutCut)
        if bordersLarger > PlanEditLimits.joinTolerance { return false }
        if borders > PlanEditLimits.joinTolerance { return true }
        return PlanGeometry.contains(wall.midpoint, in: split.smaller.polygon)
    }

    private static func borderLength(of wall: FloorPlan.Wall, along edges: [PlanOutlineEdge]) -> Double {
        edges.reduce(0) { total, edge in
            guard let shared = PlanTopology.overlap(of: edge, with: wall),
                  shared.lineDistance <= FloorPlanMapper.duplicateFeatureLineDistance
            else { return total }
            return total + Swift.max(0, shared.length)
        }
    }
}
