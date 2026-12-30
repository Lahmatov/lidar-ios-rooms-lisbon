import SceneKit
import UIKit
import ScanSpaceKit

/// Node factories for the layout's layered 3D scene (`FloorPlanSceneGraph`): floors,
/// walls (one parent per wall id holding its pieces), door and window panels, scanned
/// objects, placed catalog items and the selection outline. Stateless; the graph decides
/// what to build and when.
@MainActor
enum FloorPlanSceneBuilder {
    /// Name given to scanned object nodes.
    static let objectNodeName = "plan.object"
    /// Name of the node that holds every placed catalog item.
    static let furnitureRootName = Scene3DLayer.furniture.nodeName
    /// Name of a placed item's visible content (model, procedural model or box) inside
    /// its wrapper; swapped when an attached model finishes loading.
    static let furnitureContentName = "layout.furniture.content"
    static let selectionOutlineName = "layout.selection"

    /// Slight rounding of scanned object boxes, so they catch the light like furniture.
    static let objectChamferMeters: CGFloat = 0.01

    /// Name given to the ceiling nodes of rooms with a ceiling finish.
    static let ceilingNodeName = "plan.ceiling"

    // MARK: Plan layers

    /// The floor of one room (flat, `y == 0`, receives shadows, casts none); `nil` for an
    /// outline that can't be triangulated.
    static func makeFloorNode(for floor: PlanFloor, material: SCNMaterial) -> SCNNode? {
        let points = floor.polygon.map { SIMD2<Float>(Float($0.x), Float($0.z)) }
        guard let indices = PolygonTriangulator.triangulate(outer: points), !indices.isEmpty else { return nil }
        let geometry = makeFlatGeometry(points: points, indices: indices, normalY: 1)
        // Winding differs between plan and SceneKit conventions, so the floor material is
        // double-sided (see `FloorPlanSceneGraph.floorMaterial`).
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = floor.roomID.uuidString
        node.castsShadow = false
        return node
    }

    /// The ceiling of one room (Phase 8): flat, `height` metres above the floor, visible
    /// from below only, so the camera above the plan looks through it. Casts no shadow.
    /// `nil` for an outline that can't be triangulated or an unusable height.
    static func makeCeilingNode(for floor: PlanFloor, height: Double, material: SCNMaterial) -> SCNNode? {
        guard height.isFinite, height > 0 else { return nil }
        let points = floor.polygon.map { SIMD2<Float>(Float($0.x), Float($0.z)) }
        guard let indices = PolygonTriangulator.triangulate(outer: points), !indices.isEmpty else { return nil }
        let geometry = makeFlatGeometry(points: points, indices: downwardFacing(indices, points: points), normalY: -1)
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.name = ceilingNodeName
        node.position = SCNVector3(0, Float(height), 0)
        node.castsShadow = false
        return node
    }

    /// A horizontal polygon at `y == 0`. The texture coordinates are the plan's x and z in
    /// metres, so a pattern has its real size and runs on from room to room.
    private static func makeFlatGeometry(points: [SIMD2<Float>], indices: [Int], normalY: Float) -> SCNGeometry {
        let vertices = points.map { SCNVector3($0.x, 0, $0.y) }
        let normals = points.map { _ in SCNVector3(0, normalY, 0) }
        let coordinates = points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
        return SCNGeometry(
            sources: [
                SCNGeometrySource(vertices: vertices),
                SCNGeometrySource(normals: normals),
                SCNGeometrySource(textureCoordinates: coordinates),
            ],
            elements: [SCNGeometryElement(indices: indices.map { Int32($0) }, primitiveType: .triangles)]
        )
    }

    /// `indices` with every triangle wound so that its front (counter-clockwise) side
    /// faces down. `points` are (x, z) pairs.
    static func downwardFacing(_ indices: [Int], points: [SIMD2<Float>]) -> [Int] {
        var result = indices
        for start in stride(from: 0, to: indices.count - 2, by: 3) {
            let origin = points[indices[start]]
            let first = points[indices[start + 1]] - origin
            let second = points[indices[start + 2]] - origin
            // The y component of the 3D cross product first x second.
            let normalY = first.y * second.x - first.x * second.y
            if normalY > 0 { result.swapAt(start + 1, start + 2) }
        }
        return result
    }

    /// One parent node per wall id, holding its pieces (cut around doors and windows).
    /// Fading a wall sets the parent's `opacity`.
    static func makeWallNode(id: UUID, pieces: [PlanSolid], material: SCNMaterial) -> SCNNode {
        let parent = SCNNode()
        parent.name = id.uuidString
        for piece in pieces {
            let node = makeBoxNode(for: piece, material: material)
            // Walls would throw the whole room into shade from a low key light.
            node.castsShadow = false
            parent.addChildNode(node)
        }
        return parent
    }

    /// A door leaf or window pane.
    static func makeOpeningNode(for solid: PlanSolid, doorMaterial: SCNMaterial, windowMaterial: SCNMaterial) -> SCNNode {
        let material = solid.kind == .window ? windowMaterial : doorMaterial
        let node = makeBoxNode(for: solid, material: material)
        node.name = solid.elementID.uuidString
        node.castsShadow = false
        return node
    }

    /// A scanned object: the furniture model of its category (in `color`) in its measured
    /// size, standing at its elevation; a slightly rounded box of `material` when the
    /// category has no model (fireplace, stairs, unknown).
    static func makeObjectNode(
        for solid: PlanSolid,
        color: FurnitureColor,
        material: SCNMaterial,
        parametricCache: ParametricNodeCache,
        style: ParametricRenderStyle
    ) -> SCNNode {
        guard let request = ParametricModelRequest(scannedSolid: solid, color: color) else {
            return makeObjectBox(for: solid, material: material)
        }
        let node = SCNNode()
        node.name = objectNodeName
        // Models stand on `y == 0`; the solid's centre is half its height above its bottom.
        let bottom: Double = solid.center.y - solid.size.y / 2
        node.position = SCNVector3(Float(solid.center.x), Float(bottom), Float(solid.center.z))
        node.eulerAngles.y = Float(solid.rotationRadians)
        node.addChildNode(parametricCache.node(for: request, style: style))
        return node
    }

    private static func makeObjectBox(for solid: PlanSolid, material: SCNMaterial) -> SCNNode {
        let shortest = CGFloat(Swift.min(solid.size.x, Swift.min(solid.size.y, solid.size.z)))
        let node = makeBoxNode(for: solid, material: material, chamfer: Swift.min(objectChamferMeters, shortest / 2))
        node.name = objectNodeName
        return node
    }

    private static func makeBoxNode(for solid: PlanSolid, material: SCNMaterial, chamfer: CGFloat = 0) -> SCNNode {
        let box = SCNBox(
            width: CGFloat(solid.size.x), height: CGFloat(solid.size.y), length: CGFloat(solid.size.z),
            chamferRadius: chamfer
        )
        box.materials = [material]
        let node = SCNNode(geometry: box)
        node.position = SCNVector3(Float(solid.center.x), Float(solid.center.y), Float(solid.center.z))
        node.eulerAngles.y = Float(solid.rotationRadians)
        return node
    }

    // MARK: Placed furniture

    /// The wrapper of a placed item: stands at `(center.x, baseElevation, center.z)`, turned by
    /// `rotationRadians` about +Y, named with the placement id (tap selection walks up to
    /// it). Its content is set with `setContent(_:of:)`.
    static func makeFurnitureWrapper(for solid: PlacedFurnitureSolid) -> SCNNode {
        let wrapper = SCNNode()
        wrapper.name = solid.id.uuidString
        applyPose(of: solid, to: wrapper)
        return wrapper
    }

    /// Replaces the wrapper's content (keeps other children such as the selection outline).
    static func setContent(_ content: SCNNode, of wrapper: SCNNode) {
        for child in wrapper.childNodes where child.name == furnitureContentName {
            child.removeFromParentNode()
        }
        content.name = furnitureContentName
        wrapper.addChildNode(content)
    }

    /// What to show while there is no loaded model: the procedural model (in `style`)
    /// when the solid has a request, else the plain box in the item's colour.
    static func makePlaceholderContent(
        for solid: PlacedFurnitureSolid,
        parametricCache: ParametricNodeCache,
        style: ParametricRenderStyle = .standard
    ) -> SCNNode {
        if let request = solid.parametric {
            return parametricCache.node(for: request, style: style)
        }
        return makeFurnitureBox(for: solid)
    }

    /// Moves and turns a wrapper to the solid's committed pose. Position and yaw come from
    /// `FurniturePose3D`, the mapping the AR try-on uses too.
    static func applyPose(of solid: PlacedFurnitureSolid, to node: SCNNode) {
        apply(FurniturePose3D(solid: solid), to: node)
    }

    /// Moves and turns a wrapper to the live gesture pose (nothing else changes; an item
    /// standing on another keeps its height until the gesture ends).
    static func applyPose(_ pose: LivePlacementPose, to node: SCNNode) {
        let values = [pose.position.x, pose.position.z, pose.rotationRadians]
        guard values.allSatisfy(\.isFinite) else { return }
        apply(FurniturePose3D(livePose: pose, baseElevation: Double(node.position.y)), to: node)
    }

    private static func apply(_ pose: FurniturePose3D, to node: SCNNode) {
        let position = pose.floatPosition
        node.position = SCNVector3(position.x, position.y, position.z)
        node.eulerAngles = SCNVector3(0, Float(pose.yawRadians), 0)
    }

    /// The plain box in the item's colour: the shared unit box and the shared material of
    /// the colour (`SceneKitResourceRegistry`), scaled to the item's size.
    static func makeFurnitureBox(
        for solid: PlacedFurnitureSolid, registry: SceneKitResourceRegistry = .shared
    ) -> SCNNode {
        let finish = SurfaceFinish(color: solid.color, roughness: 0.8)
        let geometry = registry.geometry(
            for: .box, size: solid.size, style: .standard, material: .finish(finish, isDoubleSided: false)
        )
        let boxNode = SCNNode(geometry: geometry)
        boxNode.position = SCNVector3(0, Float(solid.size.y / 2), 0)
        let sides = [solid.size.x, solid.size.y, solid.size.z].map { $0.isFinite && $0 > 0 ? Float($0) : Float(0.01) }
        boxNode.simdScale = SIMD3<Float>(sides[0], sides[1], sides[2])
        let content = SCNNode()
        content.addChildNode(boxNode)
        return content
    }

    /// Scales `model` so its bounding box is exactly `size` (metres, local X/Y/Z), resting
    /// on `y == 0` with its footprint centred on the origin. `false` for a model without
    /// a usable bounding box (then the caller keeps the placeholder).
    static func fit(_ model: SCNNode, to size: SIMD3<Double>) -> Bool {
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

    // MARK: Selection

    // NOTE: Metal draws `.line` primitives one pixel wide, so the box edges are a hint;
    // the floor frame (real geometry) is what stays visible. Check contrast on device.
    static let outlineColor = UIColor.systemBlue
    static let outlineMarginMeters: Double = 0.03
    static let outlineBarWidthMeters: Double = 0.03
    static let outlineBarHeightMeters: Double = 0.006

    /// A selection marker for an item of `size` (wrapper space): the 12 edges of a
    /// slightly larger box plus a flat frame on the floor around the footprint, both in
    /// an unlit accent colour, so the selection shows by shape, not by colour alone.
    static func makeSelectionOutline(size: SIMD3<Double>) -> SCNNode {
        let outline = SCNNode()
        outline.name = selectionOutlineName
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = outlineColor
        material.isDoubleSided = true

        let margin = outlineMarginMeters
        let halfWidth = Float(size.x / 2 + margin)
        let halfDepth = Float(size.z / 2 + margin)
        let top = Float(size.y + margin)
        outline.addChildNode(makeEdgeBox(halfWidth: halfWidth, halfDepth: halfDepth, top: top, material: material))
        for bar in makeFloorFrame(halfWidth: halfWidth, halfDepth: halfDepth, material: material) {
            outline.addChildNode(bar)
        }
        outline.enumerateHierarchy { node, _ in node.castsShadow = false }
        outline.renderingOrder = 10
        return outline
    }

    private static func makeEdgeBox(halfWidth: Float, halfDepth: Float, top: Float, material: SCNMaterial) -> SCNNode {
        let corners: [SCNVector3] = [
            SCNVector3(-halfWidth, 0, -halfDepth), SCNVector3(halfWidth, 0, -halfDepth),
            SCNVector3(halfWidth, 0, halfDepth), SCNVector3(-halfWidth, 0, halfDepth),
            SCNVector3(-halfWidth, top, -halfDepth), SCNVector3(halfWidth, top, -halfDepth),
            SCNVector3(halfWidth, top, halfDepth), SCNVector3(-halfWidth, top, halfDepth),
        ]
        let indices: [Int32] = [
            0, 1, 1, 2, 2, 3, 3, 0,
            4, 5, 5, 6, 6, 7, 7, 4,
            0, 4, 1, 5, 2, 6, 3, 7,
        ]
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: corners)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .line)]
        )
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    private static func makeFloorFrame(halfWidth: Float, halfDepth: Float, material: SCNMaterial) -> [SCNNode] {
        let bar = Float(outlineBarWidthMeters)
        let height = Float(outlineBarHeightMeters)
        let fullWidth = halfWidth * 2 + bar
        let fullDepth = halfDepth * 2 + bar
        // (centre x, centre z, size x, size z) of the four sides.
        let sides: [(Float, Float, Float, Float)] = [
            (0, -halfDepth, fullWidth, bar), (0, halfDepth, fullWidth, bar),
            (-halfWidth, 0, bar, fullDepth), (halfWidth, 0, bar, fullDepth),
        ]
        return sides.map { side in
            let box = SCNBox(
                width: CGFloat(side.2), height: CGFloat(height), length: CGFloat(side.3), chamferRadius: 0
            )
            box.materials = [material]
            let node = SCNNode(geometry: box)
            node.position = SCNVector3(side.0, height / 2, side.1)
            return node
        }
    }
}
