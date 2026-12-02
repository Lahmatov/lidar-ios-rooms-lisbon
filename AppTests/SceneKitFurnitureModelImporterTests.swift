import Foundation
import ImageIO
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle; the module is
// importable because ScanSpace's own module depends on it. Only symbols the app also
// uses are referenced (Mesh.cube, FurnitureColor, FurnitureModelError, MeshError).
import ScanSpaceKit
@testable import ScanSpace

/// Runs the real SceneKit / ModelIO / GLTFKit2 code (hosted in the app, Simulator).
@Suite("SceneKitFurnitureModelImporter")
struct SceneKitFurnitureModelImporterTests {
    let root: URL
    let importer = SceneKitFurnitureModelImporter()

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private func removeRoot() {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ name: String) -> URL {
        root.appending(path: name, directoryHint: .notDirectory)
    }

    /// Bounding box computed here, so the test does not depend on more package API.
    private static func bounds(of mesh: Mesh) throws -> (min: SIMD3<Float>, max: SIMD3<Float>) {
        let first = try #require(mesh.positions.first)
        return mesh.positions.reduce((min: first, max: first)) { box, point in
            (min: pointwiseMin(box.min, point), max: pointwiseMax(box.max, point))
        }
    }

    private static func approxEqual(_ a: SIMD3<Float>, _ b: SIMD3<Float>, tolerance: Float = 1e-3) -> Bool {
        abs(a.x - b.x) <= tolerance && abs(a.y - b.y) <= tolerance && abs(a.z - b.z) <= tolerance
    }

    private func fileSize(_ url: URL) throws -> Int {
        try #require(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    }

    /// Writes a unit cube standing on the floor (y 0…1) as USDZ.
    private func writeCube(named name: String = "cube.usdz") throws -> URL {
        let url = file(name)
        let cube = Mesh.cube(edge: 1, center: SIMD3<Float>(0, 0.5, 0))
        try importer.writeModel(cube, color: FurnitureColor(red: 0.2, green: 0.4, blue: 0.6), to: url)
        return url
    }

    /// A glTF file with one triangle (0,0,0) (1,0,0) (0,1,0), buffer as a data URI.
    private func writeTriangleGLTF(named name: String, extraJSON: String = "") throws -> URL {
        var buffer = Data()
        let floats: [Float] = [0, 0, 0, 1, 0, 0, 0, 1, 0]
        for value in floats {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { buffer.append(contentsOf: $0) }
        }
        let indices: [UInt16] = [0, 1, 2, 0] // last entry pads to 4 bytes
        for value in indices {
            withUnsafeBytes(of: value.littleEndian) { buffer.append(contentsOf: $0) }
        }
        let json = """
        {
          "asset": { "version": "2.0" },
          \(extraJSON)
          "scene": 0,
          "scenes": [ { "nodes": [0] } ],
          "nodes": [ { "mesh": 0 } ],
          "meshes": [ { "primitives": [ { "attributes": { "POSITION": 0 }, "indices": 1 } ] } ],
          "buffers": [ {
            "byteLength": \(buffer.count),
            "uri": "data:application/octet-stream;base64,\(buffer.base64EncodedString())"
          } ],
          "bufferViews": [
            { "buffer": 0, "byteOffset": 0, "byteLength": 36, "target": 34962 },
            { "buffer": 0, "byteOffset": 36, "byteLength": 6, "target": 34963 }
          ],
          "accessors": [
            { "bufferView": 0, "componentType": 5126, "count": 3, "type": "VEC3",
              "min": [0, 0, 0], "max": [1, 1, 0] },
            { "bufferView": 1, "componentType": 5123, "count": 3, "type": "SCALAR" }
          ]
        }
        """
        let url = file(name)
        try Data(json.utf8).write(to: url)
        return url
    }

    // MARK: Tests

    @Test func supportsTheCatalogExtensions() {
        #expect(importer.supportedFileExtensions == ["usdz", "obj", "glb", "gltf"])
    }

    @Test func writeModelThenLoadMeshRoundTrips() throws {
        defer { removeRoot() }
        let url = try writeCube()

        #expect(try fileSize(url) > 0)
        let mesh = try importer.loadMesh(from: url)
        #expect(mesh.triangleCount == 12)
        let box = try Self.bounds(of: mesh)
        #expect(Self.approxEqual(box.min, SIMD3<Float>(-0.5, 0, -0.5)), "min \(box.min)")
        #expect(Self.approxEqual(box.max, SIMD3<Float>(0.5, 1, 0.5)), "max \(box.max)")
    }

    @Test func writeTransformedModelAppliesScaleAndTranslation() throws {
        defer { removeRoot() }
        let source = try writeCube()
        let output = file("transformed.usdz")
        let transform = simd_float4x4(columns: (
            SIMD4<Float>(2, 0, 0, 0),
            SIMD4<Float>(0, 3, 0, 0),
            SIMD4<Float>(0, 0, 4, 0),
            SIMD4<Float>(1, 0, -1, 1)
        ))

        try importer.writeTransformedModel(from: source, transform: transform, to: output)

        let mesh = try importer.loadMesh(from: output)
        let box = try Self.bounds(of: mesh)
        #expect(Self.approxEqual(box.min, SIMD3<Float>(0, 0, -3)), "min \(box.min)")
        #expect(Self.approxEqual(box.max, SIMD3<Float>(2, 3, 1)), "max \(box.max)")
    }

    @Test func loadsAGLTFTriangle() throws {
        defer { removeRoot() }
        let url = try writeTriangleGLTF(named: "triangle.gltf")

        let mesh = try importer.loadMesh(from: url)

        #expect(mesh.triangleCount == 1)
        let box = try Self.bounds(of: mesh)
        #expect(Self.approxEqual(box.min, SIMD3<Float>(0, 0, 0)), "min \(box.min)")
        #expect(Self.approxEqual(box.max, SIMD3<Float>(1, 1, 0)), "max \(box.max)")
    }

    @Test func gltfCanBeWrittenAsUSDZ() throws {
        defer { removeRoot() }
        let url = try writeTriangleGLTF(named: "triangle.gltf")
        let output = file("triangle.usdz")
        let identity = matrix_identity_float4x4

        try importer.writeTransformedModel(from: url, transform: identity, to: output)

        #expect(try fileSize(output) > 0)
    }

    @Test func dracoCompressedGLTFIsRejectedWithAClearError() throws {
        defer { removeRoot() }
        let url = try writeTriangleGLTF(
            named: "draco.gltf",
            extraJSON: #""extensionsUsed": ["KHR_draco_mesh_compression"], "extensionsRequired": ["KHR_draco_mesh_compression"],"#
        )

        do {
            _ = try importer.loadMesh(from: url)
            Issue.record("Expected readFailed")
        } catch let error as FurnitureModelError {
            guard case .readFailed(let detail) = error else {
                Issue.record("Expected readFailed, got \(error)")
                return
            }
            #expect(detail.contains("Draco"))
        }
    }

    @Test func unsupportedExtensionThrows() throws {
        defer { removeRoot() }
        let url = file("chair.fbx")
        try Data("x".utf8).write(to: url)
        #expect(throws: MeshError.unsupportedFile("chair.fbx")) {
            _ = try importer.loadMesh(from: url)
        }
    }

    @Test func writingAnEmptyMeshFails() {
        defer { removeRoot() }
        let url = file("empty.usdz")
        #expect(throws: FurnitureModelError.self) {
            try importer.writeModel(.empty, color: FurnitureColor(red: 1, green: 1, blue: 1), to: url)
        }
        #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    @Test func writingToANonUSDZURLFails() {
        defer { removeRoot() }
        let url = file("cube.obj")
        #expect(throws: FurnitureModelError.self) {
            try importer.writeModel(Mesh.cube(edge: 1), color: FurnitureColor(red: 1, green: 1, blue: 1), to: url)
        }
    }

    @Test func renderedThumbnailIsAJPEGWithinTheSize() async throws {
        defer { removeRoot() }
        let model = try writeCube()
        let output = file("thumbnail.jpg")

        try await SceneKitFurnitureThumbnailRenderer().renderThumbnail(ofModelAt: model, to: output, maxPixelSize: 128)

        let image = try #require(ModelThumbnailPixelReader.pixelSize(of: output))
        #expect(Swift.max(image.width, image.height) <= 128)
        #expect(image.width > 0 && image.height > 0)
        let names = try FileManager.default.contentsOfDirectory(atPath: root.path(percentEncoded: false))
        #expect(!names.contains { $0.hasPrefix(".thumbnail-") }, "No temp file is left behind")
    }
}

/// Reads an image's pixel size with ImageIO.
private enum ModelThumbnailPixelReader {
    static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return (image.width, image.height)
    }
}
