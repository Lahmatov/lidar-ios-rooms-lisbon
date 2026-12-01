import Foundation
import simd

/// Production `MeshExporting`: flat-base cut, scale, metres → millimetres,
/// +Y up → +Z up, drop to the bed, then binary STL or OBJ.
///
/// Design decision (ADR, Phase 2): *loading* uses `MDLAsset` (`ModelIOMeshLoader`),
/// but *writing* uses our own `STLWriter` / `OBJWriter` instead of `MDLAsset.export`:
/// 1. The flat-base cut, scale, metre → millimetre and Y-up → Z-up conversion must be
///    applied to the vertex data before writing anyway, and `MDLAsset` export does not
///    apply USD units/transforms consistently across formats.
/// 2. `MDLAsset`'s STL flavour (ASCII vs binary) is undocumented, and ASCII STL is
///    about 5× larger.
/// 3. Pure writers are deterministic and byte-testable with `swift test` on macOS.
/// 4. Building `MDLMesh` buffers (allocator + vertex descriptor) adds API risk for no
///    benefit.
public struct MeshExporter: MeshExporting {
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

    public func prepare(_ mesh: Mesh, options: ExportOptions) throws -> PreparedExport {
        // Checked first: every step below allocates at least one copy of the mesh.
        guard mesh.triangleCount <= maxTriangles, mesh.vertexCount <= maxVertices else {
            throw Mesh.tooLargeError
        }
        try mesh.validate()
        var working = mesh.removingUnreferencedVertices()
        guard !working.isEmpty, let bounds = working.boundingBox else { throw MeshError.empty }

        var flatBase: FlatBaseResult?
        if let height = options.flatBaseHeight {
            guard height.isFinite, height >= 0 else {
                throw MeshError.invalidOptions("The flat-base height must be a positive number.")
            }
            let planeY = bounds.min.y + Float(height)
            guard planeY.isFinite, planeY < bounds.max.y else {
                throw MeshError.invalidOptions("The flat-base height must be lower than the model.")
            }
            let cut = working.cutBelow(planeY: planeY)
            guard !cut.mesh.isEmpty else { throw MeshError.empty }
            working = cut.mesh
            flatBase = cut.flatBase
        }

        let factor = Float(options.clampedScale) * ExportUnits.millimetresPerMetre
        working = working
            .scaled(by: factor)
            .convertedYUpToZUp()
            .removingDegenerateTriangles()
            .removingUnreferencedVertices()
        guard !working.isEmpty, let scaledBounds = working.boundingBox else { throw MeshError.empty }

        // Rest on the bed (min z == 0) with the footprint centred on the origin.
        let center = scaledBounds.center
        working = working.translated(by: SIMD3<Float>(-center.x, -center.y, -scaledBounds.min.z))
        let size = working.boundingBox?.size ?? scaledBounds.size
        return PreparedExport(mesh: working, sizeMillimetres: size, flatBase: flatBase)
    }

    public func write(_ prepared: PreparedExport, format: MeshExportFormat, to url: URL) throws {
        let data = switch format {
        case .stl: STLWriter.binaryData(for: prepared.mesh)
        case .obj: OBJWriter.data(for: prepared.mesh)
        }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
        } catch {
            throw MeshError.writeFailed(error.localizedDescription)
        }
    }
}
