import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Mesh plane cut (flat base)")
struct MeshPlaneCutTests {
    private let edge: Float = 0.05

    private func expectCapFacesDown(_ mesh: Mesh, planeY: Float) {
        let cap = MeshTestSupport.capTriangles(of: mesh, atY: planeY)
        #expect(!cap.isEmpty)
        for triangle in cap {
            #expect(MeshTestSupport.approxEqual(mesh.faceNormal(at: triangle), -Mesh.up))
        }
    }

    // MARK: Closed meshes

    @Test func cubeCutAtMidHeightIsCappedWatertightAndHalved() throws {
        let cube = Mesh.cube(edge: edge)
        let result = cube.cutBelow(planeY: 0)

        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(result.flatBase.isFullyCapped)
        try result.mesh.validate()
        #expect(result.mesh.normals.isEmpty)
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == 0)
        #expect(MeshTestSupport.approxEqual(bounds.max.y, edge / 2))
        #expect(MeshTestSupport.isWatertight(result.mesh))

        let fullVolume = MeshTestSupport.signedVolume(cube)
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - fullVolume / 2) <= fullVolume * 1e-4)
        // The cut outline has 4 corners + 4 points where face diagonals cross: an
        // octagon with collinear points, capped by 6 triangles.
        #expect(MeshTestSupport.capTriangles(of: result.mesh, atY: 0).count == 6)
        expectCapFacesDown(result.mesh, planeY: 0)
    }

    @Test(arguments: [Float(-0.02), -0.01, 0, 0.0125, 0.02])
    func cubeCutVolumeMatchesRemainingHeight(planeY: Float) throws {
        let result = Mesh.cube(edge: edge).cutBelow(planeY: planeY)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == planeY)
        let expected = Double(edge) * Double(edge) * (Double(edge / 2) - Double(planeY))
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - expected) <= expected * 1e-3)
    }

    @Test(arguments: [Float(0), 5e-7, -5e-7])
    func verticesOnThePlaneAreSnappedAndReused(planeY: Float) throws {
        // The octahedron's four equator vertices lie on (or within epsilon of) the plane.
        let octahedron = MeshTestSupport.octahedron(radius: 0.05)
        let result = octahedron.cutBelow(planeY: planeY)

        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        // 4 equator vertices + apex; no intersection vertices were needed.
        #expect(result.mesh.vertexCount == 5)
        #expect(result.mesh.triangleCount == 4 + 2)
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == planeY)
        let expected = 2.0 * pow(0.05, 3) / 3 // square pyramid: base 2r², height r
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - expected) <= expected * 1e-3)
        expectCapFacesDown(result.mesh, planeY: planeY)
    }

    @Test func thickWalledTubeIsCappedAsAnnulus() throws {
        let tube = MeshTestSupport.thickTube(outerHalfWidth: 0.02, innerHalfWidth: 0.01, halfHeight: 0.02)
        #expect(MeshTestSupport.isWatertight(tube))
        let result = tube.cutBelow(planeY: 0)

        #expect(result.flatBase == FlatBaseResult(cappedLoops: 2, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let fullVolume = MeshTestSupport.signedVolume(tube)
        #expect(abs(fullVolume - 4.8e-5) <= 1e-9)
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - fullVolume / 2) <= fullVolume * 1e-4)
        // Outer and inner octagons joined by a bridge: 18 ring nodes → 16 triangles.
        #expect(MeshTestSupport.capTriangles(of: result.mesh, atY: 0).count == 16)
        expectCapFacesDown(result.mesh, planeY: 0)
        // Nothing may cover the hole: no cap triangle centroid inside the inner square.
        for triangle in MeshTestSupport.capTriangles(of: result.mesh, atY: 0) {
            let (a, b, c) = result.mesh.triangle(at: triangle)
            let centroid = (a + b + c) / 3
            #expect(abs(centroid.x) > 0.01 || abs(centroid.z) > 0.01)
        }
    }

    @Test func islandInsideAHoleIsCappedSeparately() throws {
        let tube = MeshTestSupport.thickTube(outerHalfWidth: 0.02, innerHalfWidth: 0.01, halfHeight: 0.02)
        let island = Mesh.cube(edge: 0.01)
        let result = tube.merged(with: island).cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 3, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
    }

    @Test func separateIslandsAreCappedIndividually() {
        let mesh = Mesh.cube(edge: edge, center: SIMD3(-0.1, 0, 0))
            .merged(with: Mesh.cube(edge: edge, center: SIMD3(0.1, 0, 0)))
        let result = mesh.cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 2, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
    }

    @Test func triangleSoupIsWeldedAndCapped() throws {
        let soup = MeshTestSupport.triangleSoupCube(edge: edge)
        let result = soup.cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == 0)
        let halfVolume = MeshTestSupport.signedVolume(soup) / 2
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - halfVolume) <= halfVolume * 1e-4)
        expectCapFacesDown(result.mesh, planeY: 0)
    }

    @Test func normalsAreDropped() {
        let result = Mesh.cube(edge: edge).withComputedVertexNormals().cutBelow(planeY: 0)
        #expect(result.mesh.normals.isEmpty)
        #expect(!result.mesh.isEmpty)
    }

    // MARK: Open meshes

    @Test func openTubeOutlineIsCapped() {
        let result = MeshTestSupport.openTube(edge: edge).cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(MeshTestSupport.capTriangles(of: result.mesh, atY: 0).count == 6)
        expectCapFacesDown(result.mesh, planeY: 0)
    }

    @Test func missingFaceAcrossThePlaneLeavesOneOpenLoop() {
        let result = MeshTestSupport.cube(edge: edge, removingFaces: [1]).cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 1))
        #expect(!result.flatBase.isFullyCapped)
        #expect(!result.mesh.isEmpty)
        #expect(MeshTestSupport.capTriangles(of: result.mesh, atY: 0).isEmpty)
    }

    // MARK: Degenerate planes

    @Test(arguments: [Float(-0.025), -1])
    func planeAtOrBelowLowestPointKeepsMeshUnchanged(planeY: Float) {
        let cube = Mesh.cube(edge: edge).withComputedVertexNormals()
        let result = cube.cutBelow(planeY: planeY)
        #expect(result.mesh == cube)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 0))
    }

    @Test(arguments: [Float(0.025), 1])
    func planeAtOrAboveHighestPointRemovesEverything(planeY: Float) {
        let result = Mesh.cube(edge: edge).cutBelow(planeY: planeY)
        #expect(result.mesh.isEmpty)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 0))
    }

    @Test(arguments: [Float.nan, Float.infinity, -Float.infinity])
    func nonFinitePlaneKeepsMeshUnchanged(planeY: Float) {
        let cube = Mesh.cube(edge: edge)
        #expect(cube.cutBelow(planeY: planeY).mesh == cube)
    }

    @Test func emptyMeshStaysEmpty() {
        let result = Mesh.empty.cutBelow(planeY: 0)
        #expect(result.mesh.isEmpty)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 0))
    }
}
