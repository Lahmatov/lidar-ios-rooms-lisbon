import Foundation
import simd

/// Binary STL encoder.
///
/// Layout (all little-endian): 80-byte header, `UInt32` triangle count, then per
/// triangle the face normal (3 × `Float32`), three vertices (9 × `Float32`) and a
/// `UInt16` attribute byte count (always 0) — exactly `84 + 50 × n` bytes.
///
/// Positions are written as they are: unit and axis conversion happen earlier in
/// `MeshExporter.prepare`. Normals are computed from each triangle's geometry
/// (right-hand rule over the CCW winding); degenerate triangles get a zero normal.
public enum STLWriter {
    /// Header text. It must not start with `solid`, otherwise some readers mistake
    /// the binary file for ASCII STL.
    public static let headerText = "ScanSpace binary STL"
    public static let headerByteCount = 80
    public static let bytesPerTriangle = 50

    public static func binaryData(for mesh: Mesh) -> Data {
        let triangleCount = Swift.min(mesh.triangleCount, Int(UInt32.max))
        // Written straight into `Data` (no full-size `[UInt8]` that is copied at the end):
        // large scans produce files of 100 MB and more, and this runs on a phone. Each
        // record is assembled in a small reused buffer and appended in one go.
        var data = Data()
        // Never reserve from an unbounded count: beyond the app-wide limit `Data` grows
        // on demand instead of attempting one huge allocation up front.
        data.reserveCapacity(headerByteCount + 4 + bytesPerTriangle * Swift.min(triangleCount, Mesh.maxTriangles))

        var record: [UInt8] = []
        record.reserveCapacity(bytesPerTriangle)
        let header = Array(headerText.utf8.prefix(headerByteCount))
        record.append(contentsOf: header)
        record.append(contentsOf: repeatElement(UInt8(0), count: headerByteCount - header.count))
        append(UInt32(clamping: triangleCount), to: &record)
        data.append(contentsOf: record)

        for triangle in 0..<triangleCount {
            record.removeAll(keepingCapacity: true)
            append(mesh.faceNormal(at: triangle), to: &record)
            if let corners = mesh.checkedTriangleIndices(at: triangle) {
                append(mesh.positions[corners.0], to: &record)
                append(mesh.positions[corners.1], to: &record)
                append(mesh.positions[corners.2], to: &record)
            } else {
                // Invalid indices: keep the record size so the count stays truthful.
                for _ in 0..<3 { append(SIMD3<Float>.zero, to: &record) }
            }
            record.append(0) // attribute byte count (UInt16 LE)
            record.append(0)
            data.append(contentsOf: record)
        }
        return data
    }

    // NOTE: Explicit byte shifts instead of `withUnsafeBytes(of: value.littleEndian)`:
    // identical output, no pointer API involved.
    private static func append(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    private static func append(_ vector: SIMD3<Float>, to bytes: inout [UInt8]) {
        append(vector.x.bitPattern, to: &bytes)
        append(vector.y.bitPattern, to: &bytes)
        append(vector.z.bitPattern, to: &bytes)
    }
}
