import SceneKit
import UIKit
import ScanSpaceKit

/// One `SCNGeometry` per (primitive, quantised size, segment count, material) and one
/// `SCNMaterial` per (role, colour), (surface finish, sidedness) or (finish pattern,
/// surface size), shared by every procedural model, the placed-item boxes and the plan
/// surfaces. A room with ten chairs of three kinds then uploads a handful of vertex
/// buffers instead of hundreds.
///
/// Bounded with `LRUCache` (entry counts plus a triangle budget for geometry) and emptied
/// on a memory warning (`PerformanceProbe`). Evicting an entry never breaks a scene: nodes
/// keep their own references, the entry is only no longer handed out.
///
/// Never change a handed-out geometry or material in place (that changes every model
/// using it); use node `opacity`, extra child nodes or a new key instead.
@MainActor
final class SceneKitResourceRegistry {
    static let shared = SceneKitResourceRegistry()

    nonisolated static let defaultGeometryLimit = 512
    nonisolated static let defaultMaterialLimit = 256
    /// Images of tile and plank patterns, at most 256 KB each.
    nonisolated static let defaultPatternImageLimit = 24
    /// Rough triangle budget of the shared geometry (see `SceneKitTriangleEstimate`).
    nonisolated static let defaultTriangleBudget = 400_000

    enum MaterialKey: Hashable {
        /// A procedural part (roughness, metalness and opacity follow from the role).
        case part(ParametricMaterialRole, FurnitureColor)
        /// A wall, floor, door, scanned object or plain placed-item box.
        case finish(SurfaceFinish, isDoubleSided: Bool)
        /// A tile or plank pattern (Phase 8) on a surface whose texture coordinates 0...1
        /// cover `size` metres. Make it with `SceneKitFinishMaterials.key(for:...)`, which
        /// rounds the size.
        case pattern(Scene3DSurfaceLook, size: SIMD2<Double>, isDoubleSided: Bool)
    }

    /// Sizes in shape keys are rounded to this step (metres, a tenth of a millimetre), so
    /// float noise from rotated or derived models does not split one shape into many.
    nonisolated static let sizeQuantum = 0.0001

    private struct ShapeKey: Hashable {
        var primitive: ParametricPrimitive
        /// `nil` for unit shapes (scaled by the part's node); quantised otherwise.
        var size: SIMD3<Double>?
        /// The one segment count that matters for the primitive.
        var segments: Int
    }

    private struct DressedKey: Hashable {
        var shape: ShapeKey
        var material: MaterialKey
    }

    /// Undressed shapes: the first geometry made for a shape; other materials get a
    /// `copy()` of it, which shares the vertex data.
    private var shapes: LRUCache<ShapeKey, SCNGeometry>
    /// Geometries with their material, as handed out.
    private var dressed: LRUCache<DressedKey, SCNGeometry>
    private var materials: LRUCache<MaterialKey, SCNMaterial>
    /// Pattern images by colour and pattern: materials for surfaces of different sizes
    /// share one image.
    private var patternImages: LRUCache<FinishPatternImageKey, UIImage>

    init(
        geometryLimit: Int = SceneKitResourceRegistry.defaultGeometryLimit,
        materialLimit: Int = SceneKitResourceRegistry.defaultMaterialLimit,
        triangleBudget: Int? = SceneKitResourceRegistry.defaultTriangleBudget,
        patternImageLimit: Int = SceneKitResourceRegistry.defaultPatternImageLimit
    ) {
        shapes = LRUCache(countLimit: geometryLimit, costLimit: triangleBudget)
        dressed = LRUCache(countLimit: geometryLimit, costLimit: triangleBudget)
        materials = LRUCache(countLimit: materialLimit)
        patternImages = LRUCache(countLimit: patternImageLimit)
    }

    /// Number of dressed geometries kept.
    var geometryCount: Int { dressed.count }
    var materialCount: Int { materials.count }
    var patternImageCount: Int { patternImages.count }

    /// The shared geometry of `primitive` filling `size` (boxes with rounded edges) or
    /// the unit box (every other shape; the caller scales its node by `size`), with the
    /// segment counts of `style` and the material of `materialKey`.
    func geometry(
        for primitive: ParametricPrimitive,
        size: SIMD3<Double>,
        style: ParametricRenderStyle,
        material materialKey: MaterialKey
    ) -> SCNGeometry {
        let isUnit = ParametricSceneKitNodeBuilder.usesUnitShape(primitive)
        let shapeSize = Self.quantised(size)
        let shapeKey = ShapeKey(
            primitive: primitive, size: isUnit ? nil : shapeSize, segments: style.segmentCount(for: primitive)
        )
        let key = DressedKey(shape: shapeKey, material: materialKey)
        if let existing = dressed.value(forKey: key) { return existing }

        let cost = SceneKitTriangleEstimate.triangles(for: primitive, segments: shapeKey.segments)
        let geometry: SCNGeometry
        if let base = shapes.value(forKey: shapeKey), let copied = base.copy() as? SCNGeometry {
            geometry = copied
        } else {
            geometry = Self.makeGeometry(primitive, size: shapeSize, segments: shapeKey.segments)
            shapes.insert(geometry, forKey: shapeKey, cost: cost)
        }
        geometry.materials = [material(for: materialKey)]
        dressed.insert(geometry, forKey: key, cost: cost)
        return geometry
    }

    /// The shared material for `key`.
    func material(for key: MaterialKey) -> SCNMaterial {
        if let cached = materials.value(forKey: key) { return cached }
        let made: SCNMaterial
        switch key {
        case .part(let role, let color):
            made = ParametricSceneKitMaterials.material(for: role, color: color)
        case .finish(let finish, let isDoubleSided):
            made = ParametricSceneKitMaterials.material(for: finish)
            made.isDoubleSided = isDoubleSided
        case .pattern(let look, let size, let isDoubleSided):
            made = patternMaterial(for: look, size: size)
            made.isDoubleSided = isDoubleSided
        }
        materials.insert(made, forKey: key)
        return made
    }

    /// The plain colour when the pattern cannot be drawn.
    private func patternMaterial(for look: Scene3DSurfaceLook, size: SIMD2<Double>) -> SCNMaterial {
        guard let layout = FinishPatternLayout(look.pattern) else {
            return ParametricSceneKitMaterials.material(for: SurfaceFinish(color: look.color, roughness: look.roughness))
        }
        let image = patternImage(for: FinishPatternImageKey(look), layout: layout)
        return SceneKitFinishMaterials.patternMaterial(for: look, layout: layout, image: image, size: size)
    }

    private func patternImage(for key: FinishPatternImageKey, layout: FinishPatternLayout) -> UIImage {
        if let cached = patternImages.value(forKey: key) { return cached }
        let image = FinishPatternImageRenderer.image(for: layout, color: key.color)
        patternImages.insert(image, forKey: key)
        return image
    }

    /// Forgets everything (memory warning). Scenes keep what they use.
    func removeAll() {
        shapes.removeAll()
        dressed.removeAll()
        materials.removeAll()
        patternImages.removeAll()
    }

    // MARK: Geometry

    /// `size` rounded to `sizeQuantum`; non-finite or non-positive sides become one quantum.
    nonisolated static func quantised(_ size: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3<Double>(quantisedSide(size.x), quantisedSide(size.y), quantisedSide(size.z))
    }

    private nonisolated static func quantisedSide(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return sizeQuantum }
        let steps: Double = (value / sizeQuantum).rounded()
        return Swift.max(steps, 1) * sizeQuantum
    }

    /// A geometry filling `size` (rounded boxes) or the unit box (other shapes).
    private static func makeGeometry(_ primitive: ParametricPrimitive, size: SIMD3<Double>, segments: Int) -> SCNGeometry {
        switch primitive {
        case .box:
            return SCNBox(width: 1, height: 1, length: 1, chamferRadius: 0)
        case .roundedBox(let cornerRadius):
            let box = SCNBox(
                width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z),
                chamferRadius: CGFloat(ParametricSceneKitNodeBuilder.clampedChamfer(cornerRadius, size: size))
            )
            box.chamferSegmentCount = Swift.max(1, segments)
            return box
        case .cylinder:
            let cylinder = SCNCylinder(radius: 0.5, height: 1)
            cylinder.radialSegmentCount = Swift.max(3, segments)
            return cylinder
        case .cone(let topScale):
            let scale = topScale.isFinite ? Swift.min(Swift.max(topScale, 0), 1) : 1
            let cone = SCNCone(topRadius: CGFloat(0.5 * scale), bottomRadius: 0.5, height: 1)
            cone.radialSegmentCount = Swift.max(3, segments)
            return cone
        case .ellipsoid:
            let sphere = SCNSphere(radius: 0.5)
            sphere.segmentCount = Swift.max(3, segments)
            return sphere
        }
    }
}

/// Rough triangle counts, for cache costs. Primitive geometries are estimated from their
/// segment counts (reading their elements would make SceneKit build the mesh on the CPU);
/// loaded meshes are counted from their elements.
@MainActor
enum SceneKitTriangleEstimate {
    static func triangles(for primitive: ParametricPrimitive, segments: Int) -> Int {
        let count = Swift.max(0, segments)
        switch primitive {
        case .box: return 12
        case .roundedBox: return roundedBox(segments: count)
        case .cylinder, .cone: return 4 * Swift.max(3, count)
        case .ellipsoid: return 2 * Swift.max(3, count) * Swift.max(3, count)
        }
    }

    static func triangles(of geometry: SCNGeometry) -> Int {
        switch geometry {
        case let box as SCNBox:
            return box.chamferRadius > 0 ? roundedBox(segments: box.chamferSegmentCount) : 12
        case let cylinder as SCNCylinder:
            return 4 * cylinder.radialSegmentCount
        case let cone as SCNCone:
            return 4 * cone.radialSegmentCount
        case let sphere as SCNSphere:
            return 2 * sphere.segmentCount * sphere.segmentCount
        case is SCNPlane:
            return 2
        default:
            var total = 0
            for index in 0..<geometry.elementCount {
                let element = geometry.element(at: index)
                switch element.primitiveType {
                case .triangles, .triangleStrip, .polygon: total += Swift.max(0, element.primitiveCount)
                default: break
                }
            }
            return total
        }
    }

    /// Triangles of every geometry in `node`'s subtree, `node` included (shared geometry
    /// counted per use).
    static func triangles(in node: SCNNode) -> Int {
        var total = 0
        // `enumerateHierarchy` visits the node itself and all its descendants.
        node.enumerateHierarchy { child, _ in
            if let geometry = child.geometry { total += triangles(of: geometry) }
        }
        return total
    }

    /// Six faces, twelve chamfered edges and eight rounded corners.
    private static func roundedBox(segments: Int) -> Int {
        let count = Swift.max(1, segments)
        return 12 + 24 * count + 8 * count * count
    }
}
