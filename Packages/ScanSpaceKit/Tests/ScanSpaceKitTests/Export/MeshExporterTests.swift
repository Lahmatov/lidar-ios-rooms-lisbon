import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("MeshExporter")
struct MeshExporterTests {
    let temp: TemporaryDirectory
    let exporter = MeshExporter()

    init() throws {
        temp = try TemporaryDirectory()
    }

    private func isInvalidOptions(_ error: MeshError) -> Bool {
        if case .invalidOptions(_) = error { return true }
        return false
    }

    // MARK: prepare: units, axes, placement

    @Test func boxIsConvertedToMillimetresZUpOnTheBedAndCentred() throws {
        let box = MeshTestSupport.box(size: SIMD3(1, 2, 3), center: SIMD3(5, 7, -2))
        let prepared = try exporter.prepare(box, options: ExportOptions())

        // x stays width, model depth (z) becomes y, model height (y) becomes z.
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres, SIMD3(1000, 3000, 2000), tolerance: 0.01))
        let bounds = try #require(prepared.mesh.boundingBox)
        #expect(bounds.min.z == 0)
        #expect(MeshTestSupport.approxEqual(bounds.center.x, 0, tolerance: 1e-3))
        #expect(MeshTestSupport.approxEqual(bounds.center.y, 0, tolerance: 1e-3))
        #expect(MeshTestSupport.approxEqual(bounds.size, prepared.sizeMillimetres))
        #expect(prepared.flatBase == nil)
        #expect(prepared.mesh.triangleCount == 12)
        #expect(MeshTestSupport.isWatertight(prepared.mesh))
        #expect(MeshTestSupport.signedVolume(prepared.mesh) > 0) // still outward
    }

    @Test(arguments: [
        (Float(0.001), 1.0, Float(1)),
        (0.05, 1.0, 50),
        (1, 1.0, 1000),
        (0.05, 0.5, 25),
        (0.05, 2.0, 100),
        (0.05, 3.0, 100),  // clamped to 200 %
        (0.05, 0.1, 25),   // clamped to 50 %
        (0.05, Double.nan, 50),  // non-finite falls back to 100 %
    ])
    func convertsMetresToMillimetresWithScale(edge: Float, scale: Double, expectedMillimetres: Float) throws {
        let prepared = try exporter.prepare(.cube(edge: edge), options: ExportOptions(scale: scale))
        let tolerance = expectedMillimetres * 1e-4
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres, SIMD3(repeating: expectedMillimetres), tolerance: tolerance))
    }

    @Test func normalsAreRotatedWithTheMesh() throws {
        let prepared = try exporter.prepare(Mesh.cube().withComputedVertexNormals(), options: ExportOptions())
        #expect(prepared.mesh.normals.count == prepared.mesh.vertexCount)
        for (position, normal) in zip(prepared.mesh.positions, prepared.mesh.normals) {
            // The cube is centred on the bed origin at half its height (25 mm).
            #expect(simd_dot(normal, position - SIMD3<Float>(0, 0, 25)) > 0)
        }
    }

    @Test func unreferencedVerticesDoNotAffectTheSize() throws {
        var cube = Mesh.cube(edge: 0.05)
        cube.positions.append(SIMD3(10, 10, 10))
        let prepared = try exporter.prepare(cube, options: ExportOptions())
        #expect(prepared.mesh.vertexCount == 8)
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres, SIMD3(repeating: 50), tolerance: 0.01))
    }

    // MARK: prepare: flat base

    @Test func flatBaseCutsBeforeScaling() throws {
        let options = ExportOptions(scale: 1, flatBaseHeight: 0.01)
        let prepared = try exporter.prepare(.cube(edge: 0.05), options: options)
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres.z, 40, tolerance: 0.01))
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres.x, 50, tolerance: 0.01))
        #expect(prepared.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(prepared.flatBase?.isFullyCapped == true)
        #expect(MeshTestSupport.isWatertight(prepared.mesh))
        let bounds = try #require(prepared.mesh.boundingBox)
        #expect(bounds.min.z == 0)

        let doubled = try exporter.prepare(.cube(edge: 0.05), options: ExportOptions(scale: 2, flatBaseHeight: 0.01))
        #expect(MeshTestSupport.approxEqual(doubled.sizeMillimetres.z, 80, tolerance: 0.02))
    }

    @Test func zeroFlatBaseHeightKeepsTheModel() throws {
        let prepared = try exporter.prepare(.cube(edge: 0.05), options: ExportOptions(flatBaseHeight: 0))
        #expect(prepared.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 0))
        #expect(MeshTestSupport.approxEqual(prepared.sizeMillimetres.z, 50, tolerance: 0.01))
    }

    @Test func flatBaseReportsOpenLoopsOfNonWatertightScans() throws {
        let leaky = MeshTestSupport.cube(edge: 0.05, removingFaces: [1])
        let prepared = try exporter.prepare(leaky, options: ExportOptions(flatBaseHeight: 0.025))
        #expect(prepared.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 1))
    }

    @Test(arguments: [-0.01, 0.05, 1.0, Double.nan, Double.infinity])
    func invalidFlatBaseHeightThrowsInvalidOptions(height: Double) {
        MeshTestSupport.expectMeshError("invalidOptions", matches: isInvalidOptions) {
            _ = try exporter.prepare(.cube(edge: 0.05), options: ExportOptions(flatBaseHeight: height))
        }
    }

    // MARK: prepare: size limits

    @Test func defaultLimitsAreGenerousButBounded() {
        #expect(Mesh.maxTriangles == 5_000_000)
        #expect(Mesh.maxVertices == 5_000_000)
        // Indices are UInt32: every vertex index must stay representable.
        #expect(Mesh.maxVertices < Int(UInt32.max))
        #expect(Mesh.tooLargeError == MeshError.loadFailed("The model is too large to open or export."))
    }

    @Test func meshAtTheLimitsIsExported() throws {
        let limited = MeshExporter(maxTriangles: 12, maxVertices: 8)
        let prepared = try limited.prepare(.cube(edge: 0.05), options: ExportOptions())
        #expect(prepared.mesh.triangleCount == 12)
    }

    @Test func meshAboveTheTriangleLimitThrowsTooLarge() {
        let limited = MeshExporter(maxTriangles: 11, maxVertices: 1_000)
        #expect(throws: Mesh.tooLargeError) {
            _ = try limited.prepare(.cube(edge: 0.05), options: ExportOptions())
        }
    }

    @Test func meshAboveTheVertexLimitThrowsTooLarge() {
        let limited = MeshExporter(maxTriangles: 1_000, maxVertices: 7)
        #expect(throws: Mesh.tooLargeError) {
            _ = try limited.prepare(.cube(edge: 0.05), options: ExportOptions())
        }
    }

    @Test func sizeLimitIsCheckedBeforeValidation() {
        // An oversized mesh is refused as too large even if it is also malformed:
        // the limit check must run before any O(n) work or copy.
        let broken = Mesh(positions: Mesh.cube().positions, indices: Mesh.cube().indices + [0, 1, 99])
        let limited = MeshExporter(maxTriangles: 12, maxVertices: 1_000)
        #expect(throws: Mesh.tooLargeError) {
            _ = try limited.prepare(broken, options: ExportOptions())
        }
    }

    // MARK: prepare: invalid meshes

    @Test func emptyMeshThrowsEmpty() {
        #expect(throws: MeshError.empty) {
            _ = try exporter.prepare(.empty, options: ExportOptions())
        }
    }

    @Test func invalidMeshThrowsInvalidTopology() {
        let broken = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)], indices: [0, 1, 5])
        MeshTestSupport.expectMeshError("invalidTopology", matches: {
            if case .invalidTopology(_) = $0 { return true }
            return false
        }) {
            _ = try exporter.prepare(broken, options: ExportOptions())
        }
    }

    @Test func meshWithOnlyDegenerateTrianglesThrowsEmpty() {
        let flat = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)], indices: [0, 1, 2])
        #expect(throws: MeshError.empty) {
            _ = try exporter.prepare(flat, options: ExportOptions())
        }
    }

    // MARK: write / export

    @Test func exportCreatesNestedDirectoriesAndWritesValidSTL() throws {
        let url = temp.url.appending(path: "Objects/abc/exports/Mug.stl", directoryHint: .notDirectory)
        let prepared = try exporter.export(.cube(edge: 0.05), options: ExportOptions(format: .stl), to: url)
        let data = try Data(contentsOf: url)
        #expect(data.count == 84 + 50 * 12)
        // Binary STL must not look like ASCII STL to readers that sniff the header.
        #expect(Array(data.prefix(5)) != Array("solid".utf8))
        let parsed = try #require(MeshTestSupport.parseBinarySTL(data))
        #expect(Int(parsed.count) == prepared.mesh.triangleCount)
        #expect(parsed.count == 12)
        #expect(data == STLWriter.binaryData(for: prepared.mesh))

        // What the slicer sees: millimetres, resting on the bed, centred on x/y.
        let bounds = try #require(BoundingBox(points: parsed.vertices))
        #expect(bounds.min.z == 0)
        #expect(MeshTestSupport.approxEqual(bounds.size, SIMD3(50, 50, 50), tolerance: 0.01))
        #expect(MeshTestSupport.approxEqual(bounds.center.x, 0, tolerance: 1e-3))
        #expect(MeshTestSupport.approxEqual(bounds.center.y, 0, tolerance: 1e-3))
        #expect(parsed.normals.count == 12)
        for normal in parsed.normals {
            #expect(MeshTestSupport.approxEqual(simd_length(normal), 1, tolerance: 1e-5))
        }
    }

    @Test func exportWithFlatBaseWritesCappedSTL() throws {
        let url = temp.url.appending(path: "flat/Mug.stl", directoryHint: .notDirectory)
        let options = ExportOptions(format: .stl, flatBaseHeight: 0.01)
        let prepared = try exporter.export(.cube(edge: 0.05), options: options, to: url)

        let flatBase = try #require(prepared.flatBase)
        #expect(flatBase.isFullyCapped)
        #expect(flatBase.cappedLoops == 1)
        #expect(MeshTestSupport.isWatertight(prepared.mesh))

        let data = try Data(contentsOf: url)
        #expect(data.count == 84 + 50 * prepared.mesh.triangleCount)
        let parsed = try #require(MeshTestSupport.parseBinarySTL(data))
        #expect(Int(parsed.count) == prepared.mesh.triangleCount)
        let bounds = try #require(BoundingBox(points: parsed.vertices))
        #expect(bounds.min.z == 0)
        // 50 mm cube minus the 10 mm cut: 40 mm high, footprint unchanged.
        #expect(MeshTestSupport.approxEqual(bounds.size, SIMD3(50, 50, 40), tolerance: 0.01))
        // The cap is on the bed and faces down (-Z after the axis conversion).
        var bedTriangles = 0
        for triangle in 0..<Int(parsed.count) {
            let corners = parsed.vertices[(triangle * 3)..<(triangle * 3 + 3)]
            guard corners.allSatisfy({ $0.z == 0 }) else { continue }
            bedTriangles += 1
            #expect(MeshTestSupport.approxEqual(parsed.normals[triangle], SIMD3(0, 0, -1)))
        }
        #expect(bedTriangles > 0)
    }

    @Test func exportWritesOBJ() throws {
        let url = temp.url.appending(path: "nested/model.obj", directoryHint: .notDirectory)
        let prepared = try exporter.export(.cube(edge: 0.05), options: ExportOptions(format: .obj), to: url)
        let data = try Data(contentsOf: url)
        #expect(data == OBJWriter.data(for: prepared.mesh))
        #expect(String(decoding: data, as: UTF8.self).hasPrefix(OBJWriter.headerLine))
    }

    @Test func writeOverwritesExistingFile() throws {
        let url = temp.url.appending(path: "model.stl", directoryHint: .notDirectory)
        try Data("old".utf8).write(to: url)
        let prepared = try exporter.prepare(.cube(), options: ExportOptions())
        try exporter.write(prepared, format: .stl, to: url)
        #expect(try Data(contentsOf: url).count == 84 + 50 * 12)
    }

    @Test func writeFailureIsWrappedInWriteFailed() throws {
        // A regular file where a parent directory should be makes the write fail.
        let blocker = temp.url.appending(path: "blocker", directoryHint: .notDirectory)
        try Data("x".utf8).write(to: blocker)
        let url = blocker.appending(path: "sub/model.stl", directoryHint: .notDirectory)
        let prepared = try exporter.prepare(.cube(), options: ExportOptions())
        MeshTestSupport.expectMeshError("writeFailed", matches: {
            if case .writeFailed(_) = $0 { return true }
            return false
        }) {
            try exporter.write(prepared, format: .stl, to: url)
        }
    }
}
