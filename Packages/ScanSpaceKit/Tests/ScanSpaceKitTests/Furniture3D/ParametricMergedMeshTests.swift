import Foundation
import simd
import Testing
@testable import ScanSpaceKit

private func mergedMesh(_ model: ParametricModel) -> ParametricMergedMesh {
    ParametricMergedMesh(
        model: model,
        radialSegments: Scene3DRenderSettings.lowDetailRadialSegmentCount,
        sphereSegments: Scene3DRenderSettings.lowDetailSphereSegmentCount
    )
}

private func mergedMeshPart(
    _ primitive: ParametricPrimitive,
    role: ParametricMaterialRole = .wood,
    center: SIMD3<Double> = SIMD3<Double>(0, 0.5, 0),
    size: SIMD3<Double> = SIMD3<Double>(1, 1, 1),
    pitch: Double = 0,
    yaw: Double = 0
) -> ParametricPart {
    ParametricPart(
        name: "body", primitive: primitive, role: role, center: center, size: size, pitchRadians: pitch, yawRadians: yaw
    )
}

private func mergedMeshModel(_ parts: [ParametricPart]) -> ParametricModel {
    ParametricModel(kind: .generic, size: SIMD3<Double>(1, 1, 1), parts: parts)
}

/// Enclosed volume by the divergence theorem: positive only when the triangles face out.
private func mergedMeshVolume(_ mesh: ParametricMergedMesh) -> Double {
    var volume: Double = 0
    for group in mesh.groups {
        for corner in stride(from: 0, to: group.indices.count, by: 3) {
            let a = SIMD3<Double>(mesh.positions[Int(group.indices[corner])])
            let b = SIMD3<Double>(mesh.positions[Int(group.indices[corner + 1])])
            let c = SIMD3<Double>(mesh.positions[Int(group.indices[corner + 2])])
            volume += simd_dot(a, simd_cross(b, c)) / 6
        }
    }
    return volume
}

/// Triangles whose winding disagrees with a normal of one of their corners.
private func mergedMeshInsideOutTriangles(_ mesh: ParametricMergedMesh) -> Int {
    var count = 0
    for group in mesh.groups {
        for corner in stride(from: 0, to: group.indices.count, by: 3) {
            let indices = (0..<3).map { Int(group.indices[corner + $0]) }
            let points = indices.map { SIMD3<Double>(mesh.positions[$0]) }
            let face = simd_cross(points[1] - points[0], points[2] - points[0])
            let agrees = indices.allSatisfy { simd_dot(face, SIMD3<Double>(mesh.normals[$0])) > 0 }
            if !agrees { count += 1 }
        }
    }
    return count
}

@Suite("ParametricMergedMesh")
struct ParametricMergedMeshTests {
    @Test("every kind merges into a mesh as big as its low-detail model", arguments: ParametricFurnitureKind.allCases)
    func everyKind(kind: ParametricFurnitureKind) throws {
        let low = ParametricLowDetailModel.simplified(parametricBuild(parametricSampleRequest(for: kind)))
        let mesh = mergedMesh(low)
        let bounds = try #require(low.bounds)
        #expect(!mesh.isEmpty)
        #expect(mesh.positions.count == mesh.normals.count)
        #expect(mergedMeshInsideOutTriangles(mesh) == 0)

        let first = try #require(mesh.positions.first)
        let lower = mesh.positions.reduce(first) { pointwiseMin($0, $1) }
        let upper = mesh.positions.reduce(first) { pointwiseMax($0, $1) }
        for axis in 0..<3 {
            // Nothing may stick out. Coarse and tilted round shapes end inside their box, but
            // a missing part would leave much more than that empty.
            let side: Double = bounds.max[axis] - bounds.min[axis]
            let meshSide = Double(upper[axis] - lower[axis])
            #expect(meshSide <= side + 0.0001, "\(kind.rawValue): axis \(axis)")
            #expect(meshSide >= side * 0.5, "\(kind.rawValue): axis \(axis) \(meshSide) of \(side)")
        }
    }

    @Test("one group per material role, in the order of the parts")
    func groupsByRole() {
        let mesh = mergedMesh(mergedMeshModel([
            mergedMeshPart(.box, role: .fabric), mergedMeshPart(.cylinder, role: .metal), mergedMeshPart(.box, role: .fabric),
        ]))
        let roles = mesh.groups.map { $0.role }
        let fabricIndices = mesh.groups.first?.indices.count
        #expect(roles == [.fabric, .metal])
        #expect(fabricIndices == Optional(72))
        #expect(mesh.triangleCount == 12 + 32 + 12)
    }

    @Test("shapes keep their volume and face outwards")
    func volumes() {
        let size = SIMD3<Double>(2, 0.5, 1)
        let box = mergedMeshVolume(mergedMesh(mergedMeshModel([mergedMeshPart(.box, size: size)])))
        let rounded = mergedMeshVolume(mergedMesh(mergedMeshModel([
            mergedMeshPart(.roundedBox(cornerRadius: 0.05), size: size),
        ])))
        let cylinder = mergedMeshVolume(mergedMesh(mergedMeshModel([mergedMeshPart(.cylinder)])))
        let point = mergedMeshVolume(mergedMesh(mergedMeshModel([mergedMeshPart(.cone(topScale: 0))])))
        let ellipsoid = mergedMeshVolume(mergedMesh(mergedMeshModel([mergedMeshPart(.ellipsoid)])))
        #expect(parametricIsClose(box, 1, tolerance: 1e-5))
        #expect(parametricIsClose(rounded, 1, tolerance: 1e-5))
        // An octagonal prism and pyramid in the unit box.
        #expect(parametricIsClose(cylinder, 0.7071, tolerance: 1e-3))
        #expect(parametricIsClose(point, 0.2357, tolerance: 1e-3))
        #expect(ellipsoid > 0.35 && ellipsoid < 0.5236)
    }

    @Test("a turned, tilted and stretched part lands where the part says")
    func orientation() throws {
        let part = mergedMeshPart(
            .box, center: SIMD3<Double>(1, 2, 3), size: SIMD3<Double>(2, 0.4, 0.6), pitch: 0.3, yaw: 0.7
        )
        let mesh = mergedMesh(mergedMeshModel([part]))
        let half = part.axisAlignedHalfExtents
        let first = try #require(mesh.positions.first)
        let lower = SIMD3<Double>(mesh.positions.reduce(first) { pointwiseMin($0, $1) })
        let upper = SIMD3<Double>(mesh.positions.reduce(first) { pointwiseMax($0, $1) })
        #expect(parametricIsClose(lower, part.center - half, tolerance: 1e-5))
        #expect(parametricIsClose(upper, part.center + half, tolerance: 1e-5))
        #expect(mergedMeshInsideOutTriangles(mesh) == 0)
    }

    @Test("a model without usable parts gives an empty mesh; odd segment counts are raised")
    func edgeCases() {
        let broken = mergedMeshPart(.box, size: SIMD3<Double>(0, 1, 1))
        #expect(mergedMesh(mergedMeshModel([broken])).isEmpty)
        let coarse = ParametricMergedMesh(
            model: mergedMeshModel([mergedMeshPart(.cylinder), mergedMeshPart(.ellipsoid)]),
            radialSegments: 0, sphereSegments: -4
        )
        #expect(coarse.triangleCount == 12 + 12)
        #expect(mergedMeshInsideOutTriangles(coarse) == 0)
    }
}
