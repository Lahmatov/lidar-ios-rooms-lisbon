import Foundation
import ScanSpaceKit
import simd

// The pure half of the AR try-on's rendering: mesh buffers, the fit of an attached model
// and the maths of the drag. No ARKit and no RealityKit, so it compiles for the Simulator
// and is unit-tested there (AppTests/ARTryOnMeshBuffersTests).

/// A `ParametricMergedMesh` split into one self-contained mesh per material role: the
/// form RealityKit's `MeshDescriptor` takes (each descriptor has its own vertices).
struct ARTryOnMeshBuffers: Equatable, Sendable {
    struct Group: Equatable, Sendable {
        let role: ParametricMaterialRole
        let positions: [SIMD3<Float>]
        /// One unit normal per position.
        let normals: [SIMD3<Float>]
        /// Three indices into `positions` per triangle, counter-clockwise from outside.
        let indices: [UInt32]
    }

    /// In the order of the merged mesh; roles without a triangle are left out.
    let groups: [Group]

    init(mesh: ParametricMergedMesh) {
        groups = mesh.groups.compactMap { group in
            Self.makeGroup(role: group.role, indices: group.indices, mesh: mesh)
        }
    }

    /// The vertices `indices` uses, renumbered from 0. Incomplete triangles and triangles
    /// that point past the vertices are dropped (RealityKit rejects the whole mesh for one).
    private static func makeGroup(
        role: ParametricMaterialRole, indices: [UInt32], mesh: ParametricMergedMesh
    ) -> Group? {
        let vertexCount = Swift.min(mesh.positions.count, mesh.normals.count)
        var newIndices: [UInt32: UInt32] = [:]
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var result: [UInt32] = []
        result.reserveCapacity(indices.count)
        for start in stride(from: 0, through: indices.count - 3, by: 3) {
            let triangle = indices[start..<(start + 3)]
            guard triangle.allSatisfy({ Int($0) < vertexCount }) else { continue }
            for index in triangle {
                if let known = newIndices[index] {
                    result.append(known)
                    continue
                }
                let next = UInt32(positions.count)
                newIndices[index] = next
                positions.append(mesh.positions[Int(index)])
                normals.append(mesh.normals[Int(index)])
                result.append(next)
            }
        }
        guard !result.isEmpty else { return nil }
        return Group(role: role, positions: positions, normals: normals, indices: result)
    }
}

/// Everything RealityKit needs to draw one procedural model.
struct ARTryOnProceduralModel: Sendable {
    let buffers: ARTryOnMeshBuffers
    let palette: ParametricPalette

    /// Blocking (a few milliseconds per model); call off the main actor.
    ///
    /// The part list is the low-detail one (one mesh per item), but round parts get the
    /// segment counts of the Nice quality: in AR the phone can be half a metre away.
    init(request: ParametricModelRequest) {
        let model = ParametricFurnitureModelBuilder().model(for: request)
        let simplified = ParametricLowDetailModel.simplified(model)
        let settings = Scene3DRenderSettings.settings(for: .nice)
        let mesh = ParametricMergedMesh(
            model: simplified,
            radialSegments: settings.radialSegmentCount,
            sphereSegments: settings.sphereSegmentCount
        )
        buffers = ARTryOnMeshBuffers(mesh: mesh)
        palette = simplified.palette
    }

    /// The models of `requests`, built off the main actor.
    static func makeAll(
        for requests: Set<ParametricModelRequest>
    ) async -> [ParametricModelRequest: ARTryOnProceduralModel] {
        // The work does not throw; an empty result would only mean "draw boxes".
        let models: [ParametricModelRequest: ARTryOnProceduralModel]? = try? await BlockingWork.run {
            var built: [ParametricModelRequest: ARTryOnProceduralModel] = [:]
            for request in requests {
                built[request] = ARTryOnProceduralModel(request: request)
            }
            return built
        }
        return models ?? [:]
    }
}

/// How a loaded model is scaled and moved so its bounding box is exactly the item's size,
/// standing on `y == 0` with its footprint centred: the rule of `FloorPlanSceneBuilder.fit`.
/// The only scaling in the try-on.
struct ARTryOnModelFit: Equatable, Sendable {
    let scale: SIMD3<Float>
    let translation: SIMD3<Float>

    /// Sides below this count as "no size" (metres or file units).
    private static let minimumSide: Double = 1e-6

    /// `nil` for a model or an item without a usable size.
    init?(minimum: SIMD3<Float>, maximum: SIMD3<Float>, size: SIMD3<Double>) {
        let lower = SIMD3<Double>(minimum)
        let upper = SIMD3<Double>(maximum)
        let extent: SIMD3<Double> = upper - lower
        let sides = [extent.x, extent.y, extent.z, size.x, size.y, size.z]
        guard sides.allSatisfy({ $0.isFinite && $0 > Self.minimumSide }) else { return nil }
        let factor: SIMD3<Double> = size / extent
        let center: SIMD3<Double> = (lower + upper) / 2
        scale = SIMD3<Float>(factor)
        translation = SIMD3<Float>(
            Float(-center.x * factor.x), Float(-lower.y * factor.y), Float(-center.z * factor.z)
        )
    }
}

/// The maths of moving an item with the fingers. The height and the size never change.
enum ARTryOnGestureMath {
    /// A finger near the horizon would send the item far out of the room.
    static let maximumReachMeters: Double = 15
    private static let minimumSlope: Double = 1e-4

    /// Where a ray meets the horizontal plane at `height`; `nil` when it runs parallel to
    /// it, away from it, or meets it more than `maximumReachMeters` away.
    static func point(origin: SIMD3<Float>, direction: SIMD3<Float>, atHeight height: Double) -> SIMD3<Double>? {
        let start = SIMD3<Double>(origin)
        let along = SIMD3<Double>(direction)
        guard along.y.isFinite, abs(along.y) > minimumSlope else { return nil }
        let distance: Double = (height - start.y) / along.y
        guard distance.isFinite, distance > 0 else { return nil }
        let offset: SIMD3<Double> = along * distance
        guard simd_length(offset) <= maximumReachMeters else { return nil }
        return SIMD3<Double>(start.x + offset.x, height, start.z + offset.z)
    }

    /// `pose` after a two-finger turn. `screenRadians` is `UIRotationGestureRecognizer`'s
    /// rotation: positive is clockwise on the screen. Seen from above, a positive yaw is
    /// counter-clockwise, so the sign flips and the item follows the fingers.
    // NOTE: Verify the direction on a device (phone held up, looking down at the item).
    static func turned(_ pose: FurniturePose3D, byScreenRadians screenRadians: Double) -> FurniturePose3D {
        pose.turned(byRadians: -screenRadians)
    }
}

extension ARTryOnItem {
    /// Same item, size, colour, model and procedural request: what is drawn can stay and
    /// only moves (`FloorPlanFurnitureLayer.looksTheSame`).
    func looksTheSame(as other: ARTryOnItem) -> Bool {
        itemID == other.itemID && size == other.size && color == other.color
            && modelPath == other.modelPath && parametric == other.parametric
    }

    /// Finite pose and finite, positive sides; anything else is not drawn.
    var isDrawable: Bool {
        pose.isFinite && [size.x, size.y, size.z].allSatisfy { $0.isFinite && $0 > 0 }
    }
}
