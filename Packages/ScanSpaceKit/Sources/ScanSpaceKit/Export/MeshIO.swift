import Foundation

/// Loads triangle geometry from a 3D file.
///
/// The production implementation (`ModelIOMeshLoader`) uses `MDLAsset`: it merges all
/// meshes of the file into one `Mesh`, applies each node's world transform and keeps
/// the file's units (metres for Object Capture USDZ). Implementations are synchronous
/// and `Sendable`; callers on the main actor run them in a detached task.
public protocol MeshLoading: Sendable {
    /// - Throws: `MeshError.unsupportedFile`, `.loadFailed` (also when the file exceeds
    ///   `Mesh.maxTriangles` / `Mesh.maxVertices`) or `.empty`.
    func loadMesh(from url: URL) throws -> Mesh
}

/// Turns an app mesh (metres, +Y up) into a slicer-ready file.
///
/// The production implementation is `MeshExporter`. Synchronous and `Sendable`;
/// callers on the main actor run it in a detached task.
public protocol MeshExporting: Sendable {
    /// Pure transformation, in this order:
    /// 1. flat-base cut at `options.flatBaseHeight` above the lowest point (if set),
    /// 2. uniform scale by `options.clampedScale`,
    /// 3. metres → millimetres (× `ExportUnits.millimetresPerMetre`),
    /// 4. +Y up → +Z up (`(x, y, z) → (x, -z, y)`, a proper rotation: winding is kept),
    /// 5. translate so min z == 0 and the footprint is centred on x/y == 0.
    ///
    /// - Throws: `MeshError.empty`, `.invalidTopology` or `.invalidOptions`
    ///   (e.g. a flat-base height at or above the model's height), or `.loadFailed`
    ///   when the mesh exceeds `Mesh.maxTriangles` / `Mesh.maxVertices`.
    func prepare(_ mesh: Mesh, options: ExportOptions) throws -> PreparedExport

    /// Writes `prepared.mesh` in `format` to `url` atomically, creating the parent
    /// directory if needed.
    /// - Throws: `MeshError.writeFailed`.
    func write(_ prepared: PreparedExport, format: MeshExportFormat, to url: URL) throws
}

extension MeshExporting {
    /// `prepare` followed by `write` using `options.format`.
    @discardableResult
    public func export(_ mesh: Mesh, options: ExportOptions, to url: URL) throws -> PreparedExport {
        let prepared = try prepare(mesh, options: options)
        try write(prepared, format: options.format, to: url)
        return prepared
    }
}
