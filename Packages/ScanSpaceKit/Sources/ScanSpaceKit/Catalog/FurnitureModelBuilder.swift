import Foundation
import simd

/// The live `FurnitureModelBuilding`: loads a source model through the platform
/// importer, normalises it (`FurnitureModelNormalizer`), simplifies it when it is above
/// the triangle budget (`MeshDecimator`), installs `<itemId>/model.usdz` and
/// `<itemId>/thumbnail.jpg` through the `CatalogStoring`, and never touches
/// `catalog.json`.
///
/// Stages (cancellation is checked between them; every blocking step runs through
/// `BlockingWork.run`):
/// 1. check the extension and the file size, load the mesh,
/// 2. compute the normalisation,
/// 3. write the normalised model into a unique temp file and install it: a model within
///    the budget is written by `writeTransformedModel` (keeps textures), a heavier one is
///    normalised as a `Mesh`, decimated, fitted to the exact size again and written in
///    one colour,
/// 4. render the thumbnail from the installed model into a temp file and install it; a
///    thumbnail failure only leaves `thumbnailPath` `nil`.
///
/// Temp files are always deleted. A failure before stage 3's install leaves the item's
/// folder untouched. Cancellation after the install removes the item's folder again when
/// this build created it; an older model at the same path has already been replaced and
/// stays (the item's `modelPath` keeps pointing at a valid, normalised model).
public struct FurnitureModelBuilder: FurnitureModelBuilding {
    /// Smallest triangle budget the builder accepts; lower requests are raised to it.
    public static let minimumTriangleBudget = 100
    /// Name prefixes of the builder's temp files in the system temp folder. They are
    /// deleted when a build ends; the app sweeps what a killed process left behind.
    public static let temporaryModelFilePrefix = "ScanSpace-model-"
    public static let temporaryThumbnailFilePrefix = "ScanSpace-thumbnail-"

    private let importer: any FurnitureModelImporting
    private let thumbnailRenderer: any FurnitureThumbnailRendering
    private let catalogStore: any CatalogStoring
    private let temporaryDirectory: URL
    private let maxSourceFileBytes: Int

    public init(
        importer: any FurnitureModelImporting,
        thumbnailRenderer: any FurnitureThumbnailRendering,
        catalogStore: any CatalogStoring
    ) {
        self.init(
            importer: importer,
            thumbnailRenderer: thumbnailRenderer,
            catalogStore: catalogStore,
            temporaryDirectory: FileManager.default.temporaryDirectory,
            maxSourceFileBytes: FurnitureModelLimits.maxSourceFileBytes
        )
    }

    /// Test seam: a private temp folder and a smaller source limit.
    init(
        importer: any FurnitureModelImporting,
        thumbnailRenderer: any FurnitureThumbnailRendering,
        catalogStore: any CatalogStoring,
        temporaryDirectory: URL,
        maxSourceFileBytes: Int
    ) {
        self.importer = importer
        self.thumbnailRenderer = thumbnailRenderer
        self.catalogStore = catalogStore
        self.temporaryDirectory = temporaryDirectory
        self.maxSourceFileBytes = maxSourceFileBytes
    }

    public var supportedFileExtensions: [String] { importer.supportedFileExtensions }

    public func measure(sourceURL: URL, orientation: ModelOrientation) async throws -> FurnitureModelMeasurement {
        try Task.checkCancellation()
        let mesh = try await loadSource(sourceURL)
        try Task.checkCancellation()
        guard let bounds = mesh.boundingBox else { throw FurnitureModelError.degenerateModel }
        let size = try FurnitureModelNormalizer.measuredSize(sourceBounds: bounds, orientation: orientation)
        return FurnitureModelMeasurement(size: size, triangleCount: mesh.triangleCount)
    }

    public func buildModel(_ request: FurnitureModelRequest, forItemID itemID: UUID) async throws -> FurnitureModelResult {
        try Task.checkCancellation()
        let mesh = try await loadSource(request.sourceURL)
        try Task.checkCancellation()

        guard let bounds = mesh.boundingBox else { throw FurnitureModelError.degenerateModel }
        let normalization = try FurnitureModelNormalizer.normalization(
            sourceBounds: bounds,
            orientation: request.orientation,
            targetSize: request.targetSize,
            targetFront: request.targetFront
        )
        let budget = Swift.max(request.triangleBudget, Self.minimumTriangleBudget)
        let plan = try await makeWritePlan(mesh: mesh, normalization: normalization, budget: budget)
        try Task.checkCancellation()

        let installed = try await writeAndInstall(plan, request: request, itemID: itemID)
        do {
            try Task.checkCancellation()
            let thumbnailPath = try await installThumbnail(modelPath: installed.modelPath, itemID: itemID)
            try Task.checkCancellation()
            return FurnitureModelResult(
                modelPath: installed.modelPath,
                thumbnailPath: thumbnailPath,
                size: normalization.size,
                triangleCount: plan.triangleCount,
                wasSimplified: plan.simplifiedMesh != nil
            )
        } catch {
            if !installed.itemFolderExisted {
                await removeItemFolder(itemID)
            }
            throw error
        }
    }

    // MARK: - Stages

    /// What stage 3 writes: the source with a transform, or a simplified mesh.
    private struct WritePlan: Sendable {
        var transform: simd_float4x4
        /// Normalised, decimated and refitted; `nil` for the textured path.
        var simplifiedMesh: Mesh?
        var triangleCount: Int
    }

    private struct InstalledModel: Sendable {
        var modelPath: String
        /// Whether `<itemId>/` existed before this build installed anything.
        var itemFolderExisted: Bool
    }

    /// Checks the extension and the size of `url`, then loads its mesh.
    /// - Throws: `FurnitureModelError.unsupportedFile`, `.sourceTooLarge`, `.readFailed`,
    ///   or the importer's `MeshError`.
    private func loadSource(_ url: URL) async throws -> Mesh {
        let name = url.lastPathComponent
        let fileExtension = url.pathExtension.lowercased()
        guard importer.supportedFileExtensions.contains(fileExtension) else {
            throw FurnitureModelError.unsupportedFile(name)
        }
        let loader = importer
        let limit = maxSourceFileBytes
        return try await BlockingWork.run {
            let size: Int
            do {
                let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard values.isRegularFile == true, let fileSize = values.fileSize else {
                    throw FurnitureModelError.readFailed("“\(name)” is not a file.")
                }
                size = fileSize
            } catch let error as FurnitureModelError {
                throw error
            } catch {
                throw FurnitureModelError.readFailed("“\(name)” does not exist or can't be opened.")
            }
            guard size <= limit else { throw FurnitureModelError.sourceTooLarge }
            return try loader.loadMesh(from: url)
        }
    }

    /// Decides between the textured and the simplified path. Decimation is CPU-bound and
    /// can take a while for a large mesh, so it runs off the cooperative pool as well.
    private func makeWritePlan(
        mesh: Mesh,
        normalization: FurnitureModelNormalizer.Normalization,
        budget: Int
    ) async throws -> WritePlan {
        guard mesh.triangleCount > budget else {
            return WritePlan(transform: normalization.matrix, simplifiedMesh: nil, triangleCount: mesh.triangleCount)
        }
        let simplified = try await BlockingWork.run {
            try Self.simplified(mesh, normalization: normalization, budget: budget)
        }
        return WritePlan(transform: normalization.matrix, simplifiedMesh: simplified, triangleCount: simplified.triangleCount)
    }

    /// Normalises, decimates and fits the result to the exact target box again
    /// (clustering can pull the bounding box in by up to one cell).
    static func simplified(
        _ mesh: Mesh,
        normalization: FurnitureModelNormalizer.Normalization,
        budget: Int
    ) throws -> Mesh {
        let normalized = FurnitureModelNormalizer.apply(normalization, to: mesh)
        let decimated = MeshDecimator.decimate(normalized, maxTriangles: budget)
        guard !decimated.isEmpty, let bounds = decimated.boundingBox else {
            throw FurnitureModelError.degenerateModel
        }
        let refit = try FurnitureModelNormalizer.normalization(
            sourceBounds: bounds,
            orientation: .identity,
            targetSize: normalization.size,
            targetFront: .positiveZ
        )
        return FurnitureModelNormalizer.apply(refit, to: decimated)
    }

    /// Writes the model into a unique temp file, installs it and deletes the temp file.
    private func writeAndInstall(
        _ plan: WritePlan,
        request: FurnitureModelRequest,
        itemID: UUID
    ) async throws -> InstalledModel {
        let writer = importer
        let store = catalogStore
        let temporaryURL = temporaryDirectory.appending(
            path: "\(Self.temporaryModelFilePrefix)\(UUID().uuidString).usdz",
            directoryHint: .notDirectory
        )
        let sourceURL = request.sourceURL
        let color = request.fallbackColor
        return try await BlockingWork.run {
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            if let mesh = plan.simplifiedMesh {
                try writer.writeModel(mesh, color: color, to: temporaryURL)
            } else {
                try writer.writeTransformedModel(from: sourceURL, transform: plan.transform, to: temporaryURL)
            }
            let folder = CatalogLayout.itemDirectory(for: itemID, inCatalog: store.catalogDirectory)
            let folderExisted = FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
            let path = try store.installModel(from: temporaryURL, forItemID: itemID)
            return InstalledModel(modelPath: path, itemFolderExisted: folderExisted)
        }
    }

    /// Renders and installs the thumbnail. `nil` when it could not be made; rethrows
    /// only `CancellationError`.
    private func installThumbnail(modelPath: String, itemID: UUID) async throws -> String? {
        guard let modelURL = CatalogLayout.resolve(relativePath: modelPath, inCatalog: catalogStore.catalogDirectory) else {
            return nil
        }
        let temporaryURL = temporaryDirectory.appending(
            path: "\(Self.temporaryThumbnailFilePrefix)\(UUID().uuidString).jpg",
            directoryHint: .notDirectory
        )
        do {
            try await thumbnailRenderer.renderThumbnail(
                ofModelAt: modelURL,
                to: temporaryURL,
                maxPixelSize: FurnitureModelLimits.thumbnailMaxPixelSize
            )
        } catch is CancellationError {
            await removeTemporaryFile(temporaryURL)
            throw CancellationError()
        } catch {
            await removeTemporaryFile(temporaryURL)
            return nil
        }
        if Task.isCancelled {
            await removeTemporaryFile(temporaryURL)
            throw CancellationError()
        }
        let store = catalogStore
        return try? await BlockingWork.run {
            defer { try? FileManager.default.removeItem(at: temporaryURL) }
            return try store.installThumbnail(from: temporaryURL, forItemID: itemID)
        }
    }

    private func removeTemporaryFile(_ url: URL) async {
        _ = try? await BlockingWork.run {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func removeItemFolder(_ itemID: UUID) async {
        let store = catalogStore
        _ = try? await BlockingWork.run {
            try? store.removeFiles(forItemID: itemID)
        }
    }
}
