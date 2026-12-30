import Foundation
import os
import SceneKit
import ScanSpaceKit

/// The layered SceneKit scene of a plan (docs/adr/0002, decision 5).
///
/// Root children, named by `Scene3DLayer`: `plan.floors` (one node per room id),
/// `plan.walls` (one parent per wall id holding its pieces), `plan.openings` (door and
/// window panels), `plan.objects` (scanned objects, drawn as their category's procedural
/// model in the style of `setObjectStyle(_:)`) and `layout.furniture` (placed items,
/// `FloorPlanFurnitureLayer`). When the plan changes, each layer is diffed by element id
/// (`Scene3DLayerDiff`) and only changed elements are rebuilt; the camera and the lights'
/// nodes stay, so the view never jumps.
///
/// Draw calls (Phase 7): the floors are drawn as one merged node (`flattenedClone()`),
/// and so are the walls while they are solid; the per-element nodes stay in the layer,
/// hidden, as the source for diffing and for the wall fader, which needs one node per
/// wall in the cut-away and see-through modes. Materials come from
/// `SceneKitResourceRegistry`; the camera and the key light follow `apply(_:)`.
///
/// Finishes (Phase 8): `apply(finishes:quality:)` swaps materials on the existing nodes
/// (`FloorPlanSceneGraph+Finishes.swift`); it never rebuilds them or moves the camera.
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

    // Screen-space ambient occlusion costs a full-screen pass: its intensity comes from
    // `Scene3DRenderSettings` (0 in Fast, small in Nice).
    static let ambientOcclusionRadiusMeters: CGFloat = 0.25
    static let mergedFloorsName = "plan.floors.merged"
    static let mergedWallsName = "plan.walls.merged"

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
    private(set) var layers = Scene3DPlanLayers()
    private(set) var appearance: Scene3DAppearance?
    private(set) var floorNodes: [UUID: SCNNode] = [:]
    private(set) var wallNodes: [UUID: SCNNode] = [:]
    private var openingNodes: [UUID: SCNNode] = [:]
    private var objectNodes: [UUID: SCNNode] = [:]
    /// The wall of every door and window, so a panel fades with its wall.
    private var wallIDsByOpening: [UUID: UUID] = [:]
    /// Detail level and quality of the scanned objects' models.
    private var objectStyle = ParametricRenderStyle.standard
    let registry: SceneKitResourceRegistry
    private let parametricCache: ParametricNodeCache
    private lazy var windowMaterial = ParametricSceneKitMaterials.windowGlass()
    private var keyLight: SCNNode?
    private var lightRadius: Float = 1
    private var renderSettings = Scene3DRenderSettings.fast
    private var wallMode = Scene3DWallDisplayMode.cutAway
    /// The floors as one node; the per-room nodes are hidden while it exists.
    private var mergedFloors: SCNNode?
    /// The walls as one node in the solid mode; the per-wall nodes are hidden meanwhile.
    private var mergedWalls: SCNNode?
    /// Set once a merge came back empty: later refreshes skip the clone-and-flatten work
    /// and the layers keep their own nodes.
    private var isMergeUnavailable = false
    /// Ceilings of rooms with a ceiling finish. Not a `Scene3DLayer`: taps ignore them.
    let ceilingsRoot = SCNNode()
    /// Written only by `FloorPlanSceneGraph+Finishes.swift`.
    var finishState = FinishState()

    init(registry: SceneKitResourceRegistry? = nil, parametricCache: ParametricNodeCache? = nil) {
        self.registry = registry ?? .shared
        let models = parametricCache ?? .shared
        self.parametricCache = models
        let furnitureRoot = Self.makeLayerRoot(.furniture)
        self.furnitureRoot = furnitureRoot
        furniture = FloorPlanFurnitureLayer(root: furnitureRoot, parametricCache: models)
        for root in [floorsRoot, wallsRoot, openingsRoot, objectsRoot, furnitureRoot] {
            scene.rootNode.addChildNode(root)
        }
        ceilingsRoot.name = Self.ceilingsRootName
        scene.rootNode.addChildNode(ceilingsRoot)
        let camera = SCNCamera()
        SceneKitViewSettings.apply(renderSettings, to: camera, usesAmbientOcclusion: true)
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

    // MARK: Render settings

    /// Ambient occlusion, HDR and the key light's shadows of `settings` (the graphics
    /// quality). The lighting rig stays installed: only the shadow parameters change.
    func apply(_ settings: Scene3DRenderSettings) {
        renderSettings = settings
        if let camera = cameraNode.camera {
            SceneKitViewSettings.apply(settings, to: camera, usesAmbientOcclusion: true)
        }
        if let light = keyLight?.light {
            SceneKitLightingRig.configureShadows(
                of: light, shadows: SceneKitLightingRig.Shadows(settings.shadows), radius: lightRadius
            )
        }
    }

    /// Merges the walls into one node in the solid mode; the other modes fade single
    /// walls, so they keep one node per wall.
    func setWallMode(_ mode: Scene3DWallDisplayMode) {
        guard mode != wallMode else { return }
        wallMode = mode
        refreshMergedWalls()
    }

    /// Rebuilds the scanned objects' models when the quality or the detail level (it
    /// depends on how much furniture the scene shows) changes.
    /// - Returns: `true` when objects were rebuilt.
    @discardableResult
    func setObjectStyle(_ style: ParametricRenderStyle) -> Bool {
        guard style != objectStyle else { return false }
        objectStyle = style
        guard let appearance, !layers.objects.isEmpty else { return false }
        objectNodes.values.forEach { $0.removeFromParentNode() }
        objectNodes = synced(old: [:], new: layers.objects, nodes: [:], root: objectsRoot) { _, solid in
            self.makeObjectNode(for: solid, appearance: appearance)
        }
        return true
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
            self.makeObjectNode(for: solid, appearance: appearance)
        }
        layers = next
        wallIDsByOpening = Scene3DWallVisibility.wallIDsByFeature(of: plan)
        // Rebuilt nodes carry the standard materials: dress them before the merges.
        dressAllSurfaces()
        refreshMergedFloors()
        refreshMergedWalls()
        updateLighting()
        return isFirst ? .first : .changed
    }

    /// Hides or shows the scanned objects.
    func setObjectsHidden(_ hidden: Bool) {
        if objectsRoot.isHidden != hidden { objectsRoot.isHidden = hidden }
    }

    /// Sets the opacity of every wall (its parent node, so all its pieces fade together)
    /// and of the doors and windows in it; a panel without a wall stays opaque.
    /// Main actor only, like every other change to the scene's nodes.
    func setWallOpacities(_ opacity: (UUID) -> Double) {
        for (id, node) in wallNodes {
            let value = CGFloat(opacity(id))
            if node.opacity != value { node.opacity = value }
        }
        for (id, node) in openingNodes {
            var value: CGFloat = 1
            if let wallID = wallIDsByOpening[id], wallNodes[wallID] != nil { value = CGFloat(opacity(wallID)) }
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
    func synced<Value: Equatable>(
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

    // MARK: Merged layers

    func refreshMergedFloors() {
        mergedFloors?.removeFromParentNode()
        mergedFloors = merged(Array(floorNodes.values), name: Self.mergedFloorsName)
        if let mergedFloors { floorsRoot.addChildNode(mergedFloors) }
        Self.setHidden(mergedFloors != nil, floorNodes.values)
    }

    func refreshMergedWalls() {
        mergedWalls?.removeFromParentNode()
        mergedWalls = wallMode == .solid ? merged(Array(wallNodes.values), name: Self.mergedWallsName) : nil
        if let mergedWalls { wallsRoot.addChildNode(mergedWalls) }
        Self.setHidden(mergedWalls != nil, wallNodes.values)
    }

    /// `mergedNode(of:name:)`, skipped once a merge came back empty. The first empty merge
    /// is logged, so a device run shows which of the two paths is taken.
    private func merged(_ nodes: [SCNNode], name: String) -> SCNNode? {
        guard !isMergeUnavailable, !nodes.isEmpty else { return nil }
        if let node = Self.mergedNode(of: nodes, name: name) { return node }
        isMergeUnavailable = true
        Self.log.notice("Merged \(name, privacy: .public) node came back empty; drawing separate nodes.")
        return nil
    }

    private static let log = Logger(subsystem: "ScanSpace", category: "Scene3D")

    /// One node drawing all of `nodes` (visible, opaque clones flattened into a single
    /// geometry with one element per material); `nil` when there is nothing to merge or
    /// the merge came back empty.
    /// The merged node is a direct child of its layer root, so a tap on it is classified
    /// like a tap on any element of that layer.
    // NOTE: `flattenedClone()` is assumed to keep one geometry element per source
    // material (per-room floor finishes, wall finishes). Check the colours on device.
    private static func mergedNode(of nodes: [SCNNode], name: String) -> SCNNode? {
        guard !nodes.isEmpty else { return nil }
        let source = SCNNode()
        for node in nodes {
            // Clones share geometry and materials; only their own flags change.
            let copy = node.clone()
            copy.isHidden = false
            copy.opacity = 1
            source.addChildNode(copy)
        }
        let merged = source.flattenedClone()
        // An empty merge is never shown (the simulator returned one); the layer keeps its
        // own nodes then.
        guard merged.geometry != nil, ParametricSceneKitNodeBuilder.hasExtent(merged) else { return nil }
        merged.name = name
        merged.castsShadow = false
        return merged
    }

    private static func setHidden(_ hidden: Bool, _ nodes: Dictionary<UUID, SCNNode>.Values) {
        for node in nodes where node.isHidden != hidden {
            node.isHidden = hidden
        }
    }

    private func makeObjectNode(for solid: PlanSolid, appearance: Scene3DAppearance) -> SCNNode {
        FloorPlanSceneBuilder.makeObjectNode(
            for: solid,
            color: appearance.objectDefault.color,
            material: material(for: appearance.objectDefault),
            parametricCache: parametricCache,
            style: objectStyle
        )
    }

    /// One shared material per finish.
    func material(for finish: SurfaceFinish) -> SCNMaterial {
        registry.material(for: .finish(finish, isDoubleSided: false))
    }

    /// Floors are drawn from both sides (plan and SceneKit windings differ).
    func floorMaterial(for finish: SurfaceFinish) -> SCNMaterial {
        registry.material(for: .finish(finish, isDoubleSided: true))
    }

    /// Installs the lighting rig once (exactly one shadow-casting directional light, with
    /// the quality's shadows) and keeps the key light aimed at the plan.
    private func updateLighting() {
        let bounds = shell.bounds ?? PlanBounds(minX: -1, minZ: -1, maxX: 1, maxZ: 1)
        let center = SIMD3<Float>(Float(bounds.center.x), Float(shell.maxHeight / 2), Float(bounds.center.z))
        let radius = Float(extent * 0.75)
        lightRadius = radius
        let shadows = SceneKitLightingRig.Shadows(renderSettings.shadows)
        guard let keyLight else {
            keyLight = SceneKitLightingRig.install(in: scene, center: center, radius: radius, shadows: shadows)
            return
        }
        keyLight.simdPosition = center + SceneKitLightingRig.keyDirection * (radius * 4)
        keyLight.simdLook(at: center)
        if let light = keyLight.light {
            SceneKitLightingRig.configureShadows(of: light, shadows: shadows, radius: radius)
        }
    }
}
