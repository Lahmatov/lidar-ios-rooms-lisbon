#if canImport(ModelIO)
import Foundation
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

    @Test func uppercaseExtensionIsAccepted() throws {
        let url = temp.url.appending(path: "CUBE.OBJ", directoryHint: .notDirectory)
        try OBJWriter.data(for: .cube()).write(to: url)
        #expect(try loader.loadMesh(from: url).triangleCount == 12)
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

    @Test func objWithoutFacesThrowsEmpty() throws {
        let url = temp.url.appending(path: "points.obj", directoryHint: .notDirectory)
        try Data("# no faces\nv 0 0 0\nv 1 0 0\n".utf8).write(to: url)
        #expect(throws: MeshError.empty) {
            _ = try loader.loadMesh(from: url)
        }
    }
}
#endif
