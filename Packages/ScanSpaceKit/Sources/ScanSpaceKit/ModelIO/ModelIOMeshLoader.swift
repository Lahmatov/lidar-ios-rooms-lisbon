#if canImport(ModelIO)
import Foundation
import ModelIO
import simd

/// Loads triangle geometry with `MDLAsset` (USDZ, OBJ, PLY, STL, … — whatever
/// `MDLAsset.canImportFileExtension` accepts).
///
/// All meshes in the file are merged into one `Mesh` with each node's world transform
/// applied. Units are kept as they are: Object Capture USDZ files are already metres
/// and +Y up, so `metersPerUnit` is deliberately not applied. Normals, UVs and
/// materials are ignored; the viewer recomputes normals with
/// `withComputedVertexNormals()`.
public struct ModelIOMeshLoader: MeshLoading {
    private let maxTriangles: Int
    private let maxVertices: Int

    public init() {
        self.init(maxTriangles: Mesh.maxTriangles, maxVertices: Mesh.maxVertices)
    }

    /// Test seam: smaller limits than `Mesh.maxTriangles` / `Mesh.maxVertices`.
    init(maxTriangles: Int, maxVertices: Int) {
        self.maxTriangles = maxTriangles
        self.maxVertices = maxVertices
    }

    public func loadMesh(from url: URL) throws -> Mesh {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            throw MeshError.loadFailed("“\(url.lastPathComponent)” does not exist.")
        }
        guard MDLAsset.canImportFileExtension(url.pathExtension.lowercased()) else {
            throw MeshError.unsupportedFile(url.lastPathComponent)
        }

        let asset = MDLAsset(url: url)
        // childObjects(of:) searches the whole hierarchy, not only the top level.
        let meshes = asset.childObjects(of: MDLMesh.self).compactMap { $0 as? MDLMesh }

        var positions: [SIMD3<Float>] = []
        var indices: [UInt32] = []
        for mesh in meshes {
            try append(mesh, positions: &positions, indices: &indices)
        }
        let result = Mesh(positions: positions, indices: indices)
        guard !result.isEmpty else { throw MeshError.empty }
        // A corrupted file can carry NaN/Inf positions; reject it here so dimensions and
        // the export preview never show NaN.
        guard positions.allSatisfy({ $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }) else {
            throw MeshError.loadFailed("“\(url.lastPathComponent)” contains invalid vertex positions.")
        }
        return result
    }

    /// Appends `mesh` to the running buffers.
    /// - Throws: `Mesh.tooLargeError` when the running vertex or triangle total would
    ///   exceed the limits. Checked before ModelIO converts a buffer and before any
    ///   `reserveCapacity`, so a corrupt count never drives an allocation.
    private func append(_ mesh: MDLMesh, positions: inout [SIMD3<Float>], indices: inout [UInt32]) throws {
        let vertexCount = mesh.vertexCount
        guard vertexCount > 0 else { return }
        // `positions.count <= maxVertices` always holds, so the subtraction cannot overflow.
        guard vertexCount <= maxVertices - positions.count else { throw Mesh.tooLargeError }
        let baseVertex = positions.count
        // Every index written below is `< baseVertex + vertexCount`; it must fit in UInt32.
        guard let vertexEnd = UInt32(exactly: baseVertex + vertexCount) else { throw Mesh.tooLargeError }

        // NOTE: Requesting `.float3` makes ModelIO convert other position formats.
        guard let attribute = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3)
        else { return }
        let stride = attribute.stride
        let floatSize = MemoryLayout<Float>.size
        guard stride >= 3 * floatSize else { return }
        // A corrupted file may claim more vertices than the buffer holds; never read past it.
        let (lastOffset, offsetOverflow) = stride.multipliedReportingOverflow(by: vertexCount - 1)
        guard !offsetOverflow, lastOffset <= attribute.bufferSize - 3 * floatSize else { return }

        let world = MDLTransform.globalTransform(with: mesh, atTime: 0)
        positions.reserveCapacity(baseVertex + vertexCount)

        // The attribute data owns the buffer map; keep it alive while reading.
        // Read three Floats per vertex: SIMD3<Float> is 16 bytes in memory, the
        // packed `.float3` attribute is 12.
        withExtendedLifetime(attribute) {
            let start = attribute.dataStart
            for vertex in 0..<vertexCount {
                let offset = vertex * stride
                let x = start.loadUnaligned(fromByteOffset: offset, as: Float.self)
                let y = start.loadUnaligned(fromByteOffset: offset + floatSize, as: Float.self)
                let z = start.loadUnaligned(fromByteOffset: offset + 2 * floatSize, as: Float.self)
                let transformed = world * SIMD4<Float>(x, y, z, 1)
                positions.append(SIMD3<Float>(transformed.x, transformed.y, transformed.z))
            }
        }

        // `submeshes` is an untyped NSMutableArray?.
        guard let submeshes = mesh.submeshes else { return }
        let indexSize = MemoryLayout<UInt32>.size
        // `vertexEnd` fits in UInt32, so the base does too.
        let base = vertexEnd - UInt32(clamping: vertexCount)
        for case let submesh as MDLSubmesh in submeshes {
            // NOTE: Object Capture and OBJ/STL imports produce triangle lists. Strips,
            // quads and other topologies are skipped rather than mis-read.
            guard submesh.geometryType == .triangles else { continue }
            // Checked against the claimed count before ModelIO converts the buffer.
            // `indices.count / 3 <= maxTriangles` always holds, so no overflow.
            guard submesh.indexCount / 3 <= maxTriangles - indices.count / 3 else { throw Mesh.tooLargeError }
            // NOTE: indexBuffer(asIndexType:) converts 8/16-bit indices to UInt32.
            let buffer = submesh.indexBuffer(asIndexType: .uInt32)
            let map = buffer.map()
            let indexCount = Swift.min(submesh.indexCount, buffer.length / indexSize)
            indices.reserveCapacity(indices.count + indexCount - indexCount % 3)
            withExtendedLifetime(map) {
                let bytes = map.bytes
                var corner = 0
                while corner + 2 < indexCount {
                    let a = bytes.loadUnaligned(fromByteOffset: corner * indexSize, as: UInt32.self)
                    let b = bytes.loadUnaligned(fromByteOffset: (corner + 1) * indexSize, as: UInt32.self)
                    let c = bytes.loadUnaligned(fromByteOffset: (corner + 2) * indexSize, as: UInt32.self)
                    corner += 3
                    guard Int(a) < vertexCount, Int(b) < vertexCount, Int(c) < vertexCount else { continue }
                    // Cannot overflow: base + index < vertexEnd <= UInt32.max (guarded above).
                    indices.append(base &+ a)
                    indices.append(base &+ b)
                    indices.append(base &+ c)
                }
            }
        }
    }
}
#endif
