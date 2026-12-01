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
    public init() {}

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
            Self.append(mesh, positions: &positions, indices: &indices)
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

    private static func append(_ mesh: MDLMesh, positions: inout [SIMD3<Float>], indices: inout [UInt32]) {
        let vertexCount = mesh.vertexCount
        // NOTE: Requesting `.float3` makes ModelIO convert other position formats.
        guard vertexCount > 0,
              let attribute = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributePosition, as: .float3)
        else { return }
        let stride = attribute.stride
        let floatSize = MemoryLayout<Float>.size
        guard stride >= 3 * floatSize else { return }
        // A corrupted file may claim more vertices than the buffer holds; never read past it.
        guard stride * (vertexCount - 1) + 3 * floatSize <= attribute.bufferSize else { return }

        let world = MDLTransform.globalTransform(with: mesh, atTime: 0)
        let baseVertex = positions.count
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
        for case let submesh as MDLSubmesh in submeshes {
            // NOTE: Object Capture and OBJ/STL imports produce triangle lists. Strips,
            // quads and other topologies are skipped rather than mis-read.
            guard submesh.geometryType == .triangles else { continue }
            // NOTE: indexBuffer(asIndexType:) converts 8/16-bit indices to UInt32.
            let buffer = submesh.indexBuffer(asIndexType: .uInt32)
            let map = buffer.map()
            let indexCount = Swift.min(submesh.indexCount, buffer.length / indexSize)
            withExtendedLifetime(map) {
                let bytes = map.bytes
                var corner = 0
                while corner + 2 < indexCount {
                    let a = bytes.loadUnaligned(fromByteOffset: corner * indexSize, as: UInt32.self)
                    let b = bytes.loadUnaligned(fromByteOffset: (corner + 1) * indexSize, as: UInt32.self)
                    let c = bytes.loadUnaligned(fromByteOffset: (corner + 2) * indexSize, as: UInt32.self)
                    corner += 3
                    guard Int(a) < vertexCount, Int(b) < vertexCount, Int(c) < vertexCount else { continue }
                    let base = UInt32(clamping: baseVertex)
                    indices.append(base &+ a)
                    indices.append(base &+ b)
                    indices.append(base &+ c)
                }
            }
        }
    }
}
#endif
