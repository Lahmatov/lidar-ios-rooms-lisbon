import Foundation

/// Errors from loading, processing and writing meshes.
public enum MeshError: Error, Equatable, Sendable, LocalizedError {
    /// The mesh (or the loaded file) contains no triangles.
    case empty
    /// Index/normal counts or index ranges are inconsistent.
    case invalidTopology(String)
    /// ModelIO cannot import or export this file type.
    case unsupportedFile(String)
    case loadFailed(String)
    case writeFailed(String)
    /// Export options that cannot be applied, e.g. a flat-base height above the model.
    case invalidOptions(String)

    public var errorDescription: String? {
        switch self {
        case .empty:
            "The model contains no geometry."
        case .invalidTopology(let detail):
            "The model geometry is invalid: \(detail)"
        case .unsupportedFile(let name):
            "“\(name)” is not a supported 3D file."
        case .loadFailed(let detail):
            "The model could not be loaded: \(detail)"
        case .writeFailed(let detail):
            "The export could not be written: \(detail)"
        case .invalidOptions(let detail):
            "Invalid export settings: \(detail)"
        }
    }
}
