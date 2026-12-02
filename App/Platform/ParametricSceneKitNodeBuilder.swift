import SceneKit
import UIKit
import ScanSpaceKit

/// Turns a `ParametricModel` (pure data from ScanSpaceKit) into SceneKit nodes: one
/// child per usable part under a container node, in item space (metres, +Y up, standing
/// on `y == 0`, footprint centred on the origin).
///
/// Within one model, parts with the same shape share one `SCNGeometry` and parts with
/// the same role and colour share one `SCNMaterial`, so a 12-drawer chest costs a
/// handful of geometries, not 40.
@MainActor
enum ParametricSceneKitNodeBuilder {
    /// Name of the container node returned by `node(for:)`.
    static let containerName = "parametric.model"

    // NOTE: Segment counts trade smoothness for triangles (SceneKit defaults are 48).
    // 24 keeps a plant or a lamp under ~3k triangles; raise if curves look faceted.
    static let radialSegmentCount = 24
    static let sphereSegmentCount = 20
    static let chamferSegmentCount = 3

    /// The nodes of `model`. Unusable parts (non-finite or zero size) are skipped.
    static func node(for model: ParametricModel) -> SCNNode {
        let container = SCNNode()
        container.name = containerName
        var pool = GeometryPool()
        for part in model.parts where part.isUsable {
            let color = model.palette.color(for: part.role)
            let geometry = pool.geometry(for: part, color: color)
            let node = SCNNode(geometry: geometry)
            node.name = part.name
            node.simdPosition = SIMD3<Float>(Float(part.center.x), Float(part.center.y), Float(part.center.z))
            node.simdOrientation = quaternion(part.orientation)
            if usesUnitShape(part.primitive) {
                node.simdScale = SIMD3<Float>(Float(part.size.x), Float(part.size.y), Float(part.size.z))
            }
            container.addChildNode(node)
        }
        return container
    }

    static func quaternion(_ value: simd_quatd) -> simd_quatf {
        simd_quatf(
            ix: Float(value.imag.x), iy: Float(value.imag.y), iz: Float(value.imag.z), r: Float(value.real)
        )
    }

    /// Cylinders, cones and ellipsoids are built once at unit size and scaled by the part
    /// node (SceneKit corrects the normals); boxes keep their real size so the chamfer of
    /// a rounded box is not stretched.
    static func usesUnitShape(_ primitive: ParametricPrimitive) -> Bool {
        switch primitive {
        case .box, .roundedBox: false
        case .cylinder, .cone, .ellipsoid: true
        }
    }

    // MARK: Geometry

    private struct ShapeKey: Hashable {
        var primitive: ParametricPrimitive
        /// `nil` for unit shapes (scaled by the node).
        var size: SIMD3<Double>?
    }

    private struct MaterialKey: Hashable {
        var role: ParametricMaterialRole
        var color: FurnitureColor
    }

    private struct DressedKey: Hashable {
        var shape: ShapeKey
        var material: MaterialKey
    }

    /// Shares geometry and materials inside one model. A shape needed with a second
    /// material gets a `copy()` of the geometry (shares the vertex data, own materials).
    @MainActor
    private struct GeometryPool {
        var shapes: [ShapeKey: SCNGeometry] = [:]
        var materials: [MaterialKey: SCNMaterial] = [:]
        var dressed: [DressedKey: SCNGeometry] = [:]

        mutating func geometry(for part: ParametricPart, color: FurnitureColor) -> SCNGeometry {
            let shapeKey = ShapeKey(
                primitive: part.primitive,
                size: ParametricSceneKitNodeBuilder.usesUnitShape(part.primitive) ? nil : part.size
            )
            let materialKey = MaterialKey(role: part.role, color: color)
            let key = DressedKey(shape: shapeKey, material: materialKey)
            if let existing = dressed[key] { return existing }

            let material = materials[materialKey] ?? ParametricSceneKitMaterials.material(for: part.role, color: color)
            materials[materialKey] = material
            let geometry: SCNGeometry
            if let base = shapes[shapeKey] {
                let copied = base.copy() as? SCNGeometry
                geometry = copied ?? ParametricSceneKitNodeBuilder.makeGeometry(shapeKey.primitive, size: part.size)
            } else {
                geometry = ParametricSceneKitNodeBuilder.makeGeometry(shapeKey.primitive, size: part.size)
                shapes[shapeKey] = geometry
            }
            geometry.materials = [material]
            dressed[key] = geometry
            return geometry
        }
    }

    /// A geometry filling `size` (boxes) or the unit box (other shapes).
    private static func makeGeometry(_ primitive: ParametricPrimitive, size: SIMD3<Double>) -> SCNGeometry {
        switch primitive {
        case .box:
            return SCNBox(
                width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0
            )
        case .roundedBox(let cornerRadius):
            let box = SCNBox(
                width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                chamferRadius: CGFloat(clampedChamfer(cornerRadius, size: size))
            )
            box.chamferSegmentCount = chamferSegmentCount
            return box
        case .cylinder:
            let cylinder = SCNCylinder(radius: 0.5, height: 1)
            cylinder.radialSegmentCount = radialSegmentCount
            return cylinder
        case .cone(let topScale):
            let scale = topScale.isFinite ? Swift.min(Swift.max(topScale, 0), 1) : 1
            let cone = SCNCone(topRadius: CGFloat(0.5 * scale), bottomRadius: 0.5, height: 1)
            cone.radialSegmentCount = radialSegmentCount
            return cone
        case .ellipsoid:
            let sphere = SCNSphere(radius: 0.5)
            sphere.segmentCount = sphereSegmentCount
            return sphere
        }
    }

    /// `radius` clamped to `0...half the shortest side`.
    static func clampedChamfer(_ radius: Double, size: SIMD3<Double>) -> Double {
        let shortest: Double = Swift.min(size.x, Swift.min(size.y, size.z))
        let limit: Double = Swift.max(shortest / 2, 0)
        guard radius.isFinite else { return 0 }
        return Swift.min(Swift.max(radius, 0), limit)
    }
}
