import Foundation
import simd
import Testing
@testable import ScanSpaceKit

/// Geometry assertions and mesh fixtures shared by the Geometry/Export/ModelIO tests.
/// Namespaced to avoid clashing with helpers of other test files in this target.
enum MeshTestSupport {
    // MARK: Assertions

    private struct DirectedEdge: Hashable {
        var from: UInt32
        var to: UInt32
    }

    /// Closed 2-manifold check: every directed edge occurs exactly once and has
    /// exactly one opposite twin (which also implies consistent winding).
    static func isWatertight(_ mesh: Mesh) -> Bool {
        guard !mesh.isEmpty, mesh.indices.count % 3 == 0 else { return false }
        var counts: [DirectedEdge: Int] = [:]
        var base = 0
        while base + 2 < mesh.indices.count {
            for k in 0..<3 {
                let edge = DirectedEdge(from: mesh.indices[base + k], to: mesh.indices[base + (k + 1) % 3])
                counts[edge, default: 0] += 1
            }
            base += 3
        }
        return counts.allSatisfy { element in
            element.value == 1 && counts[DirectedEdge(from: element.key.to, to: element.key.from)] == 1
        }
    }

    /// Signed volume via the divergence theorem; positive for a closed mesh with
    /// outward (CCW) winding. Accumulated in Double.
    static func signedVolume(_ mesh: Mesh) -> Double {
        var sum = 0.0
        for triangle in 0..<mesh.triangleCount {
            let (a, b, c) = mesh.triangle(at: triangle)
            let ax = Double(a.x), ay = Double(a.y), az = Double(a.z)
            let bx = Double(b.x), by = Double(b.y), bz = Double(b.z)
            let cx = Double(c.x), cy = Double(c.y), cz = Double(c.z)
            // a · (b × c)
            sum += ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx)
        }
        return sum / 6
    }

    struct ParsedSTL {
        var count: UInt32
        var normals: [SIMD3<Float>]
        var vertices: [SIMD3<Float>]
    }

    /// Independent binary STL reader for round-trip tests. `nil` if the size does
    /// not match `84 + 50 × count`.
    static func parseBinarySTL(_ data: Data) -> ParsedSTL? {
        let bytes = [UInt8](data)
        guard bytes.count >= 84 else { return nil }
        func uint32(at offset: Int) -> UInt32 {
            UInt32(bytes[offset])
                | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16
                | UInt32(bytes[offset + 3]) << 24
        }
        func vector(at offset: Int) -> SIMD3<Float> {
            SIMD3<Float>(
                Float(bitPattern: uint32(at: offset)),
                Float(bitPattern: uint32(at: offset + 4)),
                Float(bitPattern: uint32(at: offset + 8))
            )
        }
        let count = uint32(at: 80)
        guard bytes.count == 84 + 50 * Int(count) else { return nil }
        var normals: [SIMD3<Float>] = []
        var vertices: [SIMD3<Float>] = []
        for triangle in 0..<Int(count) {
            let record = 84 + 50 * triangle
            normals.append(vector(at: record))
            for corner in 0..<3 {
                vertices.append(vector(at: record + 12 + 12 * corner))
            }
        }
        return ParsedSTL(count: count, normals: normals, vertices: vertices)
    }

    static func approxEqual(_ a: Float, _ b: Float, tolerance: Float = 1e-5) -> Bool {
        abs(a - b) <= tolerance
    }

    static func approxEqual(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
        abs(a - b) <= tolerance
    }

    static func approxEqual(_ a: SIMD3<Float>, _ b: SIMD3<Float>, tolerance: Float = 1e-5) -> Bool {
        approxEqual(a.x, b.x, tolerance: tolerance)
            && approxEqual(a.y, b.y, tolerance: tolerance)
            && approxEqual(a.z, b.z, tolerance: tolerance)
    }

    /// Records an issue unless `body` throws a `MeshError` accepted by `matches`.
    static func expectMeshError(
        _ description: String,
        matches: (MeshError) -> Bool,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            Issue.record("Expected \(description), but nothing was thrown")
        } catch let error as MeshError {
            if !matches(error) {
                Issue.record("Expected \(description), got \(error)")
            }
        } catch {
            Issue.record("Expected \(description), got non-MeshError \(error)")
        }
    }

    /// Sum of the triangles' 2D areas (absolute values) for a triangulation result.
    static func triangulatedArea(_ triangles: [Int], points: [SIMD2<Float>]) -> Double {
        var area = 0.0
        var base = 0
        while base + 2 < triangles.count {
            area += abs(signedTriangleArea(points[triangles[base]], points[triangles[base + 1]], points[triangles[base + 2]]))
            base += 3
        }
        return area
    }

    static func signedTriangleArea(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Double {
        let abx = Double(b.x) - Double(a.x), aby = Double(b.y) - Double(a.y)
        let acx = Double(c.x) - Double(a.x), acy = Double(c.y) - Double(a.y)
        return (abx * acy - aby * acx) / 2
    }

    /// Triangles whose three corners all lie at `y` (the cap after a cut).
    static func capTriangles(of mesh: Mesh, atY y: Float) -> [Int] {
        (0..<mesh.triangleCount).filter { triangle in
            let (a, b, c) = mesh.triangle(at: triangle)
            return a.y == y && b.y == y && c.y == y
        }
    }

    // MARK: Fixtures

    /// Axis-aligned box with the given edge lengths (metres), watertight, outward.
    static func box(size: SIMD3<Float>, center: SIMD3<Float> = .zero) -> Mesh {
        Mesh.cube(edge: 1).transformed { $0 * size + center }
    }

    /// `Mesh.cube` without the given faces. Face order in `Mesh.cube`:
    /// 0 = -X, 1 = +X, 2 = -Y, 3 = +Y, 4 = -Z, 5 = +Z (two triangles each).
    static func cube(edge: Float = 0.05, removingFaces faces: Set<Int>) -> Mesh {
        var mesh = Mesh.cube(edge: edge)
        var kept: [UInt32] = []
        for face in 0..<6 where !faces.contains(face) {
            kept.append(contentsOf: mesh.indices[(face * 6)..<(face * 6 + 6)])
        }
        mesh.indices = kept
        return mesh
    }

    /// Cube side walls only (no top or bottom): an open tube.
    static func openTube(edge: Float = 0.05) -> Mesh {
        cube(edge: edge, removingFaces: [2, 3])
    }

    /// The cube as a triangle soup: every triangle has its own three vertices, like a
    /// model with UV seams everywhere. Geometrically closed, topologically open.
    static func triangleSoupCube(edge: Float = 0.05) -> Mesh {
        let cube = Mesh.cube(edge: edge)
        return Mesh(
            positions: cube.indices.map { cube.positions[Int($0)] },
            indices: (0..<UInt32(cube.indices.count)).map { $0 }
        )
    }

    /// Regular octahedron with vertices on the axes; the four equator vertices lie
    /// exactly on y == 0.
    static func octahedron(radius: Float = 0.05) -> Mesh {
        let positions: [SIMD3<Float>] = [
            SIMD3(radius, 0, 0), SIMD3(-radius, 0, 0),
            SIMD3(0, radius, 0), SIMD3(0, -radius, 0),
            SIMD3(0, 0, radius), SIMD3(0, 0, -radius),
        ]
        var indices: [UInt32] = []
        for x: UInt32 in [0, 1] {
            for y: UInt32 in [2, 3] {
                for z: UInt32 in [4, 5] {
                    appendOriented([x, y, z], positions: positions, facing: positions[Int(x)] + positions[Int(y)] + positions[Int(z)], into: &indices)
                }
            }
        }
        return Mesh(positions: positions, indices: indices)
    }

    /// Thick-walled square tube along Y (like a mug wall without a bottom): outer and
    /// inner walls plus closed top and bottom rings. Watertight, outward.
    static func thickTube(outerHalfWidth: Float = 0.02, innerHalfWidth: Float = 0.01, halfHeight: Float = 0.02) -> Mesh {
        let corners: [SIMD2<Float>] = [SIMD2(-1, -1), SIMD2(1, -1), SIMD2(1, 1), SIMD2(-1, 1)]
        var positions: [SIMD3<Float>] = []
        // Index layout: ring (0 outer, 1 inner) * 8 + level (0 bottom, 1 top) * 4 + corner.
        for ring in 0..<2 {
            let half = ring == 0 ? outerHalfWidth : innerHalfWidth
            for level in 0..<2 {
                let y = level == 0 ? -halfHeight : halfHeight
                for corner in corners {
                    positions.append(SIMD3(corner.x * half, y, corner.y * half))
                }
            }
        }
        func index(_ ring: Int, _ level: Int, _ corner: Int) -> UInt32 {
            UInt32(ring * 8 + level * 4 + corner % 4)
        }
        var indices: [UInt32] = []
        for k in 0..<4 {
            let middle = (corners[k] + corners[(k + 1) % 4]) / 2
            let side = SIMD3<Float>(middle.x, 0, middle.y)
            let up = Mesh.up
            appendOrientedQuad([index(0, 0, k), index(0, 0, k + 1), index(0, 1, k + 1), index(0, 1, k)], positions: positions, facing: side, into: &indices)
            appendOrientedQuad([index(1, 0, k), index(1, 0, k + 1), index(1, 1, k + 1), index(1, 1, k)], positions: positions, facing: -side, into: &indices)
            appendOrientedQuad([index(0, 1, k), index(0, 1, k + 1), index(1, 1, k + 1), index(1, 1, k)], positions: positions, facing: up, into: &indices)
            appendOrientedQuad([index(0, 0, k), index(0, 0, k + 1), index(1, 0, k + 1), index(1, 0, k)], positions: positions, facing: -up, into: &indices)
        }
        return Mesh(positions: positions, indices: indices)
    }

    /// Appends triangle `corners`, flipped if needed so its normal points along `direction`.
    static func appendOriented(_ corners: [UInt32], positions: [SIMD3<Float>], facing direction: SIMD3<Float>, into indices: inout [UInt32]) {
        let a = positions[Int(corners[0])]
        let normal = simd_cross(positions[Int(corners[1])] - a, positions[Int(corners[2])] - a)
        indices.append(contentsOf: simd_dot(normal, direction) >= 0 ? corners : [corners[0], corners[2], corners[1]])
    }

    /// Appends planar quad `corners` (in cyclic order) as two triangles facing `direction`.
    static func appendOrientedQuad(_ corners: [UInt32], positions: [SIMD3<Float>], facing direction: SIMD3<Float>, into indices: inout [UInt32]) {
        let a = positions[Int(corners[0])]
        let normal = simd_cross(positions[Int(corners[1])] - a, positions[Int(corners[2])] - a)
        let quad = simd_dot(normal, direction) >= 0 ? corners : Array(corners.reversed())
        indices.append(contentsOf: [quad[0], quad[1], quad[2], quad[0], quad[2], quad[3]])
    }
}
