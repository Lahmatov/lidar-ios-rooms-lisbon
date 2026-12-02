import Foundation
import simd

/// Triangulates simple 2D polygons, optionally with holes, by ear clipping.
///
/// Used to cap the opening left by the flat-base cut. Holes are joined to the outer
/// ring with zero-width "bridge" edges (D. Eberly, *Triangulation by Ear Clipping*),
/// which turns the polygon with holes into one weakly simple ring that ordinary ear
/// clipping can handle.
///
/// Properties the cap relies on:
/// - Every ring edge ends up in exactly one output triangle, so the cap shares its
///   boundary edges with the wall and the cut mesh stays watertight. Collinear points
///   are therefore kept (they are corners of thin triangles, never dropped).
/// - Output triangles are counter-clockwise in the input's 2D coordinate system,
///   whatever the orientation of the input rings.
/// - Arithmetic runs in `Double` for robustness; inputs are `Float`.
///
/// Complexity: hole bridging is O(n) per hole; ear clipping tests each candidate ear
/// only against the remaining reflex vertices, which is O(n²) for typical cut
/// outlines (pathological spirals can be slower, hence `maximumVertexCount` and a
/// step budget of 64 per ring vertex, after which the input is refused).
public enum PolygonTriangulator {
    /// Inputs with more vertices than this (outer + holes) are refused.
    public static let maximumVertexCount = 20_000

    /// Ear clipping gives up (returns `nil`) after `ring count × this` steps, so a
    /// pathological outline cannot keep the export busy for minutes.
    // NOTE: Realistic cut outlines need a few steps per vertex; 64 leaves ample room.
    static let earClipIterationsPerVertex = 64

    /// Triangulates `outer` with `holes`.
    ///
    /// - Parameters:
    ///   - outer: The outer ring, clockwise or counter-clockwise, without repeating
    ///     the first point at the end (a repeated closing point is tolerated).
    ///   - holes: Rings strictly inside `outer` that must stay open. Rings that
    ///     enclose no area are ignored.
    /// - Returns: A flat list of triangle corner indices into the concatenation
    ///   `outer + holes[0] + holes[1] + …`, three per triangle, or `nil` when the
    ///   input is degenerate (fewer than 3 points, zero area, non-finite values, too
    ///   many vertices) or could not be triangulated (e.g. self-intersecting, or the
    ///   ear-clipping step budget ran out).
    public static func triangulate(outer: [SIMD2<Float>], holes: [[SIMD2<Float>]] = []) -> [Int]? {
        triangulate(outer: outer, holes: holes, iterationsPerVertex: earClipIterationsPerVertex)
    }

    /// `triangulate(outer:holes:)` with an explicit ear-clipping step budget (test seam).
    static func triangulate(outer: [SIMD2<Float>], holes: [[SIMD2<Float>]], iterationsPerVertex: Int) -> [Int]? {
        let totalCount = holes.reduce(outer.count) { $0 + $1.count }
        guard outer.count >= 3, totalCount <= maximumVertexCount else { return nil }

        var points: [SIMD2<Double>] = []
        points.reserveCapacity(totalCount)
        for point in outer { points.append(SIMD2<Double>(Double(point.x), Double(point.y))) }
        for hole in holes {
            for point in hole { points.append(SIMD2<Double>(Double(point.x), Double(point.y))) }
        }
        guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }

        var ring = cleanedRing(0..<outer.count, points)
        guard ring.count >= 3 else { return nil }
        let outerArea = signedArea(ring, points)
        guard outerArea != 0 else { return nil }
        if outerArea < 0 { ring.reverse() }

        var holeRings: [[Int]] = []
        var offset = outer.count
        for hole in holes {
            let range = offset..<(offset + hole.count)
            offset += hole.count
            guard hole.count >= 3 else { return nil }
            var holeRing = cleanedRing(range, points)
            guard holeRing.count >= 3 else { continue }
            let area = signedArea(holeRing, points)
            guard area != 0 else { continue }
            if area > 0 { holeRing.reverse() } // holes run clockwise
            holeRings.append(holeRing)
        }

        // Eberly: bridge holes in order of decreasing maximum x so that a ray to +x
        // from the current hole only meets the outer ring or already bridged holes.
        let maxX: ([Int]) -> Double = { hole in hole.map { points[$0].x }.max() ?? -Double.infinity }
        holeRings.sort { maxX($0) > maxX($1) }
        for hole in holeRings {
            guard bridge(hole, into: &ring, points) else { return nil }
        }
        return earClip(ring, points, iterationsPerVertex: iterationsPerVertex)
    }

    /// Even–odd point-in-polygon test (ray casting). Points exactly on an edge may
    /// be reported either way.
    public static func contains(_ point: SIMD2<Float>, in polygon: [SIMD2<Float>]) -> Bool {
        guard polygon.count >= 3 else { return false }
        let px = Double(point.x)
        let py = Double(point.y)
        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            let ay = Double(current.y)
            let by = Double(previous.y)
            if (ay > py) != (by > py) {
                let ax = Double(current.x)
                let bx = Double(previous.x)
                let crossingX = ax + (py - ay) * (bx - ax) / (by - ay)
                if px < crossingX { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    // MARK: - Ring preparation

    /// Indices of `range` with consecutive duplicate points (and a repeated closing
    /// point) removed.
    private static func cleanedRing(_ range: Range<Int>, _ points: [SIMD2<Double>]) -> [Int] {
        var ring: [Int] = []
        ring.reserveCapacity(range.count)
        for index in range {
            if let last = ring.last, points[last] == points[index] { continue }
            ring.append(index)
        }
        while ring.count > 1, let first = ring.first, let last = ring.last, points[first] == points[last] {
            ring.removeLast()
        }
        return ring
    }

    /// Shoelace area; positive for counter-clockwise rings.
    private static func signedArea(_ ring: [Int], _ points: [SIMD2<Double>]) -> Double {
        guard ring.count >= 3 else { return 0 }
        var sum = 0.0
        var previous = points[ring[ring.count - 1]]
        for index in ring {
            let current = points[index]
            sum += previous.x * current.y - current.x * previous.y
            previous = current
        }
        return sum / 2
    }

    // MARK: - Hole bridging

    /// Splices `hole` (clockwise) into `ring` (counter-clockwise) through a mutually
    /// visible vertex pair. Returns `false` when no bridge can be found (e.g. the hole
    /// is not inside the ring).
    private static func bridge(_ hole: [Int], into ring: inout [Int], _ points: [SIMD2<Double>]) -> Bool {
        // M: the hole vertex with the largest x.
        var holeStart = 0
        for position in hole.indices where points[hole[position]].x > points[hole[holeStart]].x {
            holeStart = position
        }
        let m = points[hole[holeStart]]

        // Closest ring edge hit by the ray from M towards +x.
        let count = ring.count
        var bestX = Double.infinity
        var hitEdge: Int?
        for position in 0..<count {
            let a = points[ring[position]]
            let b = points[ring[(position + 1) % count]]
            guard a.y != b.y else { continue }
            let straddles = (a.y <= m.y && m.y <= b.y) || (b.y <= m.y && m.y <= a.y)
            guard straddles else { continue }
            let x = a.x + (m.y - a.y) * (b.x - a.x) / (b.y - a.y)
            if x >= m.x, x < bestX {
                bestX = x
                hitEdge = position
            }
        }
        guard let edge = hitEdge else { return false }

        let edgeStart = edge
        let edgeEnd = (edge + 1) % count
        let a = points[ring[edgeStart]]
        let b = points[ring[edgeEnd]]
        let hit = SIMD2<Double>(bestX, m.y)

        var chosen: Int
        if hit == a {
            chosen = edgeStart
        } else if hit == b {
            chosen = edgeEnd
        } else {
            // P: the edge endpoint with the larger x (closer to the ray on a tie).
            if a.x != b.x {
                chosen = a.x > b.x ? edgeStart : edgeEnd
            } else {
                chosen = abs(a.y - m.y) <= abs(b.y - m.y) ? edgeStart : edgeEnd
            }
            // If ring vertices lie inside triangle (M, hit, P), P is not visible from M;
            // the visible one is the vertex with the smallest angle to the ray.
            let p = points[ring[chosen]]
            var t1 = hit
            var t2 = p
            let orientation = cross(m, t1, t2)
            if orientation < 0 { swap(&t1, &t2) }
            if orientation != 0 {
                var bestSlope = Double.infinity
                var bestDistance = Double.infinity
                var candidate: Int?
                for position in 0..<count where position != chosen {
                    let v = points[ring[position]]
                    guard v != p, v.x >= m.x,
                          pointInTriangle(v, m, t1, t2),
                          locallyInside(ring, position, m, points)
                    else { continue }
                    let dx = v.x - m.x
                    let dy = abs(v.y - m.y)
                    let slope = dx > 0 ? dy / dx : (dy == 0 ? 0 : .infinity)
                    let distance = dx * dx + dy * dy
                    if slope < bestSlope || (slope == bestSlope && distance < bestDistance) {
                        bestSlope = slope
                        bestDistance = distance
                        candidate = position
                    }
                }
                if let candidate { chosen = candidate }
            }
        }

        // Bridged rings contain the same point twice; attach to the copy whose
        // interior angle actually contains the bridge direction.
        if !locallyInside(ring, chosen, m, points) {
            let target = points[ring[chosen]]
            if let alternative = ring.indices.first(where: {
                points[ring[$0]] == target && locallyInside(ring, $0, m, points)
            }) {
                chosen = alternative
            }
        }

        // ring: … P, M, h1, …, hk, M, P, …
        let rotatedHole = Array(hole[holeStart...]) + Array(hole[..<holeStart])
        let insertion = rotatedHole + [hole[holeStart], ring[chosen]]
        ring.insert(contentsOf: insertion, at: chosen + 1)
        return true
    }

    /// Whether the direction from ring vertex `position` towards `target` starts
    /// inside the polygon (ring is counter-clockwise).
    private static func locallyInside(_ ring: [Int], _ position: Int, _ target: SIMD2<Double>, _ points: [SIMD2<Double>]) -> Bool {
        let count = ring.count
        let previous = points[ring[(position + count - 1) % count]]
        let vertex = points[ring[position]]
        let next = points[ring[(position + 1) % count]]
        if cross(previous, vertex, next) >= 0 {
            // Convex (or straight) corner: target must lie in the wedge next → previous.
            return cross(vertex, next, target) >= 0 && cross(vertex, target, previous) >= 0
        }
        // Reflex corner: inside unless target lies in the exterior wedge previous → next.
        return cross(vertex, previous, target) <= 0 || cross(vertex, target, next) <= 0
    }

    // MARK: - Ear clipping

    private static func earClip(_ ring: [Int], _ points: [SIMD2<Double>], iterationsPerVertex: Int) -> [Int]? {
        let count = ring.count
        guard count >= 3 else { return nil }
        // `count` is bounded by `maximumVertexCount` plus two per hole bridge.
        let (iterationLimit, limitOverflow) = count.multipliedReportingOverflow(by: Swift.max(iterationsPerVertex, 0))
        let maximumIterations = limitOverflow ? Int.max : iterationLimit
        let position = ring.map { points[$0] }
        var previous = (0..<count).map { ($0 + count - 1) % count }
        var next = (0..<count).map { ($0 + 1) % count }
        var removed = [Bool](repeating: false, count: count)
        // Only reflex (or straight) vertices can lie inside an ear. Clipping only ever
        // makes the remaining corners more convex, so this list only shrinks.
        var candidates = (0..<count).filter { cross(position[previous[$0]], position[$0], position[next[$0]]) <= 0 }
        let totalArea = abs(signedArea(ring, points))
        let areaTolerance = Swift.max(totalArea * 1e-9, Double.leastNormalMagnitude)

        func isEar(_ a: Int, _ b: Int, _ c: Int) -> Bool {
            let pa = position[a]
            let pb = position[b]
            let pc = position[c]
            guard cross(pa, pb, pc) > 0 else { return false }
            for k in candidates where !removed[k] && k != a && k != b && k != c {
                let pk = position[k]
                // Copies of the ear's own corners (bridge duplicates) do not block it.
                if pk == pa || pk == pb || pk == pc { continue }
                guard cross(position[previous[k]], pk, position[next[k]]) <= 0 else { continue }
                if pointInTriangle(pk, pa, pb, pc) { return false }
            }
            return true
        }

        var triangles: [Int] = []
        triangles.reserveCapacity((count - 2) * 3)
        var remaining = count
        var current = 0
        var stop = 0
        var clipped = 0
        var iterations = 0

        while remaining > 3 {
            iterations += 1
            guard iterations <= maximumIterations else { return nil }
            let a = previous[current]
            let c = next[current]
            if isEar(a, current, c) {
                triangles.append(ring[a])
                triangles.append(ring[current])
                triangles.append(ring[c])
                next[a] = c
                previous[c] = a
                removed[current] = true
                remaining -= 1
                clipped += 1
                if clipped % 64 == 0 {
                    candidates.removeAll { removed[$0] || cross(position[previous[$0]], position[$0], position[next[$0]]) > 0 }
                }
                current = c
                stop = c
                continue
            }
            current = c
            if current == stop {
                // A full pass without an ear. A remainder without area (collinear
                // leftovers) is harmless; anything else means invalid input.
                var area = 0.0
                var node = current
                repeat {
                    let from = position[node]
                    let to = position[next[node]]
                    area += from.x * to.y - to.x * from.y
                    node = next[node]
                } while node != current
                return abs(area / 2) <= areaTolerance ? triangles : nil
            }
        }

        let a = previous[current]
        let c = next[current]
        let lastArea = cross(position[a], position[current], position[c])
        guard lastArea >= 0 || abs(lastArea) <= areaTolerance else { return nil }
        triangles.append(ring[a])
        triangles.append(ring[current])
        triangles.append(ring[c])
        return triangles
    }

    // MARK: - Predicates

    /// z-component of `(a - origin) × (b - origin)`; positive when `b` lies to the
    /// left of the directed line origin → a.
    private static func cross(_ origin: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        (a.x - origin.x) * (b.y - origin.y) - (a.y - origin.y) * (b.x - origin.x)
    }

    /// Inclusive test for a counter-clockwise triangle (a, b, c).
    private static func pointInTriangle(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Bool {
        cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0
    }
}
