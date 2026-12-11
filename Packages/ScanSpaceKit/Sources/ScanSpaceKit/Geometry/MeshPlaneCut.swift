import Foundation
import simd

/// Result of `Mesh.cutBelow(planeY:epsilon:)`.
public struct PlaneCutResult: Equatable, Sendable {
    /// The geometry above the plane, including the cap. Has no normals.
    public var mesh: Mesh
    /// How many cut outlines were capped and how many stayed open.
    public var flatBase: FlatBaseResult

    public init(mesh: Mesh, flatBase: FlatBaseResult) {
        self.mesh = mesh
        self.flatBase = flatBase
    }
}

extension Mesh {
    /// Cut points closer than this (metres, in x/z) are treated as the same point when
    /// the cut outline is assembled. Bridges duplicated vertices along UV seams, which
    /// are common in Object Capture models.
    static let planeCutWeldTolerance: Float = 1e-5

    /// Above this many closed cut outlines the cap is skipped (every outline counts as
    /// open): nesting is O(loops² × points), which a noisy scan could make run for
    /// minutes on a phone.
    static let planeCutMaximumLoops = 2_000

    /// Above this many points over all closed cut outlines the cap is skipped, like
    /// `planeCutMaximumLoops`.
    static let planeCutMaximumLoopPoints = 200_000

    /// Relative inward offset of the nesting probe point (fraction of the edge length).
    static let planeCutProbeOffset: Double = 1e-3

    /// Removes everything below the horizontal plane `y == planeY` and closes the
    /// opening with a flat cap facing down (-Y), giving the print a flat base.
    ///
    /// - Triangles crossing the plane are clipped with their winding preserved.
    ///   Intersection points are created once per mesh edge, so neighbouring triangles
    ///   share them and a watertight input stays watertight.
    /// - Vertices within `epsilon` of the plane are snapped onto it.
    /// - Each closed cut outline is capped; outlines nested inside others become holes
    ///   (e.g. the inside of a mug wall). Outlines that do not close (the scan has a
    ///   hole there) or cannot be triangulated are counted as open.
    /// - Normals are dropped; recompute them with `withComputedVertexNormals()`.
    /// - Very noisy cuts (more than 2 000 closed outlines or 200 000 outline points)
    ///   are not capped; all their outlines are counted as open.
    ///
    /// Edge cases: a plane at or below the lowest vertex (or a non-finite plane)
    /// returns `self` unchanged; a plane at or above the highest vertex returns an
    /// empty mesh. Both report `FlatBaseResult(cappedLoops: 0, openLoops: 0)`.
    public func cutBelow(planeY: Float, epsilon: Float = 1e-6) -> PlaneCutResult {
        cutBelow(
            planeY: planeY,
            epsilon: epsilon,
            maximumLoops: Self.planeCutMaximumLoops,
            maximumLoopPoints: Self.planeCutMaximumLoopPoints
        )
    }

    /// `cutBelow(planeY:epsilon:)` with explicit cap limits (test seam).
    func cutBelow(planeY: Float, epsilon: Float = 1e-6, maximumLoops: Int, maximumLoopPoints: Int) -> PlaneCutResult {
        let nothingCut = FlatBaseResult(cappedLoops: 0, openLoops: 0)
        guard !isEmpty, let bounds = boundingBox, planeY.isFinite, planeY > bounds.min.y else {
            return PlaneCutResult(mesh: self, flatBase: nothingCut)
        }
        guard planeY < bounds.max.y else {
            return PlaneCutResult(mesh: .empty, flatBase: nothingCut)
        }
        let tolerance = epsilon.isFinite ? Swift.max(epsilon, 0) : 0
        var cutter = MeshPlaneCutter(
            source: self,
            planeY: planeY,
            epsilon: tolerance,
            maximumLoops: maximumLoops,
            maximumLoopPoints: maximumLoopPoints
        )
        return cutter.run()
    }
}

// MARK: - Implementation

/// Undirected (sorted) or directed vertex pair, depending on use.
private struct VertexPair: Hashable {
    var first: UInt32
    var second: UInt32
}

/// Quantised x/z position used to weld cut points.
private struct WeldKey: Hashable {
    var x: Int64
    var z: Int64

    init?(_ position: SIMD3<Float>, tolerance: Float) {
        let qx = (position.x / tolerance).rounded()
        let qz = (position.z / tolerance).rounded()
        // Int64(_:) traps on non-finite or out-of-range values.
        guard qx.isFinite, qz.isFinite, abs(qx) < 1e15, abs(qz) < 1e15 else { return nil }
        x = Int64(qx)
        z = Int64(qz)
    }
}

private struct MeshPlaneCutter {
    private enum Side: Equatable {
        case above, on, below
    }

    private let source: Mesh
    private let planeY: Float
    private let sides: [Side]
    private let maximumLoops: Int
    private let maximumLoopPoints: Int

    private var positions: [SIMD3<Float>] = []
    /// Parallel to `positions`: the vertex lies exactly on the plane.
    private var onPlane: [Bool] = []
    private var indices: [UInt32] = []
    /// Source vertex → output vertex, -1 while unused (vertices below are never used).
    private var remap: [Int]
    /// Undirected source edge → intersection vertex.
    private var edgeVertices: [VertexPair: UInt32] = [:]

    init(source: Mesh, planeY: Float, epsilon: Float, maximumLoops: Int, maximumLoopPoints: Int) {
        self.source = source
        self.planeY = planeY
        self.maximumLoops = maximumLoops
        self.maximumLoopPoints = maximumLoopPoints
        sides = source.positions.map { (position: SIMD3<Float>) -> Side in
            let distance = position.y - planeY
            if abs(distance) <= epsilon { return .on }
            return distance > 0 ? .above : .below
        }
        remap = Array(repeating: -1, count: source.positions.count)
    }

    mutating func run() -> PlaneCutResult {
        positions.reserveCapacity(source.positions.count)
        indices.reserveCapacity(source.indices.count)
        for triangle in 0..<source.triangleCount {
            guard let corners = source.checkedTriangleIndices(at: triangle) else { continue }
            clip(corners)
        }
        let cap = buildCap()
        indices.append(contentsOf: cap.indices)
        return PlaneCutResult(
            mesh: Mesh(positions: positions, indices: indices),
            flatBase: FlatBaseResult(cappedLoops: cap.capped, openLoops: cap.open)
        )
    }

    // MARK: Clipping

    private mutating func clip(_ corners: (Int, Int, Int)) {
        let vertices = [corners.0, corners.1, corners.2]
        let vertexSides = vertices.map { sides[$0] }
        let belowCount = vertexSides.reduce(0) { $0 + ($1 == .below ? 1 : 0) }

        switch belowCount {
        case 0:
            // A triangle lying in the plane is replaced by the cap.
            if vertexSides.allSatisfy({ $0 == .on }) { return }
            let a = output(vertices[0])
            let b = output(vertices[1])
            let c = output(vertices[2])
            emit(a, b, c)
        case 1:
            // (below, k1, k2) → quad (p1, k1, k2, p2), same winding.
            guard let r = vertexSides.firstIndex(of: .below) else { return }
            let below = vertices[r]
            let k1 = vertices[(r + 1) % 3]
            let k2 = vertices[(r + 2) % 3]
            let o1 = output(k1)
            let o2 = output(k2)
            let p1 = sides[k1] == .on ? o1 : intersection(k1, below)
            let p2 = sides[k2] == .on ? o2 : intersection(k2, below)
            emit(p1, o1, o2)
            emit(p1, o2, p2)
        case 2:
            // (kept, b1, b2) → triangle (kept, p1, p2), same winding.
            guard let r = vertexSides.firstIndex(where: { $0 != .below }) else { return }
            let kept = vertices[r]
            // A triangle that only touches the plane in one point contributes nothing.
            guard sides[kept] == .above else { return }
            let b1 = vertices[(r + 1) % 3]
            let b2 = vertices[(r + 2) % 3]
            let top = output(kept)
            let p1 = intersection(kept, b1)
            let p2 = intersection(kept, b2)
            emit(top, p1, p2)
        default:
            return
        }
    }

    /// Appends a triangle unless it repeats a vertex.
    private mutating func emit(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        guard a != b, b != c, a != c else { return }
        indices.append(a)
        indices.append(b)
        indices.append(c)
    }

    /// Output index for a kept source vertex (created on first use, snapped if on).
    private mutating func output(_ vertex: Int) -> UInt32 {
        if remap[vertex] >= 0 { return UInt32(clamping: remap[vertex]) }
        var position = source.positions[vertex]
        let isOn = sides[vertex] == .on
        if isOn { position.y = planeY }
        let index = positions.count
        positions.append(position)
        onPlane.append(isOn)
        remap[vertex] = index
        return UInt32(clamping: index)
    }

    /// The point where the edge between an above and a below vertex meets the plane,
    /// created once per undirected edge.
    private mutating func intersection(_ u: Int, _ w: Int) -> UInt32 {
        let key = VertexPair(first: UInt32(clamping: Swift.min(u, w)), second: UInt32(clamping: Swift.max(u, w)))
        if let existing = edgeVertices[key] { return existing }
        // Always interpolate from the upper to the lower vertex: duplicated vertices
        // (UV seams) then give bit-identical points that weld reliably.
        let (upper, lower) = sides[u] == .above ? (u, w) : (w, u)
        let a = source.positions[upper]
        let b = source.positions[lower]
        let denominator = b.y - a.y
        let t: Float = denominator != 0 ? Swift.min(Swift.max((planeY - a.y) / denominator, 0), 1) : 0
        var point = a + (b - a) * t
        point.y = planeY
        let index = UInt32(clamping: positions.count)
        positions.append(point)
        onPlane.append(true)
        edgeVertices[key] = index
        return index
    }

    // MARK: Cap

    private struct Cap {
        var indices: [UInt32] = []
        var capped = 0
        var open = 0
    }

    private func buildCap() -> Cap {
        var cap = Cap()

        // 1. Weld on-plane vertices by quantised x/z. Iterating in index order keeps
        //    the representative choice deterministic.
        var representative = [UInt32](repeating: 0, count: positions.count)
        var weld: [WeldKey: UInt32] = [:]
        for index in positions.indices where onPlane[index] {
            let own = UInt32(clamping: index)
            guard let key = WeldKey(positions[index], tolerance: Mesh.planeCutWeldTolerance) else {
                representative[index] = own
                continue
            }
            if let existing = weld[key] {
                representative[index] = existing
            } else {
                weld[key] = own
                representative[index] = own
            }
        }

        // 2. The opening's outline = on-plane edges of the kept triangles that have no
        //    opposite twin. Directed by the source winding, so the cap (which needs the
        //    reverse orientation) faces down.
        var edgeCounts: [VertexPair: Int] = [:]
        var base = 0
        while base + 2 < indices.count {
            for k in 0..<3 {
                let u = Int(indices[base + k])
                let w = Int(indices[base + (k + 1) % 3])
                guard onPlane[u], onPlane[w] else { continue }
                let ru = representative[u]
                let rw = representative[w]
                guard ru != rw else { continue }
                edgeCounts[VertexPair(first: ru, second: rw), default: 0] += 1
            }
            base += 3
        }
        var segments: [VertexPair] = edgeCounts.compactMap { element -> VertexPair? in
            let edge = element.key
            let reverse = edgeCounts[VertexPair(first: edge.second, second: edge.first)] ?? 0
            return element.value > reverse ? edge : nil
        }
        segments.sort { ($0.first, $0.second) < ($1.first, $1.second) }
        guard !segments.isEmpty else { return cap }

        // 3. Chain segments into loops. Chains that start at a vertex with fewer
        //    incoming than outgoing segments are open; trace those first so an open
        //    chain is never split in two.
        var outgoing: [UInt32: [Int]] = [:]
        var incomingCount: [UInt32: Int] = [:]
        for (index, segment) in segments.enumerated() {
            outgoing[segment.first, default: []].append(index)
            incomingCount[segment.second, default: 0] += 1
        }
        var used = [Bool](repeating: false, count: segments.count)
        var loops: [[UInt32]] = []
        for pass in 0..<2 {
            for start in segments.indices where !used[start] {
                let startVertex = segments[start].first
                if pass == 0 && (incomingCount[startVertex] ?? 0) >= (outgoing[startVertex]?.count ?? 0) {
                    continue
                }
                used[start] = true
                var chain = [startVertex]
                var current = segments[start].second
                var closed = false
                while true {
                    if current == startVertex {
                        closed = true
                        break
                    }
                    chain.append(current)
                    guard let nextSegment = outgoing[current]?.first(where: { !used[$0] }) else { break }
                    used[nextSegment] = true
                    current = segments[nextSegment].second
                }
                if closed && chain.count >= 3 {
                    loops.append(chain)
                } else {
                    cap.open += 1
                }
            }
        }
        guard !loops.isEmpty else { return cap }

        // Bail out on very noisy cuts before the quadratic steps below: return the
        // uncapped cut and report every outline as open.
        let loopPointCount = loops.reduce(0) { $0 + $1.count }
        guard loops.count <= maximumLoops, loopPointCount <= maximumLoopPoints else {
            cap.open += loops.count
            return cap
        }

        // 4. Nesting in the x/z plane: loops inside an odd number of other loops are
        //    holes of their innermost container.
        let polygons: [[SIMD2<Float>]] = loops.map { loop in
            loop.map { SIMD2<Float>(positions[Int($0)].x, positions[Int($0)].z) }
        }
        var containers = [[Int]](repeating: [], count: loops.count)
        for i in loops.indices {
            // Not a vertex of the loop: outlines may touch in a vertex (a pinch), and a
            // point on another loop's boundary makes the even-odd test unreliable.
            guard let probe = Self.interiorProbe(of: polygons[i]) else { continue }
            for j in loops.indices where j != i && PolygonTriangulator.contains(probe, in: polygons[j]) {
                containers[i].append(j)
            }
        }
        let depth = containers.map(\.count)
        let parent: [Int?] = containers.map { list in list.max { depth[$0] < depth[$1] } }

        // 5. Triangulate every outer loop together with its direct holes.
        for outer in loops.indices where depth[outer] % 2 == 0 {
            let holes = loops.indices.filter { depth[$0] % 2 == 1 && parent[$0] == outer }
            let combined = loops[outer] + holes.flatMap { loops[$0] }
            guard let triangles = PolygonTriangulator.triangulate(
                outer: polygons[outer],
                holes: holes.map { polygons[$0] }
            ), triangles.count % 3 == 0, triangles.allSatisfy({ $0 >= 0 && $0 < combined.count }) else {
                cap.open += 1 + holes.count
                continue
            }
            var corner = 0
            while corner + 2 < triangles.count {
                let a = combined[triangles[corner]]
                var b = combined[triangles[corner + 1]]
                var c = combined[triangles[corner + 2]]
                // CCW in (x, z) already faces -Y; verify and flip if needed.
                let pa = positions[Int(a)]
                let normal = simd_cross(positions[Int(b)] - pa, positions[Int(c)] - pa)
                if normal.y > 0 { swap(&b, &c) }
                cap.indices.append(a)
                cap.indices.append(b)
                cap.indices.append(c)
                corner += 3
            }
            cap.capped += 1 + holes.count
        }
        return cap
    }

    /// A point just inside `polygon`: the midpoint of its longest edge, moved inwards
    /// by `Mesh.planeCutProbeOffset` × the edge length. Falls back to the first point
    /// for a polygon without area. `nil` for an empty polygon.
    static func interiorProbe(of polygon: [SIMD2<Float>]) -> SIMD2<Float>? {
        let count = polygon.count
        guard count >= 3 else { return polygon.first }
        var doubleArea = 0.0
        var longestSquared = 0.0
        var longestStart = 0
        for k in 0..<count {
            let a = SIMD2<Double>(Double(polygon[k].x), Double(polygon[k].y))
            let b = SIMD2<Double>(Double(polygon[(k + 1) % count].x), Double(polygon[(k + 1) % count].y))
            doubleArea += a.x * b.y - b.x * a.y
            let d = b - a
            let lengthSquared = d.x * d.x + d.y * d.y
            if lengthSquared > longestSquared {
                longestSquared = lengthSquared
                longestStart = k
            }
        }
        guard doubleArea != 0, doubleArea.isFinite, longestSquared > 0, longestSquared.isFinite else {
            return polygon.first
        }
        let start = polygon[longestStart]
        let end = polygon[(longestStart + 1) % count]
        let a = SIMD2<Double>(Double(start.x), Double(start.y))
        let b = SIMD2<Double>(Double(end.x), Double(end.y))
        let d = b - a
        let length = longestSquared.squareRoot()
        // The interior lies to the left of an edge of a counter-clockwise ring.
        let side: Double = doubleArea > 0 ? 1 : -1
        let inward = SIMD2<Double>(-d.y, d.x) * (side / length)
        let probe = (a + b) * 0.5 + inward * (length * Mesh.planeCutProbeOffset)
        return SIMD2<Float>(Float(probe.x), Float(probe.y))
    }
}
