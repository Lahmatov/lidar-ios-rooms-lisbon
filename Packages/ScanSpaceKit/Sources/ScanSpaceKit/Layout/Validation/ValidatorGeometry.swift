import Foundation

/// Pure 2D geometry the layout validator's checks are built on, in plan metres
/// (`PlanPoint(x, z)`, see `FloorPlan` for the conventions).
///
/// Every function is total: it never traps and never loops without a bound. Non-finite
/// or degenerate input gives the documented neutral result (`false`, `0`, `.infinity`,
/// an empty array or `nil`), so a damaged plan or a wild model proposal can never crash
/// or hang the validator.
enum ValidatorGeometry {
    /// Threshold for "zero" in orientation tests, projections and lengths.
    static let epsilon: Double = 1e-9
    /// Smallest area (m²) of a polygon the checks can use.
    static let minimumUsableArea: Double = 1e-6
    /// Width (m) a side of `insetRectangle` collapses to when it is shorter than twice
    /// the inset: thin, but still a usable polygon.
    static let insetSliverWidth: Double = 0.002
    /// Bounds for `sector(center:from:to:segments:)`.
    static let sectorSegmentRange: ClosedRange<Int> = 1...64

    // MARK: Points

    static func isFinite(_ point: PlanPoint) -> Bool {
        point.x.isFinite && point.z.isFinite
    }

    /// At least three finite corners enclosing more than `minimumUsableArea`.
    static func isUsable(_ polygon: [PlanPoint]) -> Bool {
        guard polygon.count >= 3, allFinite(polygon) else { return false }
        let area = PlanGeometry.area(of: polygon)
        return area.isFinite && area > minimumUsableArea
    }

    /// The z component of the 3D cross product of `a` and `b` (twice the signed area of
    /// the triangle they span).
    static func cross(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        let first: Double = a.x * b.z
        let second: Double = a.z * b.x
        return first - second
    }

    /// The smallest axis-aligned rectangle around `points`; `nil` when there are none or
    /// one is not finite.
    static func bounds(of points: [PlanPoint]) -> PlanBounds? {
        guard !points.isEmpty, allFinite(points) else { return nil }
        return PlanBounds(points: points)
    }

    // MARK: Distances

    /// Distance from `point` to the segment `start`–`end`; `.infinity` for non-finite input.
    static func distance(from point: PlanPoint, toSegmentFrom start: PlanPoint, to end: PlanPoint) -> Double {
        guard isFinite(point), isFinite(start), isFinite(end) else { return .infinity }
        let distance = PlanGeometry.closestPoint(to: point, onSegmentFrom: start, to: end).distance
        return distance.isFinite ? distance : .infinity
    }

    /// Distance from `point` to the nearest edge of `polygon` (closed: the last corner
    /// connects to the first), whether the point is inside or outside. `.infinity` for
    /// fewer than two points or non-finite input.
    static func distance(from point: PlanPoint, toBoundaryOf polygon: [PlanPoint]) -> Double {
        guard polygon.count >= 2, isFinite(point), allFinite(polygon) else { return .infinity }
        var best = Double.infinity
        for (start, end) in edges(of: polygon) {
            let candidate = distance(from: point, toSegmentFrom: start, to: end)
            best = Swift.min(best, candidate)
        }
        return best
    }

    // MARK: Segments

    /// `true` only when the segments cross at a single point inside both of them.
    /// Touching (an endpoint on the other segment), shared endpoints, collinear or
    /// parallel segments and non-finite input give `false`.
    static func segmentsCross(_ a1: PlanPoint, _ a2: PlanPoint, _ b1: PlanPoint, _ b2: PlanPoint) -> Bool {
        guard isFinite(a1), isFinite(a2), isFinite(b1), isFinite(b2) else { return false }
        let directionA = a2 - a1
        let directionB = b2 - b1
        let side1 = orientationSign(cross(directionA, b1 - a1))
        let side2 = orientationSign(cross(directionA, b2 - a1))
        let side3 = orientationSign(cross(directionB, a1 - b1))
        let side4 = orientationSign(cross(directionB, a2 - b1))
        let straddlesA = side1 * side2 < 0
        let straddlesB = side3 * side4 < 0
        return straddlesA && straddlesB
    }

    // MARK: Containment

    /// `true` when `point` lies inside the convex `polygon` or on its boundary, for
    /// either winding. `false` for an unusable polygon or a non-finite point.
    static func contains(_ point: PlanPoint, inConvex polygon: [PlanPoint]) -> Bool {
        guard isFinite(point), isUsable(polygon) else { return false }
        var hasPositive = false
        var hasNegative = false
        for (start, end) in edges(of: polygon) {
            let side = orientationSign(cross(end - start, point - start))
            if side > 0 { hasPositive = true }
            if side < 0 { hasNegative = true }
            if hasPositive && hasNegative { return false }
        }
        return true
    }

    /// `true` when the polygon `inner` lies inside `outline`, which may be concave (an
    /// L-shaped room): every inner corner is inside (`PlanGeometry.contains`) and no
    /// inner edge properly crosses an outline edge. Corners exactly on the outline may
    /// be reported either way, so callers inset a footprint by the tolerance first.
    /// `false` when either polygon is unusable.
    static func contains(_ inner: [PlanPoint], in outline: [PlanPoint]) -> Bool {
        guard isUsable(inner), isUsable(outline) else { return false }
        guard inner.allSatisfy({ PlanGeometry.contains($0, in: outline) }) else { return false }
        let outlineEdges = edges(of: outline)
        for (innerStart, innerEnd) in edges(of: inner) {
            for (outlineStart, outlineEnd) in outlineEdges
            where segmentsCross(innerStart, innerEnd, outlineStart, outlineEnd) {
                return false
            }
        }
        return true
    }

    // MARK: Convex polygons

    /// Penetration depth of two convex polygons by the separating-axis test over the
    /// edge normals of both: the smallest overlap of their projections on any axis.
    /// 0 as soon as one axis separates them or the overlap is at most `epsilon`
    /// (touching), and 0 when either polygon is unusable. Works for either winding.
    static func overlapDepth(_ a: [PlanPoint], _ b: [PlanPoint]) -> Double {
        guard isUsable(a), isUsable(b) else { return 0 }
        var smallest = Double.infinity
        for axis in edgeNormals(of: a) + edgeNormals(of: b) {
            let overlap = projectedOverlap(a, b, on: axis)
            guard overlap.isFinite, overlap > epsilon else { return 0 }
            smallest = Swift.min(smallest, overlap)
        }
        return smallest.isFinite ? smallest : 0
    }

    /// Shortest distance between two convex polygons: 0 when they touch, overlap or one
    /// contains the other; `.infinity` when either is unusable.
    static func distance(between a: [PlanPoint], and b: [PlanPoint]) -> Double {
        guard isUsable(a), isUsable(b) else { return .infinity }
        if overlapDepth(a, b) > 0 { return 0 }
        let aTouchesB = a.contains { Self.contains($0, inConvex: b) }
        let bTouchesA = b.contains { Self.contains($0, inConvex: a) }
        if aTouchesB || bTouchesA { return 0 }
        var best = Double.infinity
        for corner in a {
            best = Swift.min(best, distance(from: corner, toBoundaryOf: b))
        }
        for corner in b {
            best = Swift.min(best, distance(from: corner, toBoundaryOf: a))
        }
        return best
    }

    // MARK: Builders

    /// The rectangle `corners` (four corners in `LayoutMath.footprint` order) moved
    /// inwards by `inset` along both of its axes, derived from the edges [0]→[1] and
    /// [0]→[3]. Never inverts: a side shorter than `2 · inset` collapses to a sliver of
    /// `insetSliverWidth` (or its own length, when shorter) around the centre.
    /// The corners unchanged for `inset <= 0`; empty for anything but four finite
    /// corners or a non-finite inset.
    static func insetRectangle(_ corners: [PlanPoint], by inset: Double) -> [PlanPoint] {
        guard corners.count == 4, allFinite(corners), inset.isFinite else { return [] }
        guard inset > 0 else { return corners }
        let origin = corners[0]
        let alongFirst = corners[1] - origin
        let alongSecond = corners[3] - origin
        let firstHalf = insetHalfLength(of: alongFirst.magnitude, by: inset)
        let secondHalf = insetHalfLength(of: alongSecond.magnitude, by: inset)
        let halfFirst = alongFirst * 0.5
        let halfSecond = alongSecond * 0.5
        let center = origin + halfFirst + halfSecond
        let first = unitOrZero(alongFirst) * firstHalf
        let second = unitOrZero(alongSecond) * secondHalf
        return [
            center - first - second,
            center + first - second,
            center + first + second,
            center - first + second,
        ]
    }

    /// `[start, end, end + normal · depth, start + normal · depth]`; empty for non-finite
    /// input. `normal` is used as given (pass a unit vector for `depth` in metres).
    static func rectangle(
        from start: PlanPoint,
        to end: PlanPoint,
        toward normal: PlanPoint,
        depth: Double
    ) -> [PlanPoint] {
        guard isFinite(start), isFinite(end), isFinite(normal), depth.isFinite else { return [] }
        let offset = normal * depth
        let corners = [start, end, end + offset, start + offset]
        return allFinite(corners) ? corners : []
    }

    /// The rectangle centred on the segment `start`–`end`, `halfThickness` to each side:
    /// `[start − n, end − n, end + n, start + n]` with `n` the left-hand normal scaled to
    /// `halfThickness`. Empty for a degenerate segment, a non-positive or non-finite
    /// thickness, or non-finite points.
    static func band(from start: PlanPoint, to end: PlanPoint, halfThickness: Double) -> [PlanPoint] {
        guard isFinite(start), isFinite(end), halfThickness.isFinite, halfThickness > 0 else { return [] }
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return [] }
        let normal = PlanPoint(x: -direction.z, z: direction.x) * halfThickness
        let corners = [start - normal, end - normal, end + normal, start + normal]
        return allFinite(corners) ? corners : []
    }

    /// A pie slice for a door swing: `center` followed by `segments + 1` arc points from
    /// `from` to the direction of `to`, sweeping the shorter way (angles from `atan2(z, x)`;
    /// exactly opposite directions sweep towards +angle). The radius is
    /// `|from − center|`; `segments` is clamped to `sectorSegmentRange`. Empty for a
    /// zero radius, `to` on the centre or non-finite input.
    static func sector(center: PlanPoint, from: PlanPoint, to: PlanPoint, segments: Int = 8) -> [PlanPoint] {
        guard isFinite(center), isFinite(from), isFinite(to) else { return [] }
        let startVector = from - center
        let endVector = to - center
        let radius = startVector.magnitude
        guard radius.isFinite, radius > epsilon else { return [] }
        guard let endDirection = PlanGeometry.direction(from: center, to: to) else { return [] }
        let startAngle = atan2(startVector.z, startVector.x)
        let endAngle = atan2(endVector.z, endVector.x)
        let sweep = shorterSweep(from: startAngle, to: endAngle)
        let count = Swift.min(Swift.max(segments, sectorSegmentRange.lowerBound), sectorSegmentRange.upperBound)
        var points: [PlanPoint] = [center, from]
        for step in 1..<count {
            let fraction: Double = Double(step) / Double(count)
            let angle: Double = startAngle + sweep * fraction
            let offset = PlanPoint(x: cos(angle), z: sin(angle)) * radius
            points.append(center + offset)
        }
        points.append(center + endDirection * radius)
        return points
    }

    /// The unit normal of the segment on the side of `interior`; `nil` for a degenerate
    /// segment, an `interior` on the segment's line or non-finite input.
    static func inwardNormal(
        ofSegmentFrom start: PlanPoint,
        to end: PlanPoint,
        toward interior: PlanPoint
    ) -> PlanPoint? {
        guard isFinite(start), isFinite(end), isFinite(interior) else { return nil }
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return nil }
        let normal = PlanPoint(x: -direction.z, z: direction.x)
        let side = PlanGeometry.dot(interior - start, normal)
        guard side.isFinite, abs(side) > epsilon else { return nil }
        return side > 0 ? normal : normal * -1
    }

    // MARK: Helpers

    private static func allFinite(_ points: [PlanPoint]) -> Bool {
        points.allSatisfy { Self.isFinite($0) }
    }

    /// The closed polygon's edges, the last one from the last corner back to the first.
    /// A two-point polygon yields its one segment twice, which is harmless for distances.
    private static func edges(of polygon: [PlanPoint]) -> [(PlanPoint, PlanPoint)] {
        guard polygon.count >= 2, let last = polygon.last else { return [] }
        var result: [(PlanPoint, PlanPoint)] = []
        result.reserveCapacity(polygon.count)
        var previous = last
        for current in polygon {
            result.append((previous, current))
            previous = current
        }
        return result
    }

    /// −1, 0 or +1, with |value| <= `epsilon` (or NaN) counted as 0.
    private static func orientationSign(_ value: Double) -> Int {
        guard value.isFinite, abs(value) > epsilon else { return 0 }
        return value > 0 ? 1 : -1
    }

    /// Unit normals of the polygon's non-degenerate edges.
    private static func edgeNormals(of polygon: [PlanPoint]) -> [PlanPoint] {
        edges(of: polygon).compactMap { edge -> PlanPoint? in
            guard let direction = PlanGeometry.direction(from: edge.0, to: edge.1) else { return nil }
            return PlanPoint(x: -direction.z, z: direction.x)
        }
    }

    /// Length of the overlap of both polygons' projections on `axis`; negative when apart.
    private static func projectedOverlap(_ a: [PlanPoint], _ b: [PlanPoint], on axis: PlanPoint) -> Double {
        let rangeA = projection(of: a, on: axis)
        let rangeB = projection(of: b, on: axis)
        let upper = Swift.min(rangeA.max, rangeB.max)
        let lower = Swift.max(rangeA.min, rangeB.min)
        return upper - lower
    }

    private static func projection(of polygon: [PlanPoint], on axis: PlanPoint) -> (min: Double, max: Double) {
        var lowest = Double.infinity
        var highest = -Double.infinity
        for corner in polygon {
            let value = PlanGeometry.dot(corner, axis)
            lowest = Swift.min(lowest, value)
            highest = Swift.max(highest, value)
        }
        return (lowest, highest)
    }

    /// Half of a side of length `length` after insetting both ends by `inset`, never
    /// below half the sliver width (or half the side itself, when that is shorter).
    private static func insetHalfLength(of length: Double, by inset: Double) -> Double {
        let half: Double = length / 2
        let shrunk: Double = half - inset
        let sliverHalf: Double = insetSliverWidth / 2
        let minimumHalf: Double = Swift.min(half, sliverHalf)
        return Swift.max(shrunk, minimumHalf)
    }

    private static func unitOrZero(_ vector: PlanPoint) -> PlanPoint {
        let length = vector.magnitude
        guard length.isFinite, length > epsilon else { return .zero }
        return vector * (1 / length)
    }

    /// `end − start` wrapped into `(−π, π]`.
    private static func shorterSweep(from start: Double, to end: Double) -> Double {
        let fullTurn: Double = 2 * Double.pi
        var sweep: Double = end - start
        if sweep > Double.pi { sweep -= fullTurn }
        if sweep <= -Double.pi { sweep += fullTurn }
        return sweep
    }
}
