import SceneKit
import UIKit
import ScanSpaceKit

/// Builds the SceneKit scene for a `PlanShell`: one box node per solid plus flat floors,
/// and one node per placed catalog item (`PlacedFurnitureSolid`).
enum FloorPlanSceneBuilder {
    /// Name given to object nodes, so they can be found again.
    static let objectNodeName = "plan.object"
    /// Name of the node that holds every placed catalog item.
    static let furnitureRootName = "layout.furniture"

    static func makeScene(for shell: PlanShell) -> (scene: SCNScene, objectNodes: [SCNNode]) {
        let scene = SCNScene()
        var objectNodes: [SCNNode] = []
        for floor in shell.floors {
            if let node = makeFloorNode(for: floor) { scene.rootNode.addChildNode(node) }
        }
        for solid in shell.solids {
            let node = makeNode(for: solid)
            scene.rootNode.addChildNode(node)
            if solid.kind == .object { objectNodes.append(node) }
        }
        return (scene, objectNodes)
    }

    private static func makeNode(for solid: PlanSolid) -> SCNNode {
        let box = SCNBox(
            width: CGFloat(solid.size.x), height: CGFloat(solid.size.y), length: CGFloat(solid.size.z),
            chamferRadius: 0
        )
        box.materials = [material(for: solid.kind)]
        let node = SCNNode(geometry: box)
        node.position = SCNVector3(Float(solid.center.x), Float(solid.center.y), Float(solid.center.z))
        node.eulerAngles.y = Float(solid.rotationRadians)
        if solid.kind == .object { node.name = objectNodeName }
        return node
    }

    private static func material(for kind: PlanSolid.Kind) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .blinn
        switch kind {
        case .wall:
            material.diffuse.contents = UIColor.systemGray5
        case .door:
            material.diffuse.contents = UIColor.systemOrange
        case .window:
            material.diffuse.contents = UIColor.systemBlue
            material.transparency = 0.35
            material.isDoubleSided = true
            material.writesToDepthBuffer = false
        case .object:
            material.diffuse.contents = UIColor.systemGray2
        }
        return material
    }

    private static func makeFloorNode(for floor: PlanFloor) -> SCNNode? {
        let points = floor.polygon.map { SIMD2<Float>(Float($0.x), Float($0.z)) }
        guard let indices = PolygonTriangulator.triangulate(outer: points), !indices.isEmpty else { return nil }
        let vertices = points.map { SCNVector3($0.x, 0, $0.y) }
        let normals = points.map { _ in SCNVector3(0, 1, 0) }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices.map { Int32($0) }, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = UIColor.systemGray4
        // Winding differs between plan and SceneKit conventions, so draw both sides.
        material.isDoubleSided = true
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    // MARK: Placed furniture

    /// The parent of all placed items; added once per scene.
    @MainActor
    static func makeFurnitureRoot() -> SCNNode {
        let node = SCNNode()
        node.name = furnitureRootName
        return node
    }

    /// One node for a placed item: a wrapper standing at `(center.x, 0, center.z)`,
    /// turned by `rotationRadians` about +Y, holding either the catalog model scaled to
    /// `solid.size` or, when there is no loadable model, a box in the item's colour.
    /// Move or turn it later with `applyPose(of:to:)`.
    @MainActor
    static func makeFurnitureNode(
        for solid: PlacedFurnitureSolid,
        catalogDirectory: URL?,
        cache: FurnitureModelNodeCache
    ) -> SCNNode {
        let wrapper = SCNNode()
        wrapper.name = solid.id.uuidString
        if let path = solid.modelPath, let catalogDirectory,
           let model = cache.node(forRelativePath: path, inCatalog: catalogDirectory),
           fit(model, to: solid.size) {
            wrapper.addChildNode(model)
        } else {
            wrapper.addChildNode(makeFurnitureBox(for: solid))
        }
        applyPose(of: solid, to: wrapper)
        return wrapper
    }

    /// Moves and turns a node made by `makeFurnitureNode` (size, colour and model stay).
    @MainActor
    static func applyPose(of solid: PlacedFurnitureSolid, to node: SCNNode) {
        node.position = SCNVector3(Float(solid.center.x), 0, Float(solid.center.z))
        node.eulerAngles = SCNVector3(0, Float(solid.rotationRadians), 0)
    }

    @MainActor
    private static func makeFurnitureBox(for solid: PlacedFurnitureSolid) -> SCNNode {
        let box = SCNBox(
            width: CGFloat(solid.size.x), height: CGFloat(solid.size.y), length: CGFloat(solid.size.z),
            chamferRadius: 0
        )
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = UIColor(
            red: CGFloat(solid.color.red), green: CGFloat(solid.color.green), blue: CGFloat(solid.color.blue), alpha: 1
        )
        box.materials = [material]
        let node = SCNNode(geometry: box)
        node.position = SCNVector3(0, Float(solid.size.y / 2), 0)
        return node
    }

    /// Scales `model` so its bounding box is exactly `size` (metres, local X/Y/Z), resting
    /// on `y == 0` with its footprint centred on the origin. `false` for a model without
    /// a usable bounding box (then the caller shows a box instead).
    @MainActor
    private static func fit(_ model: SCNNode, to size: SIMD3<Double>) -> Bool {
        // NOTE: `boundingBox` of a node without geometry covers its child nodes; check
        // with a multi-part model that the fitted size matches the item's dimensions.
        let (minimum, maximum) = model.boundingBox
        let extent = SIMD3<Double>(
            Double(maximum.x - minimum.x), Double(maximum.y - minimum.y), Double(maximum.z - minimum.z)
        )
        let usable = [extent.x, extent.y, extent.z, size.x, size.y, size.z].allSatisfy { $0.isFinite && $0 > 1e-6 }
        guard usable else { return false }
        let scale = size / extent
        let centerX = Double(minimum.x + maximum.x) / 2
        let centerZ = Double(minimum.z + maximum.z) / 2
        let bottom = Double(minimum.y)
        model.scale = SCNVector3(Float(scale.x), Float(scale.y), Float(scale.z))
        model.position = SCNVector3(
            Float(-centerX * scale.x), Float(-bottom * scale.y), Float(-centerZ * scale.z)
        )
        return true
    }
}
