#if canImport(ModelIO)
import Foundation
import ModelIO
import simd
import Testing
@testable import ScanSpaceKit

@Suite("ModelIOMeshLoader")
struct ModelIOMeshLoaderTests {
    let temp: TemporaryDirectory
    let loader = ModelIOMeshLoader()

    init() throws {
        temp = try TemporaryDirectory()
    }

    @Test func loadsOBJWrittenByOBJWriter() throws {
        let cube = Mesh.cube(edge: 0.05, center: SIMD3(0.1, 0.2, -0.3))
        let url = temp.url.appending(path: "cube.obj", directoryHint: .notDirectory)
        try OBJWriter.data(for: cube).write(to: url)

        let loaded = try loader.loadMesh(from: url)
        try loaded.validate()
        // ModelIO may re-index vertices, so only geometry-level facts are compared.
        #expect(loaded.triangleCount == 12)
        let expected = try #require(cube.boundingBox)
        let bounds = try #require(loaded.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, expected.min, tolerance: 1e-6))
        #expect(MeshTestSupport.approxEqual(bounds.max, expected.max, tolerance: 1e-6))
        #expect(abs(MeshTestSupport.signedVolume(loaded)) > 0)
    }

    // NOTE: No test for upper-case extensions (`CUBE.OBJ`): the loader lower-cases only for
    // `canImportFileExtension`, and whether `MDLAsset(url:)` itself accepts them is not verified.

    @Test func mergesSeveralMeshesWithVertexOffsets() throws {
        // Two OBJ objects; OBJ indices are global, so the second object's faces refer to
        // vertices 9...16. Whether ModelIO returns one mesh or two, the result must be both cubes.
        let parts = [
            Mesh.cube(edge: 0.02, center: SIMD3(-0.1, 0, 0)),
            Mesh.cube(edge: 0.02, center: SIMD3(0.1, 0.05, 0)),
        ]
        var text = ""
        var offset = 0
        for (index, part) in parts.enumerated() {
            text += "o part\(index)\n"
            for p in part.positions { text += "v \(p.x) \(p.y) \(p.z)\n" }
            var corner = 0
            while corner + 2 < part.indices.count {
                let a = Int(part.indices[corner]) + 1 + offset
                let b = Int(part.indices[corner + 1]) + 1 + offset
                let c = Int(part.indices[corner + 2]) + 1 + offset
                text += "f \(a) \(b) \(c)\n"
                corner += 3
            }
            offset += part.vertexCount
        }
        let url = temp.url.appending(path: "two-cubes.obj", directoryHint: .notDirectory)
        try Data(text.utf8).write(to: url)

        let loaded = try loader.loadMesh(from: url)
        try loaded.validate()
        #expect(loaded.triangleCount == 24)
        let bounds = try #require(loaded.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, SIMD3(-0.11, -0.01, -0.01), tolerance: 1e-5))
        #expect(MeshTestSupport.approxEqual(bounds.max, SIMD3(0.11, 0.06, 0.01), tolerance: 1e-5))
    }

    // NOTE: Assumes ModelIO's USD importer returns triangle submeshes for a triangulated box,
    // as it does for Object Capture USDZ files (the production path).
    @Test(.enabled(if: MDLAsset.canExportFileExtension("usda")))
    func loadsUSDExportedByModelIO() throws {
        let allocator = MDLMeshBufferDataAllocator()
        let box = MDLMesh(
            boxWithExtent: SIMD3<Float>(0.1, 0.2, 0.3),
            segments: SIMD3<UInt32>(1, 1, 1),
            inwardNormals: false,
            geometryType: .triangles,
            allocator: allocator
        )
        let asset = MDLAsset(bufferAllocator: allocator)
        asset.add(box)
        let url = temp.url.appending(path: "box.usda", directoryHint: .notDirectory)
        try asset.export(to: url)

        let loaded = try loader.loadMesh(from: url)
        try loaded.validate()
        #expect(loaded.triangleCount == 12)
        let bounds = try #require(loaded.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, SIMD3(-0.05, -0.1, -0.15), tolerance: 1e-5))
        #expect(MeshTestSupport.approxEqual(bounds.max, SIMD3(0.05, 0.1, 0.15), tolerance: 1e-5))
    }

    @Test(.enabled(if: MDLAsset.canImportFileExtension("stl")))
    func loadsBinarySTLWrittenBySTLWriter() throws {
        let cube = Mesh.cube(edge: 0.04, center: SIMD3(0, 0.02, 0))
        let url = temp.url.appending(path: "cube.stl", directoryHint: .notDirectory)
        try STLWriter.binaryData(for: cube).write(to: url)

        let loaded = try loader.loadMesh(from: url)
        #expect(loaded.triangleCount == 12)
        let expected = try #require(cube.boundingBox)
        let bounds = try #require(loaded.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, expected.min, tolerance: 1e-6))
        #expect(MeshTestSupport.approxEqual(bounds.max, expected.max, tolerance: 1e-6))
    }

    @Test func unsupportedExtensionThrowsUnsupportedFile() throws {
        let url = temp.url.appending(path: "points.xyz", directoryHint: .notDirectory)
        try Data("0 0 0\n".utf8).write(to: url)
        #expect(throws: MeshError.unsupportedFile("points.xyz")) {
            _ = try loader.loadMesh(from: url)
        }
    }

    @Test func missingFileThrowsLoadFailed() {
        let url = temp.url.appending(path: "missing.usdz", directoryHint: .notDirectory)
        MeshTestSupport.expectMeshError("loadFailed", matches: {
            if case .loadFailed(_) = $0 { return true }
            return false
        }) {
            _ = try loader.loadMesh(from: url)
        }
    }

    // MARK: Size limits

    private func writeTwoCubesOBJ() throws -> URL {
        // Two OBJ objects so the running totals across several meshes are exercised
        // whether ModelIO returns one mesh or two.
        let parts = [
            Mesh.cube(edge: 0.02, center: SIMD3(-0.1, 0, 0)),
            Mesh.cube(edge: 0.02, center: SIMD3(0.1, 0, 0)),
        ]
        var text = ""
        var offset = 0
        for (index, part) in parts.enumerated() {
            text += "o part\(index)\n"
            for p in part.positions { text += "v \(p.x) \(p.y) \(p.z)\n" }
            var corner = 0
            while corner + 2 < part.indices.count {
                let a = Int(part.indices[corner]) + 1 + offset
                let b = Int(part.indices[corner + 1]) + 1 + offset
                let c = Int(part.indices[corner + 2]) + 1 + offset
                text += "f \(a) \(b) \(c)\n"
                corner += 3
            }
            offset += part.vertexCount
        }
        let url = temp.url.appending(path: "limits.obj", directoryHint: .notDirectory)
        try Data(text.utf8).write(to: url)
        return url
    }

    @Test func fileAtTheLimitsLoads() throws {
        let url = try writeTwoCubesOBJ()
        // ModelIO may re-index vertices, so the limits are taken from an unlimited load.
        let reference = try loader.loadMesh(from: url)
        let limited = ModelIOMeshLoader(maxTriangles: reference.triangleCount, maxVertices: reference.vertexCount)
        let loaded = try limited.loadMesh(from: url)
        #expect(loaded.triangleCount == 24)
        #expect(loaded.vertexCount == reference.vertexCount)
    }

    @Test func fileAboveTheTriangleLimitThrowsTooLarge() throws {
        let url = try writeTwoCubesOBJ()
        let limited = ModelIOMeshLoader(maxTriangles: 23, maxVertices: Mesh.maxVertices)
        #expect(throws: MeshError.loadFailed("The model is too large to open or export.")) {
            _ = try limited.loadMesh(from: url)
        }
    }

    @Test func fileAboveTheVertexLimitThrowsTooLarge() throws {
        let url = try writeTwoCubesOBJ()
        let reference = try loader.loadMesh(from: url)
        let limited = ModelIOMeshLoader(maxTriangles: Mesh.maxTriangles, maxVertices: reference.vertexCount - 1)
        #expect(throws: Mesh.tooLargeError) {
            _ = try limited.loadMesh(from: url)
        }
    }

    @Test func objWithoutFacesThrowsEmpty() throws {
        let url = temp.url.appending(path: "points.obj", directoryHint: .notDirectory)
        try Data("# no faces\nv 0 0 0\nv 1 0 0\n".utf8).write(to: url)
        #expect(throws: MeshError.empty) {
            _ = try loader.loadMesh(from: url)
        }
    }
}
#endif
