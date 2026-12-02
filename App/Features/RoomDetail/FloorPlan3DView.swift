import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

/// Orbitable 3D view of a `FloorPlan`, built from the plan itself (walls, floor, doors,
/// windows, objects as boxes), so it also works for the sample apartment in the Simulator.
/// Placed catalog items (`placedFurniture`) are shown as their normalised model when the
/// catalog has one, else as a box in the item's colour; moving them never rebuilds the
/// shell or moves the camera.
///
/// Gestures: drag to orbit, pinch to zoom, two fingers to pan. `commandRequest` is the
/// non-gesture alternative, shared with `ModelViewer` (see `ViewerCommand`).
struct FloorPlan3DView: View {
    let plan: FloorPlan
    /// `false` hides the scanned furniture and shows only the empty shell.
    var showsObjects = true
    /// The latest button / VoiceOver request; applied once per `id`.
    var commandRequest: ViewerCommandRequest?
    /// The open layout's items (`LayoutSolidBuilder`).
    var placedFurniture: [PlacedFurnitureSolid] = []
    /// `CatalogStoring.catalogDirectory`, to resolve `PlacedFurnitureSolid.modelPath`.
    var catalogDirectory: URL?

    var body: some View {
        if plan.isEmpty {
            ContentUnavailableView("Nothing to show", systemImage: "cube.transparent")
        } else {
            FloorPlanSceneView(
                plan: plan,
                showsObjects: showsObjects,
                commandRequest: commandRequest,
                placedFurniture: placedFurniture,
                catalogDirectory: catalogDirectory
            )
        }
    }
}

private struct FloorPlanSceneView: UIViewRepresentable {
    let plan: FloorPlan
    let showsObjects: Bool
    let commandRequest: ViewerCommandRequest?
    let placedFurniture: [PlacedFurnitureSolid]
    let catalogDirectory: URL?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.isOpaque = false
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        rebuildIfNeeded(view, coordinator: context.coordinator)
        syncFurniture(coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let coordinator = context.coordinator
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        rebuildIfNeeded(view, coordinator: coordinator)
        syncFurniture(coordinator: coordinator)
        if coordinator.lastShowsObjects != showsObjects {
            coordinator.lastShowsObjects = showsObjects
            coordinator.objectNodes.forEach { $0.isHidden = !showsObjects }
        }
        if let request = commandRequest, request.id != coordinator.lastRequestID {
            coordinator.lastRequestID = request.id
            perform(request.command, on: view, coordinator: coordinator)
        }
    }

    // MARK: Scene

    private func rebuildIfNeeded(_ view: SCNView, coordinator: Coordinator) {
        guard coordinator.lastPlan != plan else { return }
        coordinator.lastPlan = plan
        let shell = PlanSolidBuilder.makeShell(for: plan)
        let (scene, objectNodes) = FloorPlanSceneBuilder.makeScene(for: shell)
        objectNodes.forEach { $0.isHidden = !showsObjects }
        coordinator.objectNodes = objectNodes
        coordinator.lastShowsObjects = showsObjects
        let furnitureRoot = FloorPlanSceneBuilder.makeFurnitureRoot()
        scene.rootNode.addChildNode(furnitureRoot)
        coordinator.furnitureRoot = furnitureRoot
        coordinator.furnitureNodes = [:]
        coordinator.lastFurniture = nil
        let framing = Self.addCamera(to: scene, shell: shell)
        coordinator.initialCameraTransform = framing.cameraNode.transform
        coordinator.dollyStep = framing.extent * 0.15
        view.scene = scene
        view.pointOfView = framing.cameraNode
        // NOTE: `defaultCameraController.target` makes orbiting rotate around the plan's centre.
        view.defaultCameraController.target = framing.center
    }

    /// Looks at the shell's bounding box from above, about 45 degrees down, so the plan
    /// reads as an open-top model.
    private static func addCamera(
        to scene: SCNScene, shell: PlanShell
    ) -> (cameraNode: SCNNode, center: SCNVector3, extent: Float) {
        let bounds = shell.bounds ?? PlanBounds(minX: -1, minZ: -1, maxX: 1, maxZ: 1)
        let height = Float(shell.maxHeight)
        let center = SCNVector3(Float(bounds.center.x), height / 2, Float(bounds.center.z))
        var extent = Float(Swift.max(bounds.width, Swift.max(bounds.depth, shell.maxHeight)))
        if !extent.isFinite || extent <= 0 { extent = 1 }

        let camera = SCNCamera()
        camera.zNear = Double(extent) * 0.01
        camera.zFar = Double(extent) * 20

        let cameraNode = SCNNode()
        cameraNode.camera = camera
        let distance = extent * 1.6
        let offset = distance * Float(0.5).squareRoot()
        cameraNode.position = SCNVector3(center.x, center.y + offset, center.z + offset)
        scene.rootNode.addChildNode(cameraNode)
        cameraNode.look(at: center)
        return (cameraNode, center, extent)
    }

    // MARK: Placed furniture

    /// Adds, moves and removes placed items. An item whose size, colour or model is
    /// unchanged keeps its node and only gets a new pose, so dragging stays cheap.
    private func syncFurniture(coordinator: Coordinator) {
        guard coordinator.lastFurniture != placedFurniture || coordinator.lastCatalogDirectory != catalogDirectory,
              let root = coordinator.furnitureRoot
        else { return }
        let directoryChanged = coordinator.lastCatalogDirectory != catalogDirectory
        coordinator.lastFurniture = placedFurniture
        coordinator.lastCatalogDirectory = catalogDirectory

        var remaining = coordinator.furnitureNodes
        var next: [UUID: Coordinator.FurnitureEntry] = [:]
        for solid in placedFurniture {
            let previous = remaining.removeValue(forKey: solid.id)
            if let previous, !directoryChanged, Self.looksTheSame(previous.solid, solid) {
                FloorPlanSceneBuilder.applyPose(of: solid, to: previous.node)
                next[solid.id] = Coordinator.FurnitureEntry(solid: solid, node: previous.node)
                continue
            }
            previous?.node.removeFromParentNode()
            let node = FloorPlanSceneBuilder.makeFurnitureNode(
                for: solid,
                catalogDirectory: catalogDirectory,
                cache: coordinator.modelCache
            )
            root.addChildNode(node)
            next[solid.id] = Coordinator.FurnitureEntry(solid: solid, node: node)
        }
        for entry in remaining.values {
            entry.node.removeFromParentNode()
        }
        coordinator.furnitureNodes = next
    }

    private static func looksTheSame(_ lhs: PlacedFurnitureSolid, _ rhs: PlacedFurnitureSolid) -> Bool {
        lhs.itemID == rhs.itemID && lhs.size == rhs.size && lhs.color == rhs.color && lhs.modelPath == rhs.modelPath
    }

    // MARK: Commands

    // NOTE: Step sizes are guesses, as in `ModelViewer`. Tune on device.
    private static let rotateStep: Float = 40

    private func perform(_ command: ViewerCommand, on view: SCNView, coordinator: Coordinator) {
        let controller = view.defaultCameraController
        controller.stopInertia()
        switch command {
        case .rotateLeft: controller.rotateBy(x: -Self.rotateStep, y: 0)
        case .rotateRight: controller.rotateBy(x: Self.rotateStep, y: 0)
        case .rotateUp: controller.rotateBy(x: 0, y: -Self.rotateStep)
        case .rotateDown: controller.rotateBy(x: 0, y: Self.rotateStep)
        case .zoomIn: dolly(controller, in: view, by: coordinator.dollyStep)
        case .zoomOut: dolly(controller, in: view, by: -coordinator.dollyStep)
        case .reset:
            if let initial = coordinator.initialCameraTransform {
                view.pointOfView?.transform = initial
            }
        }
    }

    private func dolly(_ controller: SCNCameraController, in view: SCNView, by delta: Float) {
        let size = view.bounds.size
        controller.dolly(by: delta, onScreenPoint: CGPoint(x: size.width / 2, y: size.height / 2), viewport: size)
    }

    @MainActor
    final class Coordinator {
        var lastPlan: FloorPlan?
        var lastShowsObjects: Bool?
        var lastRequestID: Int?
        var objectNodes: [SCNNode] = []
        var initialCameraTransform: SCNMatrix4?
        var dollyStep: Float = 0.1

        struct FurnitureEntry {
            var solid: PlacedFurnitureSolid
            var node: SCNNode
        }

        var furnitureRoot: SCNNode?
        var furnitureNodes: [UUID: FurnitureEntry] = [:]
        var lastFurniture: [PlacedFurnitureSolid]?
        var lastCatalogDirectory: URL?
        let modelCache = FurnitureModelNodeCache()
    }
}

#Preview {
    let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
    let roomID = UUID()
    let wallIDs = (0..<4).map { _ in UUID() }
    let walls = (0..<4).map { index in
        FloorPlan.Wall(
            id: wallIDs[index], roomID: roomID, start: corners[index], end: corners[(index + 1) % 4],
            thickness: 0.1, height: 2.5
        )
    }
    let plan = FloorPlan(
        rooms: [FloorPlan.Room(id: roomID, name: "Room", polygon: corners)],
        walls: walls,
        doors: [FloorPlan.Door(
            wallID: wallIDs[2], start: PlanPoint(x: 1.4, z: 3), end: PlanPoint(x: 0.5, z: 3), height: 2
        )],
        windows: [FloorPlan.Window(
            wallID: wallIDs[0], start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2.5, z: 0), height: 1.2, sillHeight: 0.9
        )],
        objects: [FloorPlan.ExistingObject(
            category: PlanObjectCategory.sofa, center: PlanPoint(x: 2, z: 2.4), width: 2, depth: 0.9, height: 0.8
        )]
    )
    return FloorPlan3DView(plan: plan)
}
