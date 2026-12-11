import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced
// (Mesh.cube, FurnitureColor).
import ScanSpaceKit
@testable import ScanSpace

/// Loads real USDZ files written by the importer (hosted in the app, Simulator).
@MainActor
@Suite("FurnitureModelNodeCache")
struct FurnitureModelNodeCacheTests {
    let catalog: URL

    init() throws {
        catalog = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceModelCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private func modelCacheTestsRemoveCatalog() {
        try? FileManager.default.removeItem(at: catalog)
    }

    /// Writes a unit cube as `<item>/model.usdz` and returns its relative path.
    private func modelCacheTestsWriteCube(item: String = "item") throws -> String {
        let folder = catalog.appending(path: item, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "model.usdz", directoryHint: .notDirectory)
        try SceneKitFurnitureModelImporter().writeModel(
            Mesh.cube(edge: 1, center: SIMD3<Float>(0, 0.5, 0)),
            color: FurnitureColor(red: 0.3, green: 0.5, blue: 0.7),
            to: url
        )
        return "\(item)/model.usdz"
    }

    /// Triangles of the loaded clone (0 when nothing loaded), so only an `Int` crosses
    /// the child tasks.
    private func modelCacheTestsTriangles(_ cache: FurnitureModelNodeCache, path: String) async -> Int {
        guard let node = await cache.node(forRelativePath: path, inCatalog: catalog) else { return 0 }
        return SceneKitTriangleEstimate.triangles(in: node)
    }

    // MARK: Tests

    @Test("a loaded model is cached and handed out as clones")
    func cachedAfterLoad() async throws {
        defer { modelCacheTestsRemoveCatalog() }
        let path = try modelCacheTestsWriteCube()
        let cache = FurnitureModelNodeCache(performance: NoopPerformanceRecorder())
        guard case .needsLoading = cache.lookup(relativePath: path, inCatalog: catalog) else {
            Issue.record("A new file needs loading")
            return
        }

        let triangles = await modelCacheTestsTriangles(cache, path: path)

        #expect(triangles > 0)
        #expect(cache.count == 1)
        guard case .loaded(let clone) = cache.lookup(relativePath: path, inCatalog: catalog) else {
            Issue.record("The model is cached after loading")
            return
        }
        #expect(SceneKitTriangleEstimate.triangles(in: clone) == triangles)
        cache.removeAll()
        #expect(cache.count == 0)
    }

    @Test("callers waiting for one load all get the model, even when it is too large to keep")
    func concurrentCallersShareOnePrototype() async throws {
        defer { modelCacheTestsRemoveCatalog() }
        let path = try modelCacheTestsWriteCube()
        // A budget of one triangle: the cube is never kept.
        let cache = FurnitureModelNodeCache(maximumTriangles: 1, performance: NoopPerformanceRecorder())

        async let first = modelCacheTestsTriangles(cache, path: path)
        async let second = modelCacheTestsTriangles(cache, path: path)
        let counts = await [first, second]

        #expect(counts[0] > 0)
        #expect(counts[1] == counts[0], "The second caller does not get an emptied scene")
        #expect(cache.count == 0)
    }

    @Test("an unsafe path or a missing file is unavailable")
    func unavailablePaths() async {
        defer { modelCacheTestsRemoveCatalog() }
        let cache = FurnitureModelNodeCache(performance: NoopPerformanceRecorder())
        for path in ["../escape/model.usdz", "/absolute/model.usdz", "missing/model.usdz"] {
            guard case .unavailable = cache.lookup(relativePath: path, inCatalog: catalog) else {
                Issue.record("\(path) should be unavailable")
                continue
            }
            let node = await cache.node(forRelativePath: path, inCatalog: catalog)
            #expect(node == nil)
        }
    }
}
