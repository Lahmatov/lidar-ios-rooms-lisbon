import Foundation
import simd

/// A pure-Swift indexed triangle mesh.
///
/// Conventions (shared by every Phase 2 component):
/// - **Units:** metres, like USD / RealityKit / Object Capture. The only exception is
///   `PreparedExport.mesh`, which is already converted to millimetres for slicers.
/// - **Up axis:** +Y (USD convention) everywhere in the app. The export pipeline rotates
///   to +Z up, which is what STL/OBJ slicers (Bambu Studio, PrusaSlicer, Cura) expect.
/// - **Winding:** counter-clockwise triangles when seen from outside (right-hand rule
///   gives the outward face normal).
/// - `indices` is a flat triangle list: `indices.count` is a multiple of 3 and every
///   index is `< positions.count`. `validate()` checks this.
/// - `normals` is either empty or has exactly one entry per position. Geometry edits
///   (e.g. the flat-base cut) may drop normals; STL writes per-face normals computed
///   from the triangle itself, so vertex normals are optional.
///
/// Texture coordinates and materials are intentionally not modelled: STL has none and
/// the OBJ export is geometry-only. The textured model stays available in `model.usdz`.
public struct Mesh: Equatable, Sendable {
    public var positions: [SIMD3<Float>]
    public var normals: [SIMD3<Float>]
    public var indices: [UInt32]

    public init(positions: [SIMD3<Float>], normals: [SIMD3<Float>] = [], indices: [UInt32]) {
        self.positions = positions
        self.normals = normals
        self.indices = indices
    }

    public static let empty = Mesh(positions: [], indices: [])

    /// The app-wide up direction (+Y, USD convention).
    public static let up = SIMD3<Float>(0, 1, 0)

    /// Largest triangle count the app loads (`ModelIOMeshLoader`) or exports
    /// (`MeshExporter`). Object Capture models are far below this; the cap protects a
    /// phone from running out of memory on a huge or corrupted file (export keeps a few
    /// working copies of the mesh plus a 50-bytes-per-triangle STL buffer).
    public static let maxTriangles = 5_000_000

    /// Largest vertex count the app loads or exports; see `maxTriangles`. Also keeps
    /// every vertex index far below `UInt32.max`.
    public static let maxVertices = 5_000_000

    /// Thrown when a mesh exceeds `maxTriangles` or `maxVertices`.
    static let tooLargeError = MeshError.loadFailed("The model is too large to open or export.")

    public var triangleCount: Int { indices.count / 3 }
    public var vertexCount: Int { positions.count }
    public var isEmpty: Bool { indices.isEmpty || positions.isEmpty }

    /// The three corner positions of triangle `index` (`0..<triangleCount`).
    /// Precondition: the mesh is valid (see `validate()`).
    public func triangle(at index: Int) -> (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>) {
        let base = index * 3
        return (
            positions[Int(indices[base])],
            positions[Int(indices[base + 1])],
            positions[Int(indices[base + 2])]
        )
    }

    /// Checks the structural invariants listed in the type documentation.
    /// - Throws: `MeshError.empty` for a mesh without triangles,
    ///   `MeshError.invalidTopology` for any other violation.
    public func validate() throws {
        guard !isEmpty else { throw MeshError.empty }
        guard indices.count % 3 == 0 else {
            throw MeshError.invalidTopology("Index count \(indices.count) is not a multiple of 3.")
        }
        guard normals.isEmpty || normals.count == positions.count else {
            throw MeshError.invalidTopology("Normal count \(normals.count) does not match vertex count \(positions.count).")
        }
        let vertexCount = UInt32(clamping: positions.count)
        if let bad = indices.first(where: { $0 >= vertexCount }) {
            throw MeshError.invalidTopology("Index \(bad) is out of range for \(positions.count) vertices.")
        }
        if positions.contains(where: { !($0.x.isFinite && $0.y.isFinite && $0.z.isFinite) }) {
            throw MeshError.invalidTopology("The mesh contains non-finite vertex positions.")
        }
    }
}

// MARK: - Fixtures

extension Mesh {
    /// A closed, watertight axis-aligned cube: 8 shared vertices, 12 outward-facing
    /// CCW triangles, no normals. Used by tests and by the DEBUG "sample cube" path
    /// so the viewer and export screens work in the Simulator without a USDZ file.
    ///
    /// - Parameters:
    ///   - edge: Edge length in metres (default 5 cm).
    ///   - center: Centre of the cube in metres.
    public static func cube(edge: Float = 0.05, center: SIMD3<Float> = .zero) -> Mesh {
        let h = edge / 2
        // Vertex i has x/y/z at +h when bit 0/1/2 of i is set, else at -h.
        let positions = (0..<8).map { i -> SIMD3<Float> in
            center + SIMD3<Float>(
                i & 1 == 0 ? -h : h,
                i & 2 == 0 ? -h : h,
                i & 4 == 0 ? -h : h
            )
        }
        let indices: [UInt32] = [
            0, 4, 6, 0, 6, 2, // -X
            1, 3, 7, 1, 7, 5, // +X
            0, 1, 5, 0, 5, 4, // -Y (bottom)
            2, 6, 7, 2, 7, 3, // +Y (top)
            0, 2, 3, 0, 3, 1, // -Z
            4, 5, 7, 4, 7, 6, // +Z
        ]
        return Mesh(positions: positions, indices: indices)
    }
}
