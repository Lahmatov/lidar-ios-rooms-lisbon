import Foundation

/// Wavefront OBJ encoder, geometry only.
///
/// Output: a `# ScanSpace export` comment, one `v x y z` line per vertex and one
/// `f a b c` line per triangle (1-based indices). No normals, UVs or materials.
/// Numbers use `Float.description`, which is locale-independent (always `.` as the
/// decimal separator) and round-trips exactly. Positions are written as they are;
/// unit and axis conversion happen earlier in `MeshExporter.prepare`.
/// Triangles with out-of-range indices are skipped so the file stays valid.
public enum OBJWriter {
    public static let headerLine = "# ScanSpace export"

    public static func data(for mesh: Mesh) -> Data {
        var text = headerLine + "\n"
        // Rough estimate: ~30 bytes per vertex line, ~20 per face line. Capped at the
        // app-wide limits so a huge mesh never triggers one huge up-front allocation.
        let vertexLines = Swift.min(mesh.positions.count, Mesh.maxVertices)
        let faceLines = Swift.min(mesh.triangleCount, Mesh.maxTriangles)
        text.reserveCapacity(32 + vertexLines * 30 + faceLines * 20)
        for position in mesh.positions {
            text += "v \(position.x.description) \(position.y.description) \(position.z.description)\n"
        }
        for triangle in 0..<mesh.triangleCount {
            guard let corners = mesh.checkedTriangleIndices(at: triangle) else { continue }
            text += "f \(corners.0 + 1) \(corners.1 + 1) \(corners.2 + 1)\n"
        }
        return Data(text.utf8)
    }
}
