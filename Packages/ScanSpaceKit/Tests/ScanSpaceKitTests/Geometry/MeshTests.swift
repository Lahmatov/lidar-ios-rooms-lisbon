import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Mesh")
struct MeshTests {
    // MARK: Cube fixture

    @Test(arguments: [Float(0.05), 1, 0.001])
    func cubeIsValidWatertightAndOutward(edge: Float) throws {
        let cube = Mesh.cube(edge: edge)
        try cube.validate()
        #expect(cube.triangleCount == 12)
        #expect(cube.vertexCount == 8)
        #expect(cube.normals.isEmpty)
        #expect(!cube.isEmpty)
        #expect(MeshTestSupport.isWatertight(cube))
        let volume = MeshTestSupport.signedVolume(cube)
        let expected = Double(edge) * Double(edge) * Double(edge)
        #expect(volume > 0)
        #expect(abs(volume - expected) <= expected * 1e-5)
    }

    @Test func cubeBoundingBoxIsCenteredOnGivenCenter() throws {
        let center = SIMD3<Float>(1, -2, 3)
        let cube = Mesh.cube(edge: 0.5, center: center)
        let bounds = try #require(cube.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.min, center - 0.25))
        #expect(MeshTestSupport.approxEqual(bounds.max, center + 0.25))
        #expect(MeshTestSupport.approxEqual(bounds.size, SIMD3<Float>(repeating: 0.5)))
        #expect(MeshTestSupport.approxEqual(bounds.center, center))
    }

    @Test func triangleAtReturnsCornerPositions() {
        let cube = Mesh.cube(edge: 2)
        let (a, b, c) = cube.triangle(at: 0)
        #expect(a == cube.positions[0])
        #expect(b == cube.positions[4])
        #expect(c == cube.positions[6])
    }

    @Test func upIsPositiveY() {
        #expect(Mesh.up == SIMD3<Float>(0, 1, 0))
    }

    // MARK: validate

    @Test func emptyMeshIsEmptyAndFailsValidation() {
        #expect(Mesh.empty.isEmpty)
        #expect(Mesh.empty.triangleCount == 0)
        #expect(Mesh.empty.boundingBox == nil)
        #expect(throws: MeshError.empty) { try Mesh.empty.validate() }
        #expect(throws: MeshError.empty) {
            try Mesh(positions: [.zero, .zero, .zero], indices: []).validate()
        }
    }

    static let invalidMeshes: [(String, Mesh)] = {
        let triangle: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)]
        return [
            ("index count not a multiple of 3", Mesh(positions: triangle, indices: [0, 1, 2, 0])),
            ("index out of range", Mesh(positions: triangle, indices: [0, 1, 3])),
            ("normal count mismatch", Mesh(positions: triangle, normals: [Mesh.up], indices: [0, 1, 2])),
            ("NaN position", Mesh(positions: [SIMD3(.nan, 0, 0), triangle[1], triangle[2]], indices: [0, 1, 2])),
            ("infinite position", Mesh(positions: [triangle[0], SIMD3(0, .infinity, 0), triangle[2]], indices: [0, 1, 2])),
        ]
    }()

    @Test(arguments: MeshTests.invalidMeshes)
    func validateRejectsInvalidTopology(name: String, mesh: Mesh) {
        MeshTestSupport.expectMeshError("invalidTopology (\(name))", matches: {
            if case .invalidTopology(_) = $0 { return true }
            return false
        }) {
            try mesh.validate()
        }
    }

    @Test func validateAcceptsMatchingNormals() throws {
        let mesh = Mesh.cube().withComputedVertexNormals()
        #expect(mesh.normals.count == mesh.positions.count)
        try mesh.validate()
    }

    // MARK: BoundingBox

    @Test func boundingBoxOfNoPointsIsNil() {
        #expect(BoundingBox(points: [SIMD3<Float>]()) == nil)
    }

    @Test func boundingBoxOfSinglePointIsDegenerate() throws {
        let point = SIMD3<Float>(1, 2, 3)
        let bounds = try #require(BoundingBox(points: [point]))
        #expect(bounds.min == point)
        #expect(bounds.max == point)
        #expect(bounds.size == .zero)
        #expect(bounds.center == point)
    }

    @Test func boundingBoxHandlesMixedSigns() throws {
        let bounds = try #require(BoundingBox(points: [
            SIMD3<Float>(-1, 5, 0),
            SIMD3<Float>(2, -3, -4),
            SIMD3<Float>(0, 0, 6),
        ]))
        #expect(bounds.min == SIMD3<Float>(-1, -3, -4))
        #expect(bounds.max == SIMD3<Float>(2, 5, 6))
        #expect(bounds.size == SIMD3<Float>(3, 8, 10))
        #expect(bounds.center == SIMD3<Float>(0.5, 1, 1))
    }

    @Test func boundingBoxAcceptsAnySequence() throws {
        let points = (0..<4).lazy.map { SIMD3<Float>(Float($0), 0, -Float($0)) }
        let bounds = try #require(BoundingBox(points: points))
        #expect(bounds.min == SIMD3<Float>(0, 0, -3))
        #expect(bounds.max == SIMD3<Float>(3, 0, 0))
    }
}
