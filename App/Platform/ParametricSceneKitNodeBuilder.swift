import SceneKit
import UIKit
import ScanSpaceKit

/// Turns a `ParametricModel` (pure data from ScanSpaceKit) into SceneKit nodes: one
/// child per usable part under a container node, in item space (metres, +Y up, standing
/// on `y == 0`, footprint centred on the origin).
///
/// Geometry and materials come from `SceneKitResourceRegistry`, shared across every
/// model: parts with the same shape, segment counts and material share one `SCNGeometry`
/// (also between two different models), so a 12-drawer chest costs a handful of
/// geometries, not 40. Segment counts follow the style's graphics quality
/// (`Scene3DRenderSettings`); a simplified style draws plain boxes and drops small parts.
@MainActor
enum ParametricSceneKitNodeBuilder {
    /// Name of the container node returned by `node(for:)`.
    static let containerName = "parametric.model"

    /// In a simplified model, parts whose box holds less than this share of the model's
    /// box are dropped (handles, knobs, thin trims). Legs of chairs and tables (about
    /// 0.2 %) stay, so nothing floats.
    static let simplifiedMinimumVolumeFraction = 0.001

    /// The nodes of `model`. Unusable parts (non-finite or zero size) are skipped.
    static func node(
        for model: ParametricModel,
        style: ParametricRenderStyle = .standard,
        registry: SceneKitResourceRegistry = .shared
    ) -> SCNNode {
        let container = SCNNode()
        container.name = containerName
        let parts = style.isSimplified ? simplifiedParts(of: model) : model.parts.filter(\.isUsable)
        for part in parts {
            let primitive: ParametricPrimitive = style.isSimplified ? .box : part.primitive
            let color = model.palette.color(for: part.role)
            let geometry = registry.geometry(
                for: primitive, size: part.size, style: style, material: .part(part.role, color)
            )
            let node = SCNNode(geometry: geometry)
            node.name = part.name
            node.simdPosition = SIMD3<Float>(Float(part.center.x), Float(part.center.y), Float(part.center.z))
            node.simdOrientation = quaternion(part.orientation)
            if usesUnitShape(primitive) {
                node.simdScale = SIMD3<Float>(Float(part.size.x), Float(part.size.y), Float(part.size.z))
            }
            container.addChildNode(node)
        }
        return container
    }

    /// The usable parts worth drawing in a simplified model: everything but small parts,
    /// and at least the largest part.
    static func simplifiedParts(of model: ParametricModel) -> [ParametricPart] {
        let usable = model.parts.filter(\.isUsable)
        let modelVolume = volume(model.size)
        guard modelVolume.isFinite, modelVolume > 0 else { return usable }
        let kept = usable.filter { volume($0.size) / modelVolume >= simplifiedMinimumVolumeFraction }
        if !kept.isEmpty { return kept }
        return usable.max { volume($0.size) < volume($1.size) }.map { [$0] } ?? []
    }

    static func quaternion(_ value: simd_quatd) -> simd_quatf {
        simd_quatf(
            ix: Float(value.imag.x), iy: Float(value.imag.y), iz: Float(value.imag.z), r: Float(value.real)
        )
    }

    /// Plain boxes, cylinders, cones and ellipsoids are built once at unit size and scaled
    /// by the part node (SceneKit corrects the normals), so every size shares one geometry;
    /// rounded boxes keep their real size so the chamfer is not stretched.
    static func usesUnitShape(_ primitive: ParametricPrimitive) -> Bool {
        switch primitive {
        case .roundedBox: false
        case .box, .cylinder, .cone, .ellipsoid: true
        }
    }

    /// `radius` clamped to `0...half the shortest side`.
    static func clampedChamfer(_ radius: Double, size: SIMD3<Double>) -> Double {
        let shortest: Double = Swift.min(size.x, Swift.min(size.y, size.z))
        let limit: Double = Swift.max(shortest / 2, 0)
        guard radius.isFinite else { return 0 }
        return Swift.min(Swift.max(radius, 0), limit)
    }

    private static func volume(_ size: SIMD3<Double>) -> Double {
        abs(size.x * size.y * size.z)
    }
}
