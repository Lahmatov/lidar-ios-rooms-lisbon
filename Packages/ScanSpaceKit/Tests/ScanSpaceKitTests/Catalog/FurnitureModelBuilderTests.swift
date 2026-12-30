import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Furniture model builder")
struct FurnitureModelBuilderTests {
    private let sourceFolder: TemporaryDirectory
    private let scratchFolder: TemporaryDirectory
    private let sourceURL: URL
    private let itemID = UUID()
    private let target = FurnitureSize(widthCm: 80, depthCm: 60, heightCm: 120)

    init() throws {
        sourceFolder = try TemporaryDirectory()
        scratchFolder = try TemporaryDirectory()
        sourceURL = sourceFolder.url.appending(path: "chair.usdz", directoryHint: .notDirectory)
        try Data("source model".utf8).write(to: sourceURL)
    }

    // MARK: Helpers

    private func makeBuilder(
        importer: ModelFakeImporter = ModelFakeImporter(),
        renderer: any FurnitureThumbnailRendering = ModelFakeThumbnailRenderer(),
        store: FurnitureFakeCatalogStore = FurnitureFakeCatalogStore(),
        maxSourceFileBytes: Int = FurnitureModelLimits.maxSourceFileBytes
    ) -> FurnitureModelBuilder {
        FurnitureModelBuilder(
            importer: importer,
            thumbnailRenderer: renderer,
            catalogStore: store,
            temporaryDirectory: scratchFolder.url,
            maxSourceFileBytes: maxSourceFileBytes
        )
    }

    private func scratchContents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: scratchFolder.url.path(percentEncoded: false))
    }

    private func writeSource(named name: String) throws -> URL {
        let url = sourceFolder.url.appending(path: name, directoryHint: .notDirectory)
        try Data("source model".utf8).write(to: url)
        return url
    }

    private static func modelBounds(_ mesh: Mesh) throws -> BoundingBox {
        try #require(mesh.boundingBox)
    }

    // MARK: measure

    @Test func measureReportsOrientedSizeAndTriangleCount() async throws {
        let importer = ModelFakeImporter(mesh: MeshTestSupport.box(size: SIMD3<Float>(0.5, 0.8, 0.3)))
        let builder = makeBuilder(importer: importer)

        let measurement = try await builder.measure(sourceURL: sourceURL, orientation: ModelOrientation(up: .positiveZ))

        #expect(abs(measurement.size.widthCm - 50) < 1e-3)
        #expect(abs(measurement.size.heightCm - 30) < 1e-3)
        #expect(abs(measurement.size.depthCm - 80) < 1e-3)
        #expect(measurement.triangleCount == 12)
        #expect(importer.snapshot.loadedURLs == [sourceURL])
    }

    @Test func measureRejectsAnUnsupportedExtension() async throws {
        let importer = ModelFakeImporter()
        let builder = makeBuilder(importer: importer)
        let url = try writeSource(named: "chair.fbx")

        await #expect(throws: FurnitureModelError.unsupportedFile("chair.fbx")) {
            _ = try await builder.measure(sourceURL: url, orientation: .identity)
        }
        #expect(importer.snapshot.loadedURLs.isEmpty)
    }

    @Test func extensionIsMatchedWithoutCase() async throws {
        let builder = makeBuilder()
        let url = try writeSource(named: "CHAIR.GLB")
        let measurement = try await builder.measure(sourceURL: url, orientation: .identity)
        #expect(measurement.triangleCount == 12)
    }

    @Test func measureRejectsATooLargeSource() async throws {
        let importer = ModelFakeImporter()
        let builder = makeBuilder(importer: importer, maxSourceFileBytes: 4)

        await #expect(throws: FurnitureModelError.sourceTooLarge) {
            _ = try await builder.measure(sourceURL: sourceURL, orientation: .identity)
        }
        #expect(importer.snapshot.loadedURLs.isEmpty)
    }

    @Test func measureOfAMissingFileFailsToRead() async {
        let builder = makeBuilder()
        let missing = sourceFolder.url.appending(path: "gone.obj", directoryHint: .notDirectory)
        do {
            _ = try await builder.measure(sourceURL: missing, orientation: .identity)
            Issue.record("Expected readFailed")
        } catch let error as FurnitureModelError {
            guard case .readFailed = error else {
                Issue.record("Expected readFailed, got \(error)")
                return
            }
        } catch {
            Issue.record("Expected readFailed, got \(error)")
        }
    }

    @Test func measurePassesLoaderErrorsThrough() async {
        let importer = ModelFakeImporter()
        importer.update { $0.mesh = .failure(MeshError.empty) }
        let builder = makeBuilder(importer: importer)
        await #expect(throws: MeshError.empty) {
            _ = try await builder.measure(sourceURL: sourceURL, orientation: .identity)
        }
    }

    @Test func measureOfAFlatModelIsDegenerate() async {
        let flat = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)], indices: [0, 2, 1])
        let builder = makeBuilder(importer: ModelFakeImporter(mesh: flat))
        await #expect(throws: FurnitureModelError.degenerateModel) {
            _ = try await builder.measure(sourceURL: sourceURL, orientation: .identity)
        }
    }

    // MARK: build: textured path

    @Test func smallModelKeepsTexturesThroughTheTransformedWrite() async throws {
        let importer = ModelFakeImporter(mesh: Mesh.cube(edge: 1, center: SIMD3<Float>(3, 4, 5)))
        let renderer = ModelFakeThumbnailRenderer()
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, renderer: renderer, store: store)
        let request = FurnitureModelRequest(sourceURL: sourceURL, targetSize: target, targetFront: .positiveX)

        let result = try await builder.buildModel(request, forItemID: itemID)

        #expect(result.modelPath == CatalogLayout.modelRelativePath(for: itemID))
        #expect(result.thumbnailPath == CatalogLayout.thumbnailRelativePath(for: itemID))
        #expect(result.size == target)
        #expect(result.triangleCount == 12)
        #expect(!result.wasSimplified)

        let snapshot = importer.snapshot
        #expect(snapshot.meshWrites.isEmpty)
        let write = try #require(snapshot.transformedWrites.first)
        #expect(snapshot.transformedWrites.count == 1)
        #expect(write.sourceURL == sourceURL)
        #expect(write.outputURL.pathExtension == "usdz")
        let expected = try FurnitureModelNormalizer.normalization(
            sourceBounds: try #require(Mesh.cube(edge: 1, center: SIMD3<Float>(3, 4, 5)).boundingBox),
            orientation: .identity,
            targetSize: target,
            targetFront: .positiveX
        )
        #expect(write.transform.columns.0 == expected.matrix.columns.0)
        #expect(write.transform.columns.1 == expected.matrix.columns.1)
        #expect(write.transform.columns.2 == expected.matrix.columns.2)
        #expect(write.transform.columns.3 == expected.matrix.columns.3)

        let storeState = store.snapshot
        #expect(storeState.installedModelIDs == [itemID])
        #expect(storeState.installedThumbnailIDs == [itemID])
        #expect(storeState.savedItems.isEmpty, "The builder never touches catalog.json")
        #expect(storeState.removedFileIDs.isEmpty)

        let call = try #require(renderer.calls.first)
        let installedModel = try #require(
            CatalogLayout.resolve(relativePath: result.modelPath, inCatalog: store.catalogDirectory)
        )
        #expect(call.modelURL == installedModel, "The thumbnail is rendered from the installed model")
        #expect(call.maxPixelSize == FurnitureModelLimits.thumbnailMaxPixelSize)
        #expect(try scratchContents().isEmpty, "Temp files are removed")
    }

    @Test func measuredSizeIsKeptWithoutATarget() async throws {
        let importer = ModelFakeImporter(mesh: MeshTestSupport.box(size: SIMD3<Float>(0.4, 0.9, 0.5)))
        let builder = makeBuilder(importer: importer)

        let result = try await builder.buildModel(FurnitureModelRequest(sourceURL: sourceURL), forItemID: itemID)

        #expect(abs(result.size.widthCm - 40) < 1e-3)
        #expect(abs(result.size.heightCm - 90) < 1e-3)
        #expect(abs(result.size.depthCm - 50) < 1e-3)
        let write = try #require(importer.snapshot.transformedWrites.first)
        // No scale: the linear part is the identity.
        #expect(write.transform.columns.0 == SIMD4<Float>(1, 0, 0, 0))
        #expect(write.transform.columns.1 == SIMD4<Float>(0, 1, 0, 0))
        #expect(write.transform.columns.2 == SIMD4<Float>(0, 0, 1, 0))
        // Floor snapping: the box spans y −0.45…0.45.
        #expect(abs(write.transform.columns.3.y - 0.45) < 1e-6)
    }

    // MARK: build: simplified path

    @Test func heavyModelIsSimplifiedToTheBudgetAndExactSize() async throws {
        let sphere = MeshDecimatorTests.modelSphere(radius: 0.7, stacks: 40, slices: 60, center: SIMD3<Float>(1, 1, 1))
        #expect(sphere.triangleCount > 500)
        let importer = ModelFakeImporter(mesh: sphere)
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, store: store)
        let color = FurnitureColor(red: 0.1, green: 0.2, blue: 0.3)
        let request = FurnitureModelRequest(
            sourceURL: sourceURL,
            targetSize: target,
            fallbackColor: color,
            triangleBudget: 500
        )

        let result = try await builder.buildModel(request, forItemID: itemID)

        #expect(result.wasSimplified)
        #expect(result.triangleCount <= 500)
        let snapshot = importer.snapshot
        #expect(snapshot.transformedWrites.isEmpty)
        let write = try #require(snapshot.meshWrites.first)
        #expect(write.color == color)
        #expect(write.mesh.triangleCount == result.triangleCount)
        try write.mesh.validate()
        let bounds = try Self.modelBounds(write.mesh)
        #expect(MeshTestSupport.approxEqual(bounds.size, SIMD3<Float>(0.8, 1.2, 0.6), tolerance: 1e-5))
        #expect(MeshTestSupport.approxEqual(bounds.min.y, 0, tolerance: 1e-6))
        #expect(MeshTestSupport.approxEqual(bounds.center.x, 0, tolerance: 1e-5))
        #expect(MeshTestSupport.approxEqual(bounds.center.z, 0, tolerance: 1e-5))
        #expect(store.snapshot.installedModelIDs == [itemID])
        #expect(try scratchContents().isEmpty)
    }

    // MARK: build: failures

    @Test func unsupportedExtensionInstallsNothing() async throws {
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(store: store)
        let url = try writeSource(named: "chair.blend")

        await #expect(throws: FurnitureModelError.unsupportedFile("chair.blend")) {
            _ = try await builder.buildModel(FurnitureModelRequest(sourceURL: url), forItemID: itemID)
        }
        #expect(store.snapshot.installedModelIDs.isEmpty)
    }

    @Test func tooLargeSourceInstallsNothing() async throws {
        let importer = ModelFakeImporter()
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, store: store, maxSourceFileBytes: 4)

        await #expect(throws: FurnitureModelError.sourceTooLarge) {
            _ = try await builder.buildModel(FurnitureModelRequest(sourceURL: sourceURL), forItemID: itemID)
        }
        #expect(importer.snapshot.loadedURLs.isEmpty)
        #expect(store.snapshot.installedModelIDs.isEmpty)
    }

    @Test func invalidTargetSizeInstallsNothing() async throws {
        let importer = ModelFakeImporter()
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, store: store)
        let request = FurnitureModelRequest(
            sourceURL: sourceURL,
            targetSize: FurnitureSize(widthCm: 0, depthCm: 10, heightCm: 10)
        )

        await #expect(throws: FurnitureModelError.invalidTargetSize) {
            _ = try await builder.buildModel(request, forItemID: itemID)
        }
        #expect(importer.snapshot.transformedWrites.isEmpty)
        #expect(store.snapshot.installedModelIDs.isEmpty)
    }

    @Test func thumbnailFailureIsNotFatal() async throws {
        let renderer = ModelFakeThumbnailRenderer(error: FurnitureModelError.writeFailed("no GPU"))
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(renderer: renderer, store: store)

        let result = try await builder.buildModel(
            FurnitureModelRequest(sourceURL: sourceURL, targetSize: target),
            forItemID: itemID
        )

        #expect(result.thumbnailPath == nil)
        #expect(result.modelPath == CatalogLayout.modelRelativePath(for: itemID))
        #expect(store.snapshot.installedModelIDs == [itemID])
        #expect(store.snapshot.installedThumbnailIDs.isEmpty)
        #expect(store.snapshot.removedFileIDs.isEmpty)
        #expect(try scratchContents().isEmpty)
    }

    @Test func installFailureCleansUp() async throws {
        let renderer = ModelFakeThumbnailRenderer()
        let store = FurnitureFakeCatalogStore()
        store.update { $0.installError = .writeFailed("disk full") }
        let builder = makeBuilder(renderer: renderer, store: store)

        await #expect(throws: CatalogError.writeFailed("disk full")) {
            _ = try await builder.buildModel(FurnitureModelRequest(sourceURL: sourceURL, targetSize: target), forItemID: itemID)
        }
        #expect(renderer.calls.isEmpty)
        #expect(store.snapshot.installedThumbnailIDs.isEmpty)
        #expect(try scratchContents().isEmpty, "The temp model is removed")
    }

    @Test func writeFailureCleansUp() async throws {
        let importer = ModelFakeImporter()
        importer.update { $0.writeError = FurnitureModelError.writeFailed("export failed") }
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, store: store)

        await #expect(throws: FurnitureModelError.writeFailed("export failed")) {
            _ = try await builder.buildModel(FurnitureModelRequest(sourceURL: sourceURL, targetSize: target), forItemID: itemID)
        }
        #expect(store.snapshot.installedModelIDs.isEmpty)
        #expect(try scratchContents().isEmpty)
    }

    @Test func flatModelIsDegenerate() async {
        let flat = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1)], indices: [0, 2, 1])
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: ModelFakeImporter(mesh: flat), store: store)
        await #expect(throws: FurnitureModelError.degenerateModel) {
            _ = try await builder.buildModel(FurnitureModelRequest(sourceURL: sourceURL, targetSize: target), forItemID: itemID)
        }
        #expect(store.snapshot.installedModelIDs.isEmpty)
    }

    // MARK: Cancellation

    @Test func cancelledBeforeStartDoesNothing() async throws {
        let importer = ModelFakeImporter()
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(importer: importer, store: store)
        let request = FurnitureModelRequest(sourceURL: sourceURL, targetSize: target)
        let id = itemID

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await builder.buildModel(request, forItemID: id)
        }

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(importer.snapshot.loadedURLs.isEmpty)
        #expect(store.snapshot.installedModelIDs.isEmpty)
    }

    @Test func cancelledMeasureThrows() async throws {
        let importer = ModelFakeImporter()
        let builder = makeBuilder(importer: importer)
        let url = sourceURL

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await builder.measure(sourceURL: url, orientation: .identity)
        }

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(importer.snapshot.loadedURLs.isEmpty)
    }

    @Test func cancelledDuringThumbnailRemovesTheNewFolder() async throws {
        let renderer = ModelSlowThumbnailRenderer()
        let store = FurnitureFakeCatalogStore()
        let builder = makeBuilder(renderer: renderer, store: store)
        let request = FurnitureModelRequest(sourceURL: sourceURL, targetSize: target)
        let id = itemID

        let task = Task { try await builder.buildModel(request, forItemID: id) }
        var started = renderer.started.makeAsyncIterator()
        _ = await started.next()
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let state = store.snapshot
        #expect(state.installedModelIDs == [itemID])
        #expect(state.removedFileIDs == [itemID], "The folder the build created is removed again")
        #expect(state.installedThumbnailIDs.isEmpty)
        #expect(try scratchContents().isEmpty)
    }

    @Test func cancelledDuringThumbnailKeepsAnExistingFolder() async throws {
        let catalog = try TemporaryDirectory()
        let itemFolder = CatalogLayout.itemDirectory(for: itemID, inCatalog: catalog.url)
        try FileManager.default.createDirectory(at: itemFolder, withIntermediateDirectories: true)
        let renderer = ModelSlowThumbnailRenderer()
        let store = FurnitureFakeCatalogStore(catalogDirectory: catalog.url)
        let builder = makeBuilder(renderer: renderer, store: store)
        let request = FurnitureModelRequest(sourceURL: sourceURL, targetSize: target)
        let id = itemID

        let task = Task { try await builder.buildModel(request, forItemID: id) }
        var started = renderer.started.makeAsyncIterator()
        _ = await started.next()
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(store.snapshot.removedFileIDs.isEmpty, "An older model's folder is left alone")
        #expect(try scratchContents().isEmpty)
    }

    // MARK: Public surface

    @Test func supportedExtensionsComeFromTheImporter() {
        let builder = makeBuilder(importer: ModelFakeImporter(supportedFileExtensions: ["usdz"]))
        #expect(builder.supportedFileExtensions == ["usdz"])
    }

    @Test func publicInitialiserUsesTheDefaults() async throws {
        let builder = FurnitureModelBuilder(
            importer: ModelFakeImporter(),
            thumbnailRenderer: ModelFakeThumbnailRenderer(),
            catalogStore: FurnitureFakeCatalogStore()
        )
        let measurement = try await builder.measure(sourceURL: sourceURL, orientation: .identity)
        #expect(measurement.triangleCount == 12)
    }
}
