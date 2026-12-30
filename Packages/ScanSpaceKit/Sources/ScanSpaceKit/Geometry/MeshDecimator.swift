import Foundation
import simd

/// Reduces a mesh to a triangle budget by vertex clustering (ModelIO has no public
/// decimation API).
///
/// A uniform grid is laid over the bounding box; all vertices in one cell merge into
/// their average, triangles that collapse (two corners in one cell) or repeat another
/// triangle with the same winding are dropped. The cell size is searched geometrically
/// (a bounded number of linear passes) until the result fits the budget, aiming for a
/// result not far below it. Fast and robust, but it ignores features and UV seams, so
/// the result has no normals and is meant for a single-colour preview model.
///
/// Guarantees: the result passes `Mesh.validate()` (or is empty), has at most
/// `maxTriangles` triangles, keeps the winding of surviving triangles, moves the
/// bounding box by less than one cell, and is deterministic.
public enum MeshDecimator {
    /// Cells per axis at most; three axes then fit in one 63-bit integer key.
    static let maxCellsPerAxis = 1 << 21
    /// Steps that coarsen the grid until the result fits.
    static let maxCoarseningSteps = 40
    /// Steps that refine a result that is far below the budget.
    static let maxRefiningSteps = 8
    /// A result with at least this share of the budget is accepted as it is.
    static let goodEnoughShare = 0.6

    /// `mesh` reduced to at most `maxTriangles` triangles.
    ///
    /// A mesh at or below the budget is returned unchanged (including its normals).
    /// Otherwise the result has no normals. Triangles with out-of-range indices or
    /// non-finite corners are dropped first. A budget of zero or less gives an empty
    /// mesh, and so does a budget too small for the shape after maximal coarsening.
    public static func decimate(_ mesh: Mesh, maxTriangles: Int) -> Mesh {
        decimateReportingCellSize(mesh, maxTriangles: maxTriangles).mesh
    }

    /// `decimate` plus the largest cell edge used (`nil` when no clustering happened),
    /// the bound for how far the bounding box can move. Test seam.
    static func decimateReportingCellSize(_ mesh: Mesh, maxTriangles: Int) -> (mesh: Mesh, cellSize: Double?) {
        guard mesh.triangleCount > maxTriangles else { return (mesh, nil) }
        guard maxTriangles > 0 else { return (.empty, nil) }

        let clean = sanitized(mesh)
        guard clean.triangleCount > maxTriangles else { return (clean, nil) }
        guard let grid = Grid(mesh: clean) else { return (.empty, nil) }

        var cell = initialCellSize(for: clean, grid: grid, maxTriangles: maxTriangles)
        var fitting: Pass?
        var overBudgetCell: Double?
        for _ in 0..<maxCoarseningSteps {
            let pass = cluster(clean, grid: grid, cellSize: cell)
            if pass.mesh.triangleCount <= maxTriangles {
                fitting = pass
                break
            }
            overBudgetCell = cell
            let ratio = Double(pass.mesh.triangleCount) / Double(maxTriangles)
            // Triangle count scales roughly with 1 / cell² on a surface.
            cell *= Swift.max(1.2, ratio.squareRoot() * 1.05)
        }
        guard var best = fitting else {
            // Still over budget: one cell holding everything collapses every triangle.
            let pass = cluster(clean, grid: grid, cellSize: grid.largestExtent * 2 + 1)
            return (pass.mesh, pass.effectiveCellSize)
        }
        best = refine(best, mesh: clean, grid: grid, overBudgetCell: overBudgetCell, maxTriangles: maxTriangles)
        return (best.mesh, best.effectiveCellSize)
    }

    // MARK: - Search

    private struct Pass {
        var mesh: Mesh
        var cellSize: Double
        var effectiveCellSize: Double
    }

    /// Bisects (on a log scale) between a cell that was over budget and the fitting one
    /// while the fitting result is far below the budget. Keeps the best fitting pass.
    private static func refine(
        _ fitting: Pass,
        mesh: Mesh,
        grid: Grid,
        overBudgetCell: Double?,
        maxTriangles: Int
    ) -> Pass {
        let goodEnough = Int(Double(maxTriangles) * goodEnoughShare)
        var best = fitting
        var coarse = fitting.cellSize
        var fine = overBudgetCell
        for _ in 0..<maxRefiningSteps {
            guard best.mesh.triangleCount < goodEnough else { break }
            let candidate: Double
            if let fine {
                candidate = (fine * coarse).squareRoot()
            } else {
                let ratio = Double(maxTriangles) / Double(Swift.max(best.mesh.triangleCount, 1))
                candidate = coarse / Swift.max(1.2, ratio.squareRoot() * 0.95)
            }
            guard candidate.isFinite, candidate > 0, candidate < coarse else { break }
            let pass = cluster(mesh, grid: grid, cellSize: candidate)
            if pass.mesh.triangleCount <= maxTriangles {
                coarse = candidate
                if pass.mesh.triangleCount > best.mesh.triangleCount { best = pass }
            } else {
                fine = candidate
            }
        }
        return best
    }

    /// Cell edge that gives about `maxTriangles` triangles on a surface: occupied cells
    /// ≈ area / cell², triangles ≈ 2 × vertices.
    private static func initialCellSize(for mesh: Mesh, grid: Grid, maxTriangles: Int) -> Double {
        var area = 0.0
        for triangle in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(at: triangle)
            let doubleArea = simd_length(simd_cross(SIMD3<Double>(b - a), SIMD3<Double>(c - a)))
            if doubleArea.isFinite { area += doubleArea * 0.5 }
        }
        let budget = Double(maxTriangles)
        let fromArea = (2 * area / budget).squareRoot()
        if fromArea.isFinite, fromArea > 0 { return fromArea }
        let fromDiagonal = grid.diagonal / budget.squareRoot()
        if fromDiagonal.isFinite, fromDiagonal > 0 { return fromDiagonal }
        return 1
    }

    // MARK: - Clustering

    /// Bounding box of a sanitised mesh, in Double.
    private struct Grid {
        var origin: SIMD3<Double>
        var extent: SIMD3<Double>

        init?(mesh: Mesh) {
            guard let bounds = mesh.boundingBox else { return nil }
            origin = SIMD3<Double>(bounds.min)
            extent = SIMD3<Double>(bounds.max) - origin
            guard extent.x.isFinite, extent.y.isFinite, extent.z.isFinite else { return nil }
        }

        var largestExtent: Double { Swift.max(extent.x, Swift.max(extent.y, extent.z)) }
        var diagonal: Double { simd_length(extent) }
    }

    private struct Axis {
        var count: Int
        var cell: Double

        /// Cells along an axis of length `extent` for edge `cell`, at most `maxCellsPerAxis`;
        /// a clamped axis gets a larger effective cell.
        init(extent: Double, cell: Double) {
            let raw = (extent / cell).rounded(.up)
            if !raw.isFinite || raw > Double(MeshDecimator.maxCellsPerAxis) {
                count = MeshDecimator.maxCellsPerAxis
                self.cell = extent / Double(MeshDecimator.maxCellsPerAxis)
            } else {
                count = Swift.max(1, Int(raw))
                self.cell = cell
            }
        }

        func index(_ offset: Double) -> Int {
            let raw = (offset / cell).rounded(.down)
            // NaN fails both comparisons and ends up in cell 0.
            guard raw > 0 else { return 0 }
            guard raw < Double(count - 1) else { return count - 1 }
            return Int(raw)
        }
    }

    private struct TriangleKey: Hashable {
        var a: UInt32
        var b: UInt32
        var c: UInt32

        /// Rotated so the smallest index comes first; the winding is kept, so a triangle
        /// and its flipped twin stay distinct.
        init(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
            if a < b, a < c {
                (self.a, self.b, self.c) = (a, b, c)
            } else if b < c {
                (self.a, self.b, self.c) = (b, c, a)
            } else {
                (self.a, self.b, self.c) = (c, a, b)
            }
        }
    }

    /// One linear clustering pass with cell edge `cellSize`.
    private static func cluster(_ mesh: Mesh, grid: Grid, cellSize: Double) -> Pass {
        let x = Axis(extent: grid.extent.x, cell: cellSize)
        let y = Axis(extent: grid.extent.y, cell: cellSize)
        let z = Axis(extent: grid.extent.z, cell: cellSize)

        var clusterOfCell: [Int: Int] = [:]
        clusterOfCell.reserveCapacity(Swift.min(mesh.positions.count, 1 << 20))
        var sums: [SIMD3<Double>] = []
        var counts: [Int] = []
        var vertexCluster: [UInt32] = []
        vertexCluster.reserveCapacity(mesh.positions.count)

        for position in mesh.positions {
            let offset = SIMD3<Double>(position) - grid.origin
            // < 2^21 each, so the key stays below 2^63.
            let key = x.index(offset.x) + x.count * (y.index(offset.y) + y.count * z.index(offset.z))
            let clusterIndex: Int
            if let existing = clusterOfCell[key] {
                clusterIndex = existing
                sums[existing] += SIMD3<Double>(position)
                counts[existing] += 1
            } else {
                clusterIndex = sums.count
                clusterOfCell[key] = clusterIndex
                sums.append(SIMD3<Double>(position))
                counts.append(1)
            }
            vertexCluster.append(UInt32(truncatingIfNeeded: clusterIndex))
        }

        let positions = zip(sums, counts).map { sum, count in
            SIMD3<Float>(sum / Double(count))
        }

        var seen = Set<TriangleKey>()
        var indices: [UInt32] = []
        for triangle in 0..<mesh.triangleCount {
            let base = triangle * 3
            let a = vertexCluster[Int(mesh.indices[base])]
            let b = vertexCluster[Int(mesh.indices[base + 1])]
            let c = vertexCluster[Int(mesh.indices[base + 2])]
            guard a != b, b != c, a != c else { continue }
            guard seen.insert(TriangleKey(a, b, c)).inserted else { continue }
            indices.append(a)
            indices.append(b)
            indices.append(c)
        }

        let result = Mesh(positions: positions, indices: indices).removingUnreferencedVertices()
        let effective = Swift.max(x.cell, Swift.max(y.cell, z.cell))
        return Pass(mesh: result, cellSize: cellSize, effectiveCellSize: effective)
    }

    /// Triangles with valid, distinct indices and finite corners; unreferenced vertices
    /// and normals removed.
    private static func sanitized(_ mesh: Mesh) -> Mesh {
        var kept: [UInt32] = []
        kept.reserveCapacity(mesh.indices.count)
        for triangle in 0..<mesh.triangleCount {
            guard let corners = mesh.checkedTriangleIndices(at: triangle) else { continue }
            let (a, b, c) = corners
            guard a != b, b != c, a != c else { continue }
            let points = [mesh.positions[a], mesh.positions[b], mesh.positions[c]]
            guard points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else { continue }
            kept.append(UInt32(truncatingIfNeeded: a))
            kept.append(UInt32(truncatingIfNeeded: b))
            kept.append(UInt32(truncatingIfNeeded: c))
        }
        return Mesh(positions: mesh.positions, indices: kept).removingUnreferencedVertices()
    }
}
