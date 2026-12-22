import SceneKit
import UIKit
import ScanSpaceKit

/// Turns a `ParametricModel` (pure data from ScanSpaceKit) into SceneKit nodes, in item
/// space (metres, +Y up, standing on `y == 0`, footprint centred on the origin). What is
/// built follows the style's detail level (`ParametricDetailLevel`, Phase 7.1):
///
/// - `.full`: one child per usable part under a container node, with the segment counts
///   of the graphics quality (thumbnails, the catalog preview, scenes up to 24 items in
///   Fast and 60 in Nice).
/// - `.low`: `ParametricLowDetailModel.simplified` (at most 14 parts, small parts
///   dropped, square edges, coarse round shapes) merged into ONE node per model
///   (`ParametricMergedMesh`): one draw call per material role instead of one per part. A
///   sofa still has a seat, a back and armrests; a lamp still has a round pole and shade.
/// - `.box`: one box with the model's bounding size in its dominant colour, the last
///   resort above 150 items (Fast) or 300 items (Nice).
///
/// Triangle budget: a low-detail part is a box (12 triangles), an octagonal cylinder or
/// cone (about 32) or a coarse ellipsoid (about 72), so a typical low-detail item stays
/// well under 500 triangles (14 ellipsoids, the worst case, are about 1,000), and a full
/// flat of 150 low-detail items under 75,000. Above that every item is 12 triangles.
///
/// Geometry and materials come from `SceneKitResourceRegistry`, shared across every
/// model: parts with the same shape, quantised size, segment count and material share
/// one `SCNGeometry`, so a 12-drawer chest costs a handful of geometries, not 40. A
/// merged node owns its geometry; `ParametricNodeCache` keeps it as a
/// prototype and hands out `clone()`s, so every placement of the same shape, size and
/// colour shares that geometry and its materials.
@MainActor
enum ParametricSceneKitNodeBuilder {
    /// Name of the node returned by `node(for:)` (container, merged node or box).
    static let containerName = "parametric.model"

    /// The nodes of `model` at the style's detail level. Unusable parts (non-finite or
    /// zero size) are skipped.
    static func node(
        for model: ParametricModel,
        style: ParametricRenderStyle = .standard,
        registry: SceneKitResourceRegistry = .shared
    ) -> SCNNode {
        switch style.detailLevel {
        case .full:
            return partsNode(for: model, style: style, registry: registry)
        case .low:
            return mergedNode(for: ParametricLowDetailModel.simplified(model), style: style, registry: registry)
        case .box:
            return boxNode(for: model, registry: registry)
        }
    }

    /// One child per usable part of `model`, with the primitives as given.
    static func partsNode(
        for model: ParametricModel,
        style: ParametricRenderStyle,
        registry: SceneKitResourceRegistry
    ) -> SCNNode {
        let container = SCNNode()
        container.name = containerName
        for part in model.parts where part.isUsable {
            container.addChildNode(partNode(for: part, palette: model.palette, style: style, registry: registry))
        }
        return container
    }

    /// The parts of an already simplified model merged into one node: one geometry with an
    /// element and a shared material per material role. A model without usable parts gives
    /// a node without geometry.
    // The mesh is merged by the package, not by `flattenedClone()`: that returned an empty
    // geometry in the simulator test run, so crowded scenes kept one draw call per part.
    static func mergedNode(
        for simplified: ParametricModel,
        style: ParametricRenderStyle,
        registry: SceneKitResourceRegistry
    ) -> SCNNode {
        let node = SCNNode()
        node.name = containerName
        let mesh = ParametricMergedMesh(
            model: simplified,
            radialSegments: style.segmentCount(for: .cylinder),
            sphereSegments: style.segmentCount(for: .ellipsoid)
        )
        guard !mesh.isEmpty else { return node }
        let vertices = mesh.positions.map { SCNVector3($0.x, $0.y, $0.z) }
        let normals = mesh.normals.map { SCNVector3($0.x, $0.y, $0.z) }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: mesh.groups.map { SCNGeometryElement(indices: $0.indices, primitiveType: .triangles) }
        )
        // One material per element, in the same order.
        geometry.materials = mesh.groups.map { group in
            registry.material(for: .part(group.role, simplified.palette.color(for: group.role)))
        }
        node.geometry = geometry
        return node
    }

    /// Whether `node`'s bounding box has a size on at least one axis.
    static func hasExtent(_ node: SCNNode) -> Bool {
        let (minimum, maximum) = node.boundingBox
        return maximum.x > minimum.x || maximum.y > minimum.y || maximum.z > minimum.z
    }

    /// One box filling the model's bounding box (the model's size when it has no usable
    /// part) in the colour and finish of the role that fills most of it. Uses the shared
    /// unit box, scaled by the node.
    static func boxNode(for model: ParametricModel, registry: SceneKitResourceRegistry) -> SCNNode {
        let frame = boxFrame(of: model)
        let role = dominantRole(of: model)
        let geometry = registry.geometry(
            for: .box, size: frame.size, style: .standard,
            material: .part(role, model.palette.color(for: role))
        )
        let node = SCNNode(geometry: geometry)
        node.name = containerName
        node.simdPosition = SIMD3<Float>(Float(frame.center.x), Float(frame.center.y), Float(frame.center.z))
        node.simdScale = SIMD3<Float>(Float(frame.size.x), Float(frame.size.y), Float(frame.size.z))
        return node
    }

    // MARK: Helpers

    private static func partNode(
        for part: ParametricPart,
        palette: ParametricPalette,
        style: ParametricRenderStyle,
        registry: SceneKitResourceRegistry
    ) -> SCNNode {
        let color = palette.color(for: part.role)
        let geometry = registry.geometry(
            for: part.primitive, size: part.size, style: style, material: .part(part.role, color)
        )
        let node = SCNNode(geometry: geometry)
        node.name = part.name
        node.simdPosition = SIMD3<Float>(Float(part.center.x), Float(part.center.y), Float(part.center.z))
        node.simdOrientation = quaternion(part.orientation)
        if usesUnitShape(part.primitive) {
            node.simdScale = SIMD3<Float>(Float(part.size.x), Float(part.size.y), Float(part.size.z))
        }
        return node
    }

    /// Centre and size of the box drawn at `.box` level; never zero-sized.
    static func boxFrame(of model: ParametricModel) -> (center: SIMD3<Double>, size: SIMD3<Double>) {
        if let bounds = model.bounds {
            let size: SIMD3<Double> = bounds.max - bounds.min
            let center: SIMD3<Double> = (bounds.min + bounds.max) / 2
            if isPositive(size) { return (center, size) }
        }
        let fallback = SIMD3<Double>(
            safeSide(model.size.x), safeSide(model.size.y), safeSide(model.size.z)
        )
        let halfHeight: Double = fallback.y / 2
        return (SIMD3<Double>(0, halfHeight, 0), fallback)
    }

    /// The material role whose usable parts hold the most volume (ties: the role that
    /// appears first); `.panel` for a model without usable parts.
    static func dominantRole(of model: ParametricModel) -> ParametricMaterialRole {
        var volumes: [ParametricMaterialRole: Double] = [:]
        var order: [ParametricMaterialRole] = []
        for part in model.parts where part.isUsable {
            if volumes[part.role] == nil { order.append(part.role) }
            let size = part.size
            let partVolume: Double = abs(size.x * size.y * size.z)
            volumes[part.role, default: 0] += partVolume
        }
        var best: ParametricMaterialRole?
        var bestVolume: Double = -1
        for role in order {
            let roleVolume = volumes[role] ?? 0
            if roleVolume > bestVolume {
                best = role
                bestVolume = roleVolume
            }
        }
        return best ?? .panel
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

    private static func isPositive(_ size: SIMD3<Double>) -> Bool {
        [size.x, size.y, size.z].allSatisfy { $0.isFinite && $0 > 0 }
    }

    private static func safeSide(_ value: Double) -> Double {
        value.isFinite && value > 0 ? value : ParametricModel.minimumSideMeters
    }
}
