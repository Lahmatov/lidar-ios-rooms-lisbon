import Foundation

// `PlanPoint` doubles as a 2D vector; these operators keep the plan maths readable.
extension PlanPoint {
    public static func + (lhs: PlanPoint, rhs: PlanPoint) -> PlanPoint {
        PlanPoint(x: lhs.x + rhs.x, z: lhs.z + rhs.z)
    }

    public static func - (lhs: PlanPoint, rhs: PlanPoint) -> PlanPoint {
        PlanPoint(x: lhs.x - rhs.x, z: lhs.z - rhs.z)
    }

    public static func * (lhs: PlanPoint, rhs: Double) -> PlanPoint {
        PlanPoint(x: lhs.x * rhs, z: lhs.z * rhs)
    }

    /// Length of the vector from the origin to this point.
    public var magnitude: Double { (x * x + z * z).squareRoot() }
}

/// Axis-aligned rectangle in the plan, in metres.
public struct PlanBounds: Equatable, Sendable {
    public var minX: Double
    public var minZ: Double
    public var maxX: Double
    public var maxZ: Double

    public init(minX: Double, minZ: Double, maxX: Double, maxZ: Double) {
        self.minX = minX
        self.minZ = minZ
        self.maxX = maxX
        self.maxZ = maxZ
    }

    /// The smallest rectangle around `points`; `nil` when there are none.
    public init?(points: [PlanPoint]) {
        guard let first = points.first else { return nil }
        var minX = first.x
        var maxX = first.x
        var minZ = first.z
        var maxZ = first.z
        for point in points.dropFirst() {
            minX = Swift.min(minX, point.x)
            maxX = Swift.max(maxX, point.x)
            minZ = Swift.min(minZ, point.z)
            maxZ = Swift.max(maxZ, point.z)
        }
        self.init(minX: minX, minZ: minZ, maxX: maxX, maxZ: maxZ)
    }

    /// Extent along x.
    public var width: Double { maxX - minX }
    /// Extent along z.
    public var depth: Double { maxZ - minZ }
    public var center: PlanPoint { PlanPoint(x: (minX + maxX) / 2, z: (minZ + maxZ) / 2) }
}

/// Pure 2D geometry in plan coordinates (metres, see `PlanPoint`). Shared by the
/// RoomPlan mapper, the 2D layout and the 3D shell so they agree on every convention.
public enum PlanGeometry {
    // MARK: Points and directions

    public static func distance(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        (b - a).magnitude
    }

    public static func dot(_ a: PlanPoint, _ b: PlanPoint) -> Double {
        a.x * b.x + a.z * b.z
    }

    /// Unit vector from `start` to `end`; `nil` when the points (almost) coincide.
    public static func direction(from start: PlanPoint, to end: PlanPoint) -> PlanPoint? {
        let delta = end - start
        let length = delta.magnitude
        guard length.isFinite, length > 1e-9 else { return nil }
        return delta * (1 / length)
    }

    /// The vector pointing to the given side of `direction`, seen in the top-down plan
    /// (x to the right, z towards the bottom). For a direction of +x, `.left` is −z
    /// (up on screen) and `.right` is +z (down on screen). The result has the same
    /// length as `direction`.
    public static func normal(of direction: PlanPoint, side: DoorSwing.Side) -> PlanPoint {
        switch side {
        case .left: PlanPoint(x: direction.z, z: -direction.x)
        case .right: PlanPoint(x: -direction.z, z: direction.x)
        }
    }

    /// Where the local +X axis (width) of an object rotated by `rotationRadians` about
    /// +Y points in the plan: `(cos r, −sin r)`.
    public static func widthAxis(rotationRadians: Double) -> PlanPoint {
        PlanPoint(x: cos(rotationRadians), z: -sin(rotationRadians))
    }

    /// Where the local +Z axis (depth) of an object rotated by `rotationRadians` about
    /// +Y points in the plan: `(sin r, cos r)`.
    public static func depthAxis(rotationRadians: Double) -> PlanPoint {
        PlanPoint(x: sin(rotationRadians), z: cos(rotationRadians))
    }

    /// The rotation about +Y (radians, in `(-π, π]`) whose `widthAxis` is `direction`.
    /// Inverse of `widthAxis(rotationRadians:)`; 0 for a zero vector.
    public static func rotationRadians(forWidthAxis direction: PlanPoint) -> Double {
        guard direction.magnitude > 1e-9 else { return 0 }
        return atan2(-direction.z, direction.x)
    }

    // MARK: Segments

    /// The point of the segment `start`–`end` closest to `point`.
    ///
    /// - Returns: `fraction` in `0...1` along the segment (0 for a zero-length segment)
    ///   and the `distance` in metres from `point` to that closest point.
    public static func closestPoint(
        to point: PlanPoint,
        onSegmentFrom start: PlanPoint,
        to end: PlanPoint
    ) -> (fraction: Double, distance: Double) {
        let delta = end - start
        let lengthSquared = dot(delta, delta)
        guard lengthSquared > 1e-18 else { return (0, distance(point, start)) }
        let raw = dot(point - start, delta) / lengthSquared
        let fraction = Swift.min(Swift.max(raw, 0), 1)
        let closest = start + delta * fraction
        return (fraction, distance(point, closest))
    }

    /// The point at `fraction` (0 = `start`, 1 = `end`) of the segment; values outside
    /// `0...1` extrapolate along its line.
    public static func point(atFraction fraction: Double, from start: PlanPoint, to end: PlanPoint) -> PlanPoint {
        start + (end - start) * fraction
    }

    // MARK: Polygons

    /// Shoelace area in square metres. Positive when the corners run counter-clockwise
    /// in a mathematical x/z frame (z up), which is clockwise in the plan as drawn on
    /// screen (z down). 0 for fewer than three corners.
    public static func signedArea(of polygon: [PlanPoint]) -> Double {
        guard polygon.count >= 3, var previous = polygon.last else { return 0 }
        var sum = 0.0
        for current in polygon {
            sum += previous.x * current.z - current.x * previous.z
            previous = current
        }
        return sum / 2
    }

    /// Unsigned area in square metres; 0 for a degenerate outline.
    public static func area(of polygon: [PlanPoint]) -> Double {
        abs(signedArea(of: polygon))
    }

    /// Area centroid of a simple polygon. Falls back to the average of the corners
    /// when the area is (almost) zero; `nil` for an empty outline.
    public static func centroid(of polygon: [PlanPoint]) -> PlanPoint? {
        guard !polygon.isEmpty else { return nil }
        let signed = signedArea(of: polygon)
        guard abs(signed) > 1e-12, var previous = polygon.last else {
            let sum = polygon.reduce(PlanPoint.zero, +)
            return sum * (1 / Double(polygon.count))
        }
        var cx = 0.0
        var cz = 0.0
        for current in polygon {
            let cross = previous.x * current.z - current.x * previous.z
            cx += (previous.x + current.x) * cross
            cz += (previous.z + current.z) * cross
            previous = current
        }
        return PlanPoint(x: cx / (6 * signed), z: cz / (6 * signed))
    }

    /// Even–odd point-in-polygon test. Points exactly on an edge may be reported
    /// either way; `false` for fewer than three corners.
    public static func contains(_ point: PlanPoint, in polygon: [PlanPoint]) -> Bool {
        guard polygon.count >= 3, var previous = polygon.last else { return false }
        var inside = false
        for current in polygon {
            if (current.z > point.z) != (previous.z > point.z) {
                let crossingX = current.x
                    + (point.z - current.z) * (previous.x - current.x) / (previous.z - current.z)
                if point.x < crossingX { inside.toggle() }
            }
            previous = current
        }
        return inside
    }
}

/// Formats floor areas. Areas are always shown in square metres, whatever length unit
/// is chosen in Settings (cm² and mm² are not useful for rooms).
public enum PlanAreaFormat {
    /// e.g. `20.04` → "20.0 m²".
    public static func string(squareMeters: Double, locale: Locale = .current) -> String {
        let number = squareMeters.formatted(
            .number
                .precision(.fractionLength(1))
                .grouping(.never)
                .locale(locale)
        )
        return "\(number) m²"
    }
}
