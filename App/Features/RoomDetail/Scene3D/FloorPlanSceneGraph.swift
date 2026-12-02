import Foundation
import SceneKit
import ScanSpaceKit

/// The layered SceneKit scene of a plan (docs/adr/0002, decision 5).
///
/// Root children, named by `Scene3DLayer`: `plan.floors` (one node per room id),
/// `plan.walls` (one parent per wall id holding its pieces), `plan.openings` (door and
/// window panels), `plan.objects` (scanned objects) and `layout.furniture` (placed items,
/// `FloorPlanFurnitureLayer`). When the plan changes, each layer is diffed by element id
/// (`Scene3DLayerDiff`) and only changed elements are rebuilt; the camera and the lights'
/// nodes stay, so the view never jumps.
@MainActor
final class FloorPlanSceneGraph {
    /// What `update(plan:appearance:)` did.
    enum PlanUpdate: Equatable {
        case unchanged
        /// The first plan: the caller frames the camera.
        case first
        /// A later plan: layers were diffed, the camera stays.
        case changed
    }

    // NOTE: Small on purpose; screen-space ambient occlusion costs a full-screen pass.
    // Set to 0 if the 3D view drops below 60 fps on device.
    static let ambientOcclusionIntensity: CGFloat = 0.35
    static let ambientOcclusionRadiusMeters: CGFloat = 0.25

    let scene = SCNScene()
    let cameraNode = SCNNode()
    let furniture: FloorPlanFurnitureLayer

    private let floorsRoot = FloorPlanSceneGraph.makeLayerRoot(.floors)
    private let wallsRoot = FloorPlanSceneGraph.makeLayerRoot(.walls)
    private let openingsRoot = FloorPlanSceneGraph.makeLayerRoot(.openings)
    private let objectsRoot = FloorPlanSceneGraph.makeLayerRoot(.objects)
    private let furnitureRoot: SCNNode

    private(set) var plan: FloorPlan?
    private(set) var shell = PlanShell()
    private var layers = Scene3DPlanLayers()
    private var appearance: Scene3DAppearance?
    private var floorNodes: [UUID: SCNNode] = [:]
    private var wallNodes: [UUID: SCNNode] = [:]
    private var openingNodes: [UUID: SCNNode] = [:]
    private var objectNodes: [UUID: SCNNode] = [:]
    private var materials: [SurfaceFinish: SCNMaterial] = [:]
    private var floorMaterials: [SurfaceFinish: SCNMaterial] = [:]
    private lazy var windowMaterial = ParametricSceneKitMaterials.windowGlass()
    private var keyLight: SCNNode?

    init() {
        let furnitureRoot = Self.makeLayerRoot(.furniture)
        self.furnitureRoot = furnitureRoot
        furniture = FloorPlanFurnitureLayer(root: furnitureRoot)
        for root in [floorsRoot, wallsRoot, openingsRoot, objectsRoot, furnitureRoot] {
            scene.rootNode.addChildNode(root)
        }
        let camera = SCNCamera()
        camera.screenSpaceAmbientOcclusionIntensity = Self.ambientOcclusionIntensity
        camera.screenSpaceAmbientOcclusionRadius = Self.ambientOcclusionRadiusMeters
        cameraNode.camera = camera
        cameraNode.name = "camera"
        scene.rootNode.addChildNode(cameraNode)
    }

    private static func makeLayerRoot(_ layer: Scene3DLayer) -> SCNNode {
        let node = SCNNode()
        node.name = layer.nodeName
        return node
    }

    // MARK: Plan

    /// Brings the plan layers up to date; rebuilds only elements whose ids are new or
    /// whose geometry changed (everything when the appearance changes).
    @discardableResult
    func update(plan: FloorPlan, appearance: Scene3DAppearance) -> PlanUpdate {
        let isFirst = self.plan == nil
        guard isFirst || plan != self.plan || appearance != self.appearance else { return .unchanged }
        let appearanceChanged = self.appearance != appearance
        self.plan = plan
        self.appearance = appearance
        let shell = PlanSolidBuilder.makeShell(for: plan)
        self.shell = shell
        let next = Scene3DPlanLayers(shell: shell)
        // A new appearance changes every material: rebuild every plan element.
        let previous = appearanceChanged ? Scene3DPlanLayers() : layers
        if appearanceChanged {
            materials.removeAll()
            floorMaterials.removeAll()
            removeAllPlanNodes()
        }

        floorNodes = synced(old: previous.floors, new: next.floors, nodes: floorNodes, root: floorsRoot) { id, floor in
            FloorPlanSceneBuilder.makeFloorNode(for: floor, material: self.floorMaterial(for: appearance.finish(for: .floor(id))))
        }
        wallNodes = synced(old: previous.walls, new: next.walls, nodes: wallNodes, root: wallsRoot) { id, pieces in
            FloorPlanSceneBuilder.makeWallNode(
                id: id, pieces: pieces, material: self.material(for: appearance.finish(for: .wall(id)))
            )
        }
        openingNodes = synced(old: previous.openings, new: next.openings, nodes: openingNodes, root: openingsRoot) { _, solid in
            FloorPlanSceneBuilder.makeOpeningNode(
                for: solid, doorMaterial: self.material(for: appearance.doorDefault), windowMaterial: self.windowMaterial
            )
        }
        objectNodes = synced(old: previous.objects, new: next.objects, nodes: objectNodes, root: objectsRoot) { _, solid in
            FloorPlanSceneBuilder.makeObjectNode(for: solid, material: self.material(for: appearance.objectDefault))
        }
        layers = next
        updateLighting()
        return isFirst ? .first : .changed
    }

    /// Hides or shows the scanned objects.
    func setObjectsHidden(_ hidden: Bool) {
        if objectsRoot.isHidden != hidden { objectsRoot.isHidden = hidden }
    }

    /// Sets the opacity of every wall (its parent node, so all its pieces fade together).
    /// Main actor only, like every other change to the scene's nodes.
    func setWallOpacities(_ opacity: (UUID) -> Double) {
        for (id, node) in wallNodes {
            let value = CGFloat(opacity(id))
            if node.opacity != value { node.opacity = value }
        }
    }

    /// Plan-space centre of the shell (the cut-away reference point).
    var planCenter: PlanPoint {
        shell.bounds?.center ?? .zero
    }

    /// The largest of width, depth and height (metres, at least 1).
    var extent: Double {
        Scene3DCamera.extent(bounds: shell.bounds, maxHeight: shell.maxHeight)
    }

    func cameraPose(for preset: Scene3DCameraPreset, aspectRatio: Double) -> Scene3DCameraPose {
        Scene3DCamera.pose(
            for: preset,
            bounds: shell.bounds,
            maxHeight: shell.maxHeight,
            roomOutlines: plan?.rooms.map(\.polygon) ?? [],
            aspectRatio: aspectRatio
        )
    }

    // MARK: Hit testing

    /// The placement under a tap, given SceneKit's hits from nearest to farthest.
    /// See-through walls and window panes let the tap pass; any other plan element in
    /// front (or empty floor) means "no item".
    func placementID(forHits nodes: [SCNNode]) -> UUID? {
        for node in nodes {
            guard case let (layer, element)? = classify(node) else { continue }
            switch layer {
            case .furniture:
                return furniture.placementID(forWrapper: element)
            case .walls where element.opacity < 0.5:
                continue
            case .openings:
                continue
            case .floors, .walls, .objects:
                return nil
            }
        }
        return nil
    }

    /// The layer a hit node belongs to and its element node (direct child of the layer root).
    private func classify(_ node: SCNNode) -> (Scene3DLayer, SCNNode)? {
        var current = node
        while let parent = current.parent {
            if let layer = layer(ofRoot: parent) { return (layer, current) }
            current = parent
        }
        return nil
    }

    private func layer(ofRoot node: SCNNode) -> Scene3DLayer? {
        if node === furnitureRoot { return .furniture }
        if node === wallsRoot { return .walls }
        if node === openingsRoot { return .openings }
        if node === objectsRoot { return .objects }
        if node === floorsRoot { return .floors }
        return nil
    }

    // MARK: Helpers

    /// `nodes` updated for the diff of `old` → `new`: removed and changed nodes leave the
    /// layer, new and changed elements are built with `make` (which may return `nil`).
    private func synced<Value: Equatable>(
        old: [UUID: Value],
        new: [UUID: Value],
        nodes: [UUID: SCNNode],
        root: SCNNode,
        make: (UUID, Value) -> SCNNode?
    ) -> [UUID: SCNNode] {
        let diff = Scene3DLayerDiff(old: old, new: new)
        guard !diff.isEmpty else { return nodes }
        var result = nodes
        for id in diff.removed.union(diff.changed) {
            result.removeValue(forKey: id)?.removeFromParentNode()
        }
        for id in diff.needsBuilding {
            guard let value = new[id], let node = make(id, value) else { continue }
            root.addChildNode(node)
            result[id] = node
        }
        return result
    }

    private func removeAllPlanNodes() {
        for nodes in [floorNodes, wallNodes, openingNodes, objectNodes] {
            nodes.values.forEach { $0.removeFromParentNode() }
        }
        floorNodes = [:]
        wallNodes = [:]
        openingNodes = [:]
        objectNodes = [:]
    }

    /// One shared material per finish.
    private func material(for finish: SurfaceFinish) -> SCNMaterial {
        if let cached = materials[finish] { return cached }
        let material = ParametricSceneKitMaterials.material(for: finish)
        materials[finish] = material
        return material
    }

    /// Floors are drawn from both sides (plan and SceneKit windings differ).
    private func floorMaterial(for finish: SurfaceFinish) -> SCNMaterial {
        if let cached = floorMaterials[finish] { return cached }
        let material = ParametricSceneKitMaterials.material(for: finish)
        material.isDoubleSided = true
        floorMaterials[finish] = material
        return material
    }

    /// Installs the lighting rig once and keeps the key light aimed at the plan.
    private func updateLighting() {
        let bounds = shell.bounds ?? PlanBounds(minX: -1, minZ: -1, maxX: 1, maxZ: 1)
        let center = SIMD3<Float>(Float(bounds.center.x), Float(shell.maxHeight / 2), Float(bounds.center.z))
        let radius = Float(extent * 0.75)
        guard let keyLight else {
            keyLight = SceneKitLightingRig.install(in: scene, center: center, radius: radius)
            return
        }
        keyLight.simdPosition = center + SceneKitLightingRig.keyDirection * (radius * 4)
        keyLight.simdLook(at: center)
        keyLight.light?.maximumShadowDistance = CGFloat(radius * 8)
        keyLight.light?.orthographicScale = CGFloat(radius * 1.2)
    }
}
