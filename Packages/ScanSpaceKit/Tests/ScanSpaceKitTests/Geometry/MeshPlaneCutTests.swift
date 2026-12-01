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

    @Test func zeroEpsilonCreatesIntersectionVerticesInsteadOfSnapping() throws {
        // Same octahedron as above, but with snapping off the equator (y == 0) lies below
        // a plane at 5e-7, so the cut goes through the four upper edges instead.
        let result = MeshTestSupport.octahedron(radius: 0.05).cutBelow(planeY: 5e-7, epsilon: 0)

        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(result.mesh.vertexCount == 5) // apex + 4 intersection points
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == 5e-7)
        // Interpolated, not snapped: just inside the equator radius.
        #expect(bounds.max.x < 0.05)
        #expect(bounds.max.x > 0.0499)
    }

    @Test func planeThroughSharedFaceOfStackedBoxesKeepsUpperBox() throws {
        // Upper box first, so its bottom corners become the weld representatives.
        let upper = Mesh.cube(edge: edge, center: SIMD3(0, edge / 2, 0))
        let lower = Mesh.cube(edge: edge, center: SIMD3(0, -edge / 2, 0))
        let result = upper.merged(with: lower).cutBelow(planeY: 0)

        // Both faces lying in the plane are dropped and replaced by one cap.
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(bounds.min.y == 0)
        let volume = Double(edge) * Double(edge) * Double(edge)
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - volume) <= volume * 1e-4)
        #expect(MeshTestSupport.capTriangles(of: result.mesh, atY: 0).count == 2)
        expectCapFacesDown(result.mesh, planeY: 0)
    }

    @Test func spikeTouchingThePlaneFromBelowContributesNothing() throws {
        // Upside-down octahedron whose top apex sits exactly on the plane: its upper
        // triangles have one vertex on the plane and two below.
        let spike = MeshTestSupport.octahedron(radius: 0.02).translated(by: SIMD3(0.1, -0.02, 0))
        let result = Mesh.cube(edge: edge).merged(with: spike).cutBelow(planeY: 0)

        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))
        let bounds = try #require(result.mesh.boundingBox)
        #expect(MeshTestSupport.approxEqual(bounds.max.x, edge / 2))
        let halfCube = Double(edge) * Double(edge) * Double(edge) / 2
        #expect(abs(MeshTestSupport.signedVolume(result.mesh) - halfCube) <= halfCube * 1e-4)
    }

    @Test func outOfRangeIndicesAreSkipped() {
        let cube = Mesh.cube(edge: edge)
        let broken = Mesh(positions: cube.positions, indices: cube.indices + [0, 1, 99])
        let result = broken.cutBelow(planeY: 0)
        #expect(result.flatBase == FlatBaseResult(cappedLoops: 1, openLoops: 0))
        #expect(MeshTestSupport.isWatertight(result.mesh))

        let onlyBroken = Mesh(
            positions: [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0)],
            indices: [0, 1, 9]
        ).cutBelow(planeY: 0.5)
        #expect(onlyBroken.mesh.isEmpty)
        #expect(onlyBroken.flatBase == FlatBaseResult(cappedLoops: 0, openLoops: 0))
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
