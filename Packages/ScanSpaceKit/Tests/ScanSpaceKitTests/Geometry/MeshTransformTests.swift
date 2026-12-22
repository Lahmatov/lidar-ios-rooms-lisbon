import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Mesh transforms")
struct MeshTransformTests {
    private let triangle = Mesh(
        positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, -1)],
        normals: [Mesh.up, Mesh.up, Mesh.up],
        indices: [0, 1, 2]
    )

    // MARK: transformed / scaled / translated

    @Test func transformedMapsPositionsAndDropsNormals() {
        let result = triangle.transformed { $0 + SIMD3<Float>(0, 2, 0) }
        #expect(result.positions[1] == SIMD3<Float>(1, 2, 0))
        #expect(result.indices == triangle.indices)
        #expect(result.normals.isEmpty)
    }

    @Test(arguments: [Float(2), 0.5, 1000])
    func scaledMultipliesPositionsAndVolume(factor: Float) throws {
        let cube = Mesh.cube(edge: 0.05)
        let scaled = cube.scaled(by: factor)
        let bounds = try #require(scaled.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.size.x, 0.05 * factor, tolerance: 0.05 * factor * 1e-5))
        let expectedVolume = MeshTestSupport.signedVolume(cube) * Double(factor * factor * factor)
        #expect(abs(MeshTestSupport.signedVolume(scaled) - expectedVolume) <= expectedVolume * 1e-4)
        #expect(scaled.indices == cube.indices)
    }

    @Test func scaledKeepsNormalsAndFlipsThemForNegativeFactors() {
        #expect(triangle.scaled(by: 3).normals == triangle.normals)
        #expect(triangle.scaled(by: -1).normals == [-Mesh.up, -Mesh.up, -Mesh.up])
    }

    @Test func translatedMovesPositionsAndKeepsNormals() {
        let offset = SIMD3<Float>(1, -2, 3)
        let result = triangle.translated(by: offset)
        #expect(result.positions == triangle.positions.map { $0 + offset })
        #expect(result.normals == triangle.normals)
    }

    // MARK: Y-up → Z-up

    @Test(arguments: [
        (SIMD3<Float>(0, 1, 0), SIMD3<Float>(0, 0, 1)),
        (SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, -1, 0)),
        (SIMD3<Float>(1, 0, 0), SIMD3<Float>(1, 0, 0)),
        (SIMD3<Float>(1, 2, 3), SIMD3<Float>(1, -3, 2)),
    ])
    func yUpToZUpRotatesAboutX(input: SIMD3<Float>, expected: SIMD3<Float>) {
        let mesh = Mesh(positions: [input], normals: [input], indices: [])
        let converted = mesh.convertedYUpToZUp()
        #expect(converted.positions == [expected])
        #expect(converted.normals == [expected])
    }

    @Test func yUpToZUpKeepsWindingAndVolumeSign() {
        let box = MeshTestSupport.box(size: SIMD3(1, 2, 3), center: SIMD3(0.5, 1, -1))
        let converted = box.convertedYUpToZUp()
        #expect(converted.indices == box.indices)
        #expect(MeshTestSupport.signedVolume(converted) > 0)
        #expect(abs(MeshTestSupport.signedVolume(converted) - MeshTestSupport.signedVolume(box)) < 1e-4)
        #expect(MeshTestSupport.isWatertight(converted))
    }

    // MARK: merged

    @Test func mergedOffsetsIndicesOfSecondMesh() throws {
        let first = Mesh.cube(edge: 1)
        let second = Mesh.cube(edge: 1, center: SIMD3(3, 0, 0))
        let merged = first.merged(with: second)
        #expect(merged.vertexCount == 16)
        #expect(merged.triangleCount == 24)
        #expect(Array(merged.indices[36...]) == second.indices.map { $0 + 8 })
        try merged.validate()
        #expect(MeshTestSupport.isWatertight(merged))
    }

    @Test func mergedKeepsNormalsOnlyWhenBothHaveThem() {
        let withNormals = Mesh.cube().withComputedVertexNormals()
        let withoutNormals = Mesh.cube()
        #expect(withNormals.merged(with: withNormals).normals.count == 16)
        #expect(withNormals.merged(with: withoutNormals).normals.isEmpty)
        #expect(withoutNormals.merged(with: withNormals).normals.isEmpty)
        #expect(Mesh.empty.merged(with: withNormals).normals.count == 8)
        #expect(Mesh.empty.merged(with: withNormals).indices == withNormals.indices)
    }

    // MARK: removingDegenerateTriangles / removingUnreferencedVertices

    @Test func removingDegenerateTrianglesDropsRepeatedIndicesZeroAreaAndBadIndices() {
        let positions: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(2, 0, 0)]
        let mesh = Mesh(positions: positions, indices: [
            0, 1, 2, // valid, area 0.5
            0, 0, 1, // repeated index
            0, 1, 3, // collinear, zero area
            0, 1, 9, // out of range
        ])
        let cleaned = mesh.removingDegenerateTriangles()
        #expect(cleaned.indices == [0, 1, 2])
        #expect(cleaned.positions == positions)
    }

    @Test(arguments: [(Float(0.4), 1), (0.5, 0), (0.6, 0)])
    func removingDegenerateTrianglesHonoursMinimumArea(minimumArea: Float, expectedTriangles: Int) {
        let mesh = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)], indices: [0, 1, 2])
        #expect(mesh.removingDegenerateTriangles(minimumArea: minimumArea).triangleCount == expectedTriangles)
    }

    @Test func removingDegenerateTrianglesDropsNonFiniteTriangles() {
        let mesh = Mesh(positions: [SIMD3(.nan, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)], indices: [0, 1, 2])
        #expect(mesh.removingDegenerateTriangles().triangleCount == 0)
    }

    @Test func removingUnreferencedVerticesCompactsInFirstUseOrder() {
        let mesh = Mesh(
            positions: [SIMD3(9, 9, 9), SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            normals: [Mesh.up, SIMD3(1, 0, 0), SIMD3(0, 0, 1), -Mesh.up],
            indices: [3, 1, 2, 0, 1, 7]
        )
        let compacted = mesh.removingUnreferencedVertices()
        #expect(compacted.positions == [SIMD3(0, 1, 0), SIMD3(0, 0, 0), SIMD3(1, 0, 0)])
        #expect(compacted.normals == [-Mesh.up, SIMD3(1, 0, 0), SIMD3(0, 0, 1)])
        #expect(compacted.indices == [0, 1, 2])
    }

    // MARK: Normals

    @Test func faceNormalsOfCubeAreUnitAndOutward() {
        let cube = Mesh.cube(edge: 0.05)
        for triangle in 0..<cube.triangleCount {
            let normal = cube.faceNormal(at: triangle)
            let (a, b, c) = cube.triangle(at: triangle)
            let centroid = (a + b + c) / 3
            #expect(MeshTestSupport.approxEqual(simd_length(normal), 1))
            #expect(simd_dot(normal, centroid) > 0)
        }
        // Triangle 4 is the first one of the bottom (-Y) face.
        #expect(MeshTestSupport.approxEqual(cube.faceNormal(at: 4), -Mesh.up))
    }

    @Test func faceNormalIsZeroForDegenerateOrInvalidTriangles() {
        let mesh = Mesh(positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0)], indices: [0, 1, 2, 0, 1, 5])
        #expect(mesh.faceNormal(at: 0) == .zero)
        #expect(mesh.faceNormal(at: 1) == .zero)
        #expect(mesh.faceNormal(at: -1) == .zero)
        #expect(mesh.faceNormal(at: 99) == .zero)
    }

    @Test func computedVertexNormalsOfCubeAreUnitAndPointOutward() {
        let cube = Mesh.cube(edge: 0.05).withComputedVertexNormals()
        #expect(cube.normals.count == cube.positions.count)
        for (position, normal) in zip(cube.positions, cube.normals) {
            #expect(MeshTestSupport.approxEqual(simd_length(normal), 1))
            #expect(simd_dot(normal, position) > 0)
        }
    }

    @Test func computedVertexNormalsOfFlatTriangleMatchFaceNormal() {
        let mesh = Mesh(positions: triangle.positions, indices: triangle.indices).withComputedVertexNormals()
        for normal in mesh.normals {
            #expect(MeshTestSupport.approxEqual(normal, Mesh.up))
        }
    }

    @Test func computedVertexNormalsAreZeroForIsolatedAndDegenerateVertices() {
        let mesh = Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(2, 0, 0), SIMD3(5, 5, 5)],
            indices: [0, 1, 2]
        ).withComputedVertexNormals()
        #expect(mesh.normals == [.zero, .zero, .zero, .zero])
    }

    @Test func computedVertexNormalsAreAreaWeighted() {
        // Vertex 0 is shared by a large +Y triangle and a small +Z triangle.
        let mesh = Mesh(
            positions: [
                SIMD3(0, 0, 0), SIMD3(0, 0, 10), SIMD3(10, 0, 0), // big, normal +Y
                SIMD3(1, 0, 0), SIMD3(0, 1, 0),                    // small, normal +Z
            ],
            indices: [0, 1, 2, 0, 3, 4]
        ).withComputedVertexNormals()
        let normal = mesh.normals[0]
        #expect(normal.y > normal.z)
        #expect(normal.z > 0)
        #expect(MeshTestSupport.approxEqual(simd_length(normal), 1))
    }
}
