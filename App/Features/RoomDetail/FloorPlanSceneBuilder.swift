import SceneKit
import UIKit
import ScanSpaceKit

/// Builds the SceneKit scene for a `PlanShell`: one box node per solid plus flat floors.
enum FloorPlanSceneBuilder {
    /// Name given to object nodes, so they can be found again.
    static let objectNodeName = "plan.object"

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
}
