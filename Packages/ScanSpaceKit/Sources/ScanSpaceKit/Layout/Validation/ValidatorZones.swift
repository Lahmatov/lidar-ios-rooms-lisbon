import Foundation

/// The areas the checks keep free (door swings, doorways, window zones, access strips)
/// and small polygon helpers for measuring and highlighting. All polygons are convex and
/// in plan metres; builders return no zone for degenerate input.
enum ValidatorZones {
    /// Half width of the highlighted band across a too-narrow gap.
    static let gapRegionHalfThickness: Double = 0.1

    // MARK: Doors and openings

    /// The area a door leaf sweeps: a quarter-circle sector around the hinge when the
    /// swing is known, else a rectangle as deep as the door is wide on both sides.
    /// Openings have no swing.
    static func swingZones(of entrance: ValidatorEntrance) -> [[PlanPoint]] {
        guard entrance.kind == .door else { return [] }
        if let door = entrance.door, let swing = door.swing, let leaf = PlanLayout.doorLeaf(of: door, swing: swing) {
            let sector = ValidatorGeometry.sector(center: leaf.hinge, from: leaf.closedTip, to: leaf.openTip)
            return ValidatorGeometry.isUsable(sector) ? [sector] : []
        }
        return strips(alongSpanFrom: entrance.start, to: entrance.end, depth: entrance.width)
    }

    /// The doorway: `depth` (the walking agent's radius) in front of the span on both sides.
    static func doorwayZones(of entrance: ValidatorEntrance, depth: Double) -> [[PlanPoint]] {
        strips(alongSpanFrom: entrance.start, to: entrance.end, depth: depth)
    }

    // MARK: Windows

    /// `windowDistanceMeters` in front of the window on the side of each room whose
    /// outline it lies on; on both sides when it lies on none.
    static func windowZones(of window: ValidatorWindow, context: LayoutValidatorContext) -> [[PlanPoint]] {
        let start = window.window.start
        let end = window.window.end
        let depth = context.settings.windowDistanceMeters
        var zones: [[PlanPoint]] = []
        for room in context.roomsAlongSpan(from: start, to: end) {
            guard let normal = context.inwardNormal(ofSpanFrom: start, to: end, into: room) else { continue }
            let zone = ValidatorGeometry.rectangle(from: start, to: end, toward: normal, depth: depth)
            if ValidatorGeometry.isUsable(zone) {
                zones.append(zone)
            }
        }
        return zones.isEmpty ? strips(alongSpanFrom: start, to: end, depth: depth) : zones
    }

    // MARK: Item sides

    /// The edge of a placement's footprint on `side` and the unit vector pointing out of it.
    static func sideEdge(
        of placement: ValidatorPlacement,
        side: FurnitureFront
    ) -> (start: PlanPoint, end: PlanPoint, outward: PlanPoint)? {
        guard let edge = LayoutMath.frontEdge(of: placement.footprint, front: side) else { return nil }
        let outward = LayoutMath.frontDirection(of: side, rotationDegrees: placement.rotationDegrees)
        guard ValidatorGeometry.isFinite(outward) else { return nil }
        return (edge.start, edge.end, outward)
    }

    /// The strip `depth` deep outside the footprint edge on `side`; empty when unusable.
    static func accessStrip(of placement: ValidatorPlacement, side: FurnitureFront, depth: Double) -> [PlanPoint] {
        guard let edge = sideEdge(of: placement, side: side) else { return [] }
        let strip = ValidatorGeometry.rectangle(from: edge.start, to: edge.end, toward: edge.outward, depth: depth)
        return ValidatorGeometry.isUsable(strip) ? strip : []
    }

    // MARK: Building blocks

    /// Rectangles `depth` deep on both sides of the span (left first); empty when degenerate.
    static func strips(alongSpanFrom start: PlanPoint, to end: PlanPoint, depth: Double) -> [[PlanPoint]] {
        guard let direction = PlanGeometry.direction(from: start, to: end) else { return [] }
        let normals = [
            PlanGeometry.normal(of: direction, side: .left),
            PlanGeometry.normal(of: direction, side: .right),
        ]
        var zones: [[PlanPoint]] = []
        for normal in normals {
            let zone = ValidatorGeometry.rectangle(from: start, to: end, toward: normal, depth: depth)
            if ValidatorGeometry.isUsable(zone) {
                zones.append(zone)
            }
        }
        return zones
    }

    // MARK: Measuring

    /// How far one convex polygon must move to stop overlapping the other: the smallest,
    /// over the edge normals of both, of the shorter way out along that axis. 0 when they
    /// do not overlap or either is unusable. Used for the "move it at least" numbers
    /// (`ValidatorGeometry.overlapDepth` decides whether there is an overlap at all).
    static func separationDistance(_ a: [PlanPoint], _ b: [PlanPoint]) -> Double {
        guard ValidatorGeometry.isUsable(a), ValidatorGeometry.isUsable(b) else { return 0 }
        var smallest = Double.infinity
        for axis in edgeNormals(of: a) + edgeNormals(of: b) {
            let rangeA = projection(of: a, on: axis)
            let rangeB = projection(of: b, on: axis)
            let pushForward: Double = rangeA.max - rangeB.min
            let pushBackward: Double = rangeB.max - rangeA.min
            let shorter = Swift.min(pushForward, pushBackward)
            guard shorter.isFinite, shorter > ValidatorGeometry.epsilon else { return 0 }
            smallest = Swift.min(smallest, shorter)
        }
        return smallest.isFinite ? smallest : 0
    }

    /// The closest pair of points of two disjoint convex polygons (one on each), or `nil`
    /// when either is unusable.
    static func closestPoints(between a: [PlanPoint], and b: [PlanPoint]) -> (PlanPoint, PlanPoint)? {
        guard ValidatorGeometry.isUsable(a), ValidatorGeometry.isUsable(b) else { return nil }
        var best: (PlanPoint, PlanPoint)?
        var bestDistance = Double.infinity
        for corner in a {
            guard let nearest = nearestPoint(to: corner, onBoundaryOf: b) else { continue }
            let distance = PlanGeometry.distance(corner, nearest)
            if distance < bestDistance {
                bestDistance = distance
                best = (corner, nearest)
            }
        }
        for corner in b {
            guard let nearest = nearestPoint(to: corner, onBoundaryOf: a) else { continue }
            let distance = PlanGeometry.distance(corner, nearest)
            if distance < bestDistance {
                bestDistance = distance
                best = (nearest, corner)
            }
        }
        return best
    }

    /// The point of `polygon`'s outline nearest to `point`; `nil` for fewer than two corners.
    static func nearestPoint(to point: PlanPoint, onBoundaryOf polygon: [PlanPoint]) -> PlanPoint? {
        guard polygon.count >= 2, var previous = polygon.last else { return nil }
        var best: PlanPoint?
        var bestDistance = Double.infinity
        for current in polygon {
            let closest = PlanGeometry.closestPoint(to: point, onSegmentFrom: previous, to: current)
            if closest.distance < bestDistance {
                bestDistance = closest.distance
                best = PlanGeometry.point(atFraction: closest.fraction, from: previous, to: current)
            }
            previous = current
        }
        return best
    }

    /// The overlap of `subject` with the convex polygon `clip` (Sutherland–Hodgman);
    /// empty when they do not overlap or either is unusable. For highlighting only.
    static func intersection(_ subject: [PlanPoint], _ clip: [PlanPoint]) -> [PlanPoint] {
        guard ValidatorGeometry.isUsable(subject), ValidatorGeometry.isUsable(clip),
              var edgeStart = clip.last
        else { return [] }
        let orientation: Double = PlanGeometry.signedArea(of: clip) > 0 ? 1 : -1
        var output = subject
        for edgeEnd in clip {
            output = clipped(output, edgeStart: edgeStart, edgeEnd: edgeEnd, orientation: orientation)
            edgeStart = edgeEnd
        }
        return ValidatorGeometry.isUsable(output) ? output : []
    }

    /// A band across the gap between two disjoint polygons; empty when unusable.
    static func gapRegion(between a: [PlanPoint], and b: [PlanPoint]) -> [PlanPoint] {
        guard let points = closestPoints(between: a, and: b) else { return [] }
        return ValidatorGeometry.band(from: points.0, to: points.1, halfThickness: gapRegionHalfThickness)
    }

    /// The longest part of `range` that none of the `covered` intervals touches.
    static func widestUncovered(in range: ClosedRange<Double>, covered: [ClosedRange<Double>]) -> Double {
        var widest: Double = 0
        var cursor = range.lowerBound
        for interval in covered.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let next = Swift.min(interval.lowerBound, range.upperBound)
            widest = Swift.max(widest, next - cursor)
            cursor = Swift.max(cursor, interval.upperBound)
        }
        return Swift.max(widest, range.upperBound - cursor)
    }

    /// Where the convex `polygon` overlaps the convex `zone`, measured along the unit vector
    /// `axis`; `nil` when they do not overlap.
    static func coveredInterval(of zone: [PlanPoint], by polygon: [PlanPoint], along axis: PlanPoint) -> ClosedRange<Double>? {
        let overlap = intersection(polygon, zone)
        guard !overlap.isEmpty else { return nil }
        let extent = projection(of: overlap, on: axis)
        guard extent.min.isFinite, extent.max.isFinite, extent.min <= extent.max else { return nil }
        return extent.min...extent.max
    }

    // MARK: Helpers

    /// One Sutherland–Hodgman step: the part of `polygon` on the inner side of the edge.
    private static func clipped(
        _ polygon: [PlanPoint],
        edgeStart: PlanPoint,
        edgeEnd: PlanPoint,
        orientation: Double
    ) -> [PlanPoint] {
        guard var previous = polygon.last else { return [] }
        var result: [PlanPoint] = []
        for current in polygon {
            let currentInside = side(of: current, edgeStart: edgeStart, edgeEnd: edgeEnd) * orientation >= 0
            let previousInside = side(of: previous, edgeStart: edgeStart, edgeEnd: edgeEnd) * orientation >= 0
            if currentInside != previousInside,
               let crossing = lineIntersection(previous, current, edgeStart, edgeEnd) {
                result.append(crossing)
            }
            if currentInside {
                result.append(current)
            }
            previous = current
        }
        return result
    }

    /// Positive on the left of `edgeStart → edgeEnd` in the mathematical x/z frame.
    private static func side(of point: PlanPoint, edgeStart: PlanPoint, edgeEnd: PlanPoint) -> Double {
        ValidatorGeometry.cross(edgeEnd - edgeStart, point - edgeStart)
    }

    /// Where the line through `a1`, `a2` meets the line through `b1`, `b2`; `nil` when parallel.
    private static func lineIntersection(
        _ a1: PlanPoint,
        _ a2: PlanPoint,
        _ b1: PlanPoint,
        _ b2: PlanPoint
    ) -> PlanPoint? {
        let directionA = a2 - a1
        let directionB = b2 - b1
        let denominator = ValidatorGeometry.cross(directionA, directionB)
        guard denominator.isFinite, abs(denominator) > ValidatorGeometry.epsilon else { return nil }
        let numerator = ValidatorGeometry.cross(b1 - a1, directionB)
        let fraction: Double = numerator / denominator
        return a1 + directionA * fraction
    }

    private static func edgeNormals(of polygon: [PlanPoint]) -> [PlanPoint] {
        guard var previous = polygon.last else { return [] }
        var normals: [PlanPoint] = []
        for current in polygon {
            if let direction = PlanGeometry.direction(from: previous, to: current) {
                normals.append(PlanPoint(x: -direction.z, z: direction.x))
            }
            previous = current
        }
        return normals
    }

    static func projection(of polygon: [PlanPoint], on axis: PlanPoint) -> (min: Double, max: Double) {
        var lowest = Double.infinity
        var highest = -Double.infinity
        for corner in polygon {
            let value = PlanGeometry.dot(corner, axis)
            lowest = Swift.min(lowest, value)
            highest = Swift.max(highest, value)
        }
        return (lowest, highest)
    }
}
