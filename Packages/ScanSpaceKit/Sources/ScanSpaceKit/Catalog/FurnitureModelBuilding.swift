import Foundation
import simd

/// One of the six axis directions of a 3D file.
public enum ModelAxis: String, Codable, CaseIterable, Sendable {
    case positiveX
    case negativeX
    case positiveY
    case negativeY
    case positiveZ
    case negativeZ

    public var vector: SIMD3<Float> {
        switch self {
        case .positiveX: SIMD3<Float>(1, 0, 0)
        case .negativeX: SIMD3<Float>(-1, 0, 0)
        case .positiveY: SIMD3<Float>(0, 1, 0)
        case .negativeY: SIMD3<Float>(0, -1, 0)
        case .positiveZ: SIMD3<Float>(0, 0, 1)
        case .negativeZ: SIMD3<Float>(0, 0, -1)
        }
    }
}

/// How a source model stands in its own file, chosen by the user ("rotate upright",
/// "choose the front side"). Together the two values cover all 24 axis-aligned poses.
///
/// The pipeline first turns the model upright, then reads `front` in that upright frame:
/// - `up` is the source axis that points up in reality. The upright rotation is the
///   fixed quarter (or half) turn that takes it to +Y: `positiveY` none, `negativeY`
///   180° about X, `positiveZ` −90° about X, `negativeZ` +90° about X, `positiveX` +90°
///   about Z, `negativeX` −90° about Z (right-handed angles).
/// - `front` is the side of the *upright* model that is its front. The model is then
///   turned about +Y until that side faces the catalog item's `FurnitureItem.front`.
public struct ModelOrientation: Hashable, Sendable {
    public var up: ModelAxis
    public var front: FurnitureFront

    public init(up: ModelAxis = .positiveY, front: FurnitureFront = .positiveZ) {
        self.up = up
        self.front = front
    }

    /// The file is already +Y up with its front towards +Z.
    public static let identity = ModelOrientation()
}

extension ModelAxis {
    /// The rotation that turns a model whose up direction is this axis upright (+Y up);
    /// see `ModelOrientation` for the angles. Always a proper rotation (determinant +1),
    /// so triangle winding is kept.
    public var uprightRotation: simd_float3x3 {
        // Columns are the images of the x, y and z unit vectors.
        switch self {
        case .positiveY:
            simd_float3x3(columns: (
                SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1)
            ))
        case .negativeY:
            // 180° about X: (x, y, z) → (x, −y, −z)
            simd_float3x3(columns: (
                SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, -1, 0), SIMD3<Float>(0, 0, -1)
            ))
        case .positiveZ:
            // −90° about X: (x, y, z) → (x, z, −y)
            simd_float3x3(columns: (
                SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 1, 0)
            ))
        case .negativeZ:
            // +90° about X: (x, y, z) → (x, −z, y)
            simd_float3x3(columns: (
                SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, -1, 0)
            ))
        case .positiveX:
            // +90° about Z: (x, y, z) → (−y, x, z)
            simd_float3x3(columns: (
                SIMD3<Float>(0, 1, 0), SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 0, 1)
            ))
        case .negativeX:
            // −90° about Z: (x, y, z) → (y, −x, z)
            simd_float3x3(columns: (
                SIMD3<Float>(0, -1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1)
            ))
        }
    }
}

extension ModelOrientation {
    /// One right-handed quarter turn about +Y: (x, y, z) → (z, y, −x), which takes the
    /// +Z side to +X (see `FurnitureFront.quarterTurnsFromPositiveZ`).
    static let quarterTurnAboutY = simd_float3x3(columns: (
        SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 1, 0), SIMD3<Float>(1, 0, 0)
    ))

    /// The rotation that turns the source model upright and then about +Y until its
    /// front side faces `targetFront`. Exact (entries are 0 and ±1), so the bounding box
    /// of the rotated model is the rotated bounding box of the source.
    ///
    /// This is the single definition of what `up` and `front` mean; the model pipeline
    /// and every preview use it.
    public func rotationMatrix(targetFront: FurnitureFront = .positiveZ) -> simd_float3x3 {
        let difference = targetFront.quarterTurnsFromPositiveZ - front.quarterTurnsFromPositiveZ
        let turns = (difference % 4 + 4) % 4
        var rotation = up.uprightRotation
        for _ in 0..<turns {
            rotation = Self.quarterTurnAboutY * rotation
        }
        return rotation
    }
}

public enum FurnitureModelLimits {
    /// Models with more triangles are simplified before they are stored.
    public static let defaultTriangleBudget = 100_000
    /// Longest edge of a stored thumbnail in pixels.
    public static let thumbnailMaxPixelSize = 512
    /// Largest source file the pipeline opens, in bytes.
    public static let maxSourceFileBytes = 300 * 1024 * 1024
    /// Lower-cased file extensions the app can import: USDZ and OBJ through ModelIO,
    /// GLB and glTF through GLTFKit2 (app target).
    public static let importableFileExtensions = ["usdz", "obj", "glb", "gltf"]
}

/// What the model pipeline should produce for one catalog item.
public struct FurnitureModelRequest: Equatable, Sendable {
    /// A local file the app may read (a copy of a picked file, or a scan's `model.usdz`).
    public var sourceURL: URL
    public var orientation: ModelOrientation
    /// The box the model is stretched to (each axis on its own), e.g. a catalog item's
    /// stored dimensions. `nil` keeps the model's measured size, read as metres: the
    /// right choice for LiDAR-scaled object scans.
    public var targetSize: FurnitureSize?
    /// The side of the item's box the model's front must face (`FurnitureItem.front`).
    public var targetFront: FurnitureFront
    /// Colour of the stored model when simplification drops its textures.
    public var fallbackColor: FurnitureColor
    /// Models above this triangle count are simplified (which drops textures).
    public var triangleBudget: Int

    public init(
        sourceURL: URL,
        orientation: ModelOrientation = .identity,
        targetSize: FurnitureSize? = nil,
        targetFront: FurnitureFront = .positiveZ,
        fallbackColor: FurnitureColor = .neutral,
        triangleBudget: Int = FurnitureModelLimits.defaultTriangleBudget
    ) {
        self.sourceURL = sourceURL
        self.orientation = orientation
        self.targetSize = targetSize
        self.targetFront = targetFront
        self.fallbackColor = fallbackColor
        self.triangleBudget = triangleBudget
    }
}

/// Size and weight of a source model in a given orientation, before anything is written.
public struct FurnitureModelMeasurement: Equatable, Sendable {
    /// Bounding box of the oriented model with the source units read as metres: width
    /// along X, depth along Z, height along Y after the orientation is applied (the
    /// front faces +Z).
    public var size: FurnitureSize
    public var triangleCount: Int

    public init(size: FurnitureSize, triangleCount: Int) {
        self.size = size
        self.triangleCount = triangleCount
    }

    /// The same model in `orientation`, for a measurement taken with `.identity`. The
    /// rotation only permutes the axes, so changing the orientation never needs the file.
    func turned(to orientation: ModelOrientation) -> FurnitureModelMeasurement {
        let rotation = orientation.rotationMatrix(targetFront: .positiveZ)
        let source = SIMD3<Double>(size.widthCm, size.heightCm, size.depthCm)
        var result = SIMD3<Double>(repeating: 0)
        for sourceAxis in 0..<3 {
            for axis in 0..<3 {
                result[axis] += Double(abs(rotation[sourceAxis][axis])) * source[sourceAxis]
            }
        }
        return FurnitureModelMeasurement(
            size: FurnitureSize(widthCm: result.x, depthCm: result.z, heightCm: result.y),
            triangleCount: triangleCount
        )
    }
}

/// The files the pipeline installed for one item.
public struct FurnitureModelResult: Equatable, Sendable {
    /// For `FurnitureItem.modelPath` (relative to the catalog folder).
    public var modelPath: String
    /// For `FurnitureItem.thumbnailPath`; `nil` when no preview could be rendered
    /// (the model is still usable).
    public var thumbnailPath: String?
    /// Size of the stored model: the request's `targetSize`, or the measured size.
    public var size: FurnitureSize
    /// Triangles of the stored model.
    public var triangleCount: Int
    /// `true` when the mesh was simplified to the triangle budget; the stored model
    /// then has one colour and no textures.
    public var wasSimplified: Bool

    public init(
        modelPath: String,
        thumbnailPath: String?,
        size: FurnitureSize,
        triangleCount: Int,
        wasSimplified: Bool
    ) {
        self.modelPath = modelPath
        self.thumbnailPath = thumbnailPath
        self.size = size
        self.triangleCount = triangleCount
        self.wasSimplified = wasSimplified
    }
}

public enum FurnitureModelError: Error, Equatable, Sendable, LocalizedError {
    /// 3D import is not possible here (e.g. a preview or a platform without SceneKit).
    case notAvailable
    /// The file type is not one of `FurnitureModelLimits.importableFileExtensions`;
    /// the text is the file name.
    case unsupportedFile(String)
    /// The source file is above `FurnitureModelLimits.maxSourceFileBytes`.
    case sourceTooLarge
    /// The model has no geometry or a side of zero length, so it cannot be scaled.
    case degenerateModel
    /// The requested target size is not valid (`FurnitureSize.isValid`).
    case invalidTargetSize
    /// The measured size is outside what a catalog item allows
    /// (`FurnitureItem.sizeRangeCm`); the text explains it.
    case sizeOutOfRange(String)
    case readFailed(String)
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notAvailable:
            "3D models can't be imported here."
        case .unsupportedFile(let name):
            "“\(name)” is not a supported 3D file. Use USDZ, OBJ, GLB or glTF."
        case .sourceTooLarge:
            "The 3D file is too large."
        case .degenerateModel:
            "The 3D file has no usable geometry."
        case .invalidTargetSize:
            "Set the item's width, depth and height first."
        case .sizeOutOfRange(let detail):
            "The model's size can't be used. \(detail)"
        case .readFailed(let detail):
            "The 3D file couldn't be read. \(detail)"
        case .writeFailed(let detail):
            "The 3D model couldn't be saved. \(detail)"
        }
    }
}

/// Reads and writes 3D files with Apple frameworks. The live implementation lives in
/// `App/Platform` (ModelIO and SceneKit for USDZ / OBJ, GLTFKit2 for GLB / glTF); the
/// pipeline in this package (`FurnitureModelBuilder`) only sees this protocol.
///
/// All calls are synchronous and may take seconds; the pipeline runs them through
/// `BlockingWork.run`. `loadMesh(from:)` (from `MeshLoading`) must accept every
/// extension in `supportedFileExtensions`.
public protocol FurnitureModelImporting: MeshLoading {
    /// Lower-cased extensions this importer can read.
    var supportedFileExtensions: [String] { get }

    /// Writes the model at `sourceURL` to `outputURL` as USDZ with `transform` applied to
    /// the whole scene, keeping materials and textures.
    /// - Throws: `FurnitureModelError.unsupportedFile`, `.readFailed`, `.writeFailed`.
    func writeTransformedModel(from sourceURL: URL, transform: simd_float4x4, to outputURL: URL) throws

    /// Writes `mesh` (already normalised, metres, +Y up) to `outputURL` as USDZ with one
    /// material in `color`. Used after simplification, which drops textures.
    /// - Throws: `FurnitureModelError.writeFailed`.
    func writeModel(_ mesh: Mesh, color: FurnitureColor, to outputURL: URL) throws
}

/// Renders a preview image of a stored model. The live implementation (SceneKit
/// off-screen rendering) lives in `App/Platform`.
public protocol FurnitureThumbnailRendering: Sendable {
    /// Writes a JPEG of the model at `modelURL` (a normalised USDZ) to `outputURL`, at
    /// most `maxPixelSize` pixels on its longest edge.
    func renderThumbnail(ofModelAt modelURL: URL, to outputURL: URL, maxPixelSize: Int) async throws
}

/// The model pipeline as view models see it: measure a source file, then normalise it
/// and install the result into a catalog item's folder. Used by "attach my own 3D
/// model" and by "Use as furniture" on an object scan.
///
/// The live implementation is `FurnitureModelBuilder`. Neither call touches
/// `catalog.json`; the caller copies `FurnitureModelResult` into the item and saves it.
public protocol FurnitureModelBuilding: Sendable {
    /// Lower-cased file extensions that can be imported; empty when import is unavailable.
    var supportedFileExtensions: [String] { get }

    /// - Throws: `FurnitureModelError`, `MeshError`, `CancellationError`.
    func measure(sourceURL: URL, orientation: ModelOrientation) async throws -> FurnitureModelMeasurement

    /// Orients the model, scales it (to `request.targetSize`, or keeps its measured
    /// size), puts it on the floor (min y == 0) with its footprint centred, simplifies
    /// it when it is above the triangle budget, writes `<itemId>/model.usdz` through the
    /// `CatalogStoring` and renders `<itemId>/thumbnail.jpg`.
    ///
    /// On failure nothing of a new model stays behind; an older model of the item is
    /// left as it was.
    /// - Throws: `FurnitureModelError`, `MeshError`, `CatalogError`, `CancellationError`.
    func buildModel(_ request: FurnitureModelRequest, forItemID itemID: UUID) async throws -> FurnitureModelResult
}

/// `FurnitureModelBuilding` for SwiftUI previews and platforms without 3D import.
public struct UnavailableFurnitureModelBuilder: FurnitureModelBuilding {
    public init() {}

    public var supportedFileExtensions: [String] { [] }

    public func measure(sourceURL: URL, orientation: ModelOrientation) async throws -> FurnitureModelMeasurement {
        throw FurnitureModelError.notAvailable
    }

    public func buildModel(
        _ request: FurnitureModelRequest,
        forItemID itemID: UUID
    ) async throws -> FurnitureModelResult {
        throw FurnitureModelError.notAvailable
    }
}
