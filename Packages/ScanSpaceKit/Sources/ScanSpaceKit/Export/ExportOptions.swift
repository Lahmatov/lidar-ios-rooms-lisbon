import Foundation
import simd

/// File formats offered for 3D printing.
public enum MeshExportFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Binary STL (little-endian, 80-byte header, 50 bytes per triangle).
    case stl
    /// Wavefront OBJ, geometry only (`v` + `f`, no materials/UVs).
    case obj

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .stl: "STL"
        case .obj: "OBJ"
        }
    }
}

/// Unit conversion constants for export. App geometry is in metres; slicers
/// interpret unit-less STL/OBJ coordinates as millimetres.
public enum ExportUnits {
    public static let millimetresPerMetre: Float = 1000
}

/// User-chosen export settings.
public struct ExportOptions: Equatable, Sendable {
    /// Allowed uniform scale factors (50 %–200 %).
    public static let scaleRange: ClosedRange<Double> = 0.5...2.0

    public var format: MeshExportFormat
    /// Uniform scale factor; values outside `scaleRange` are clamped by `clampedScale`.
    public var scale: Double
    /// Flat-base cut height in **metres, measured upwards from the lowest point of the
    /// unscaled model** (model space, +Y up). `nil` turns the flat base off.
    /// Everything below the plane is removed and the opening is capped, so the print
    /// sits flat on the bed. Scaling is applied after the cut.
    public var flatBaseHeight: Double?

    public init(format: MeshExportFormat = .stl, scale: Double = 1, flatBaseHeight: Double? = nil) {
        self.format = format
        self.scale = scale
        self.flatBaseHeight = flatBaseHeight
    }

    /// `scale` clamped to `scaleRange`; non-finite values fall back to 1.
    public var clampedScale: Double {
        guard scale.isFinite else { return 1 }
        return Swift.min(Swift.max(scale, Self.scaleRange.lowerBound), Self.scaleRange.upperBound)
    }

    /// `clampedScale` as a whole percentage, e.g. 1.25 → 125.
    public var scalePercent: Int { Int((clampedScale * 100).rounded()) }

    public var isFlatBaseEnabled: Bool { flatBaseHeight != nil }
}

/// Outcome of the flat-base cut.
public struct FlatBaseResult: Equatable, Sendable {
    /// Closed cut outlines that were filled with a cap (good: the base is closed).
    public var cappedLoops: Int
    /// Cut outlines that could not be closed or triangulated, e.g. because the scan
    /// was not watertight there. The print still sits flat but has an opening in the
    /// base that the slicer must repair.
    public var openLoops: Int

    public init(cappedLoops: Int, openLoops: Int) {
        self.cappedLoops = cappedLoops
        self.openLoops = openLoops
    }

    public var isFullyCapped: Bool { openLoops == 0 }
}

/// A mesh ready to be written for a slicer.
public struct PreparedExport: Equatable, Sendable {
    /// Geometry in **millimetres**, **+Z up**, resting on the bed: min z == 0 and
    /// centred on x/y == 0.
    public var mesh: Mesh
    /// Bounding-box size in millimetres: x = width, y = depth, z = height.
    public var sizeMillimetres: SIMD3<Float>
    /// `nil` when the flat base was not requested.
    public var flatBase: FlatBaseResult?

    public init(mesh: Mesh, sizeMillimetres: SIMD3<Float>, flatBase: FlatBaseResult?) {
        self.mesh = mesh
        self.sizeMillimetres = sizeMillimetres
        self.flatBase = flatBase
    }
}
