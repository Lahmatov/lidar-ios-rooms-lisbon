import Foundation
import simd

// Pure geometry transforms on `Mesh`. Every function returns a new mesh and never traps
// on malformed input: triangles with out-of-range indices are skipped (or written as
// zero), so a mesh that has not been `validate()`d cannot crash the app.

extension Mesh {
    /// Applies `transform` to every vertex position.
    ///
    /// Normals are dropped because an arbitrary transform does not tell us how to
    /// transform them; call `withComputedVertexNormals()` afterwards if needed.
    public func transformed(_ transform: (SIMD3<Float>) -> SIMD3<Float>) -> Mesh {
        Mesh(positions: positions.map(transform), indices: indices)
    }

    /// Uniform scale around the origin. Normals are kept (a uniform scale does not
    /// change directions); a negative factor flips them, like a point reflection.
    public func scaled(by factor: Float) -> Mesh {
        var result = self
        result.positions = positions.map { $0 * factor }
        if factor < 0 {
            result.normals = normals.map { -$0 }
        }
        return result
    }

    /// Moves every vertex by `offset`. Normals are unchanged.
    public func translated(by offset: SIMD3<Float>) -> Mesh {
        var result = self
        result.positions = positions.map { $0 + offset }
        return result
    }

    /// Rotates from the app's +Y-up convention to the +Z-up convention of slicers:
    /// `(x, y, z) → (x, -z, y)`, i.e. +90° about the X axis.
    ///
    /// This is a proper rotation (determinant +1), so triangle winding and therefore
    /// the outward orientation are preserved. Normals are rotated the same way.
    public func convertedYUpToZUp() -> Mesh {
        var result = self
        result.positions = positions.map(Self.rotateYUpToZUp)
        result.normals = normals.map(Self.rotateYUpToZUp)
        return result
    }

    /// Concatenates two meshes; `other`'s indices are offset by `vertexCount`.
    ///
    /// Normals are kept only when both meshes have a complete normal set (an empty
    /// mesh counts as complete), otherwise the result has none.
    public func merged(with other: Mesh) -> Mesh {
        let offset = UInt32(clamping: positions.count)
        let keepNormals = normals.count == positions.count && other.normals.count == other.positions.count
        var mergedIndices = indices
        mergedIndices.reserveCapacity(indices.count + other.indices.count)
        // `&+` never traps; > 4 billion vertices is not a realistic input.
        mergedIndices.append(contentsOf: other.indices.map { $0 &+ offset })
        return Mesh(
            positions: positions + other.positions,
            normals: keepNormals ? normals + other.normals : [],
            indices: mergedIndices
        )
    }

    /// Removes triangles that repeat a vertex index, reference a missing vertex, are
    /// non-finite, or whose area is `<= minimumArea` (same units as the positions,
    /// squared). Vertices are kept; see `removingUnreferencedVertices()`.
    public func removingDegenerateTriangles(minimumArea: Float = 0) -> Mesh {
        var kept: [UInt32] = []
        kept.reserveCapacity(indices.count)
        for triangle in 0..<triangleCount {
            guard let corners = checkedTriangleIndices(at: triangle) else { continue }
            let (a, b, c) = corners
            guard a != b, b != c, a != c else { continue }
            let doubleArea = simd_length(simd_cross(positions[b] - positions[a], positions[c] - positions[a]))
            // NaN compares false, so non-finite triangles are dropped as well.
            guard doubleArea * 0.5 > minimumArea else { continue }
            kept.append(UInt32(clamping: a))
            kept.append(UInt32(clamping: b))
            kept.append(UInt32(clamping: c))
        }
        var result = self
        result.indices = kept
        return result
    }

    /// Drops vertices (and their normals) that no triangle references and renumbers
    /// the indices in first-use order. Triangles with out-of-range indices are dropped.
    public func removingUnreferencedVertices() -> Mesh {
        let keepNormals = !normals.isEmpty && normals.count == positions.count
        var remap = [Int](repeating: -1, count: positions.count)
        var newPositions: [SIMD3<Float>] = []
        var newNormals: [SIMD3<Float>] = []
        var newIndices: [UInt32] = []
        newIndices.reserveCapacity(indices.count)

        func mapped(_ vertex: Int) -> UInt32 {
            if remap[vertex] < 0 {
                remap[vertex] = newPositions.count
                newPositions.append(positions[vertex])
                if keepNormals { newNormals.append(normals[vertex]) }
            }
            return UInt32(clamping: remap[vertex])
        }

        for triangle in 0..<triangleCount {
            guard let corners = checkedTriangleIndices(at: triangle) else { continue }
            newIndices.append(mapped(corners.0))
            newIndices.append(mapped(corners.1))
            newIndices.append(mapped(corners.2))
        }
        return Mesh(positions: newPositions, normals: newNormals, indices: newIndices)
    }

    /// Smooth per-vertex normals: the area-weighted sum of the adjacent face normals,
    /// normalised. Vertices without a non-degenerate adjacent face get `.zero`.
    /// Used by the 3D viewer, which needs normals for lighting.
    public func withComputedVertexNormals() -> Mesh {
        var accumulated = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for triangle in 0..<triangleCount {
            guard let corners = checkedTriangleIndices(at: triangle) else { continue }
            let (a, b, c) = corners
            // |cross| == 2 * area, so summing raw cross products weights by area.
            let weighted = simd_cross(positions[b] - positions[a], positions[c] - positions[a])
            guard weighted.x.isFinite, weighted.y.isFinite, weighted.z.isFinite else { continue }
            accumulated[a] += weighted
            accumulated[b] += weighted
            accumulated[c] += weighted
        }
        var result = self
        result.normals = accumulated.map(Self.unitOrZero)
        return result
    }

    /// Unit normal of triangle `index` following the CCW winding (right-hand rule),
    /// or `.zero` for a degenerate triangle or an invalid index.
    public func faceNormal(at index: Int) -> SIMD3<Float> {
        guard let corners = checkedTriangleIndices(at: index) else { return .zero }
        let (a, b, c) = corners
        return Self.unitOrZero(simd_cross(positions[b] - positions[a], positions[c] - positions[a]))
    }

    // MARK: - Internal helpers

    /// Vertex indices of triangle `index` as `Int`s, or `nil` when the triangle or any
    /// of its indices is out of range.
    func checkedTriangleIndices(at index: Int) -> (Int, Int, Int)? {
        guard index >= 0, index < triangleCount else { return nil }
        let base = index * 3
        let a = Int(indices[base])
        let b = Int(indices[base + 1])
        let c = Int(indices[base + 2])
        let count = positions.count
        guard a < count, b < count, c < count else { return nil }
        return (a, b, c)
    }

    /// `vector` normalised, or `.zero` when its length is zero or not finite.
    static func unitOrZero(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        let length = simd_length(vector)
        guard length > 0, length.isFinite else { return .zero }
        return vector / length
    }

    private static func rotateYUpToZUp(_ vector: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3<Float>(vector.x, -vector.z, vector.y)
    }
}
