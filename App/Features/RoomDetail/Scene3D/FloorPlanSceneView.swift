import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

/// The SceneKit view behind `FloorPlan3DView`. Every update is incremental: the plan
/// layers are diffed by id, placed items by placement id, the live pose moves one node,
/// and the camera only moves for the first plan, a preset request or a command.
///
/// Rendering (Phase 7): the graphics quality comes from the environment and is applied
/// to the view, the camera, the key light and the procedural models when it changes; the
/// view renders only on change and pauses off screen or in the background
/// (`RenderPausingSCNView`); the scene is released when the view goes away.
///
/// Measured (Phase 7.1): `.scene3DOpen` from creating the view to the end of the first
/// update (scene graph and furniture built), `.scene3DUpdate` for every later update that
/// changed the plan layers or the placed items. Updates that change nothing (a drag tick
/// only moves one node through the live pose) record nothing. `.scene3DFinishes` (Phase 8)
/// is recorded when changed finishes, or the quality, changed materials of a shown scene;
/// finishes on new or rebuilt nodes are part of `.scene3DOpen` and `.scene3DUpdate`.
struct FloorPlanSceneView: UIViewRepresentable {
    let plan: FloorPlan
    let showsObjects: Bool
    let commandRequest: ViewerCommandRequest?
    let placedFurniture: [PlacedFurnitureSolid]
    let catalogDirectory: URL?
    /// Changes when the catalog was re-read: attached models may have been replaced.
    let catalogRevision: Int
    let livePose: LivePlacementPose?
    let selectedPlacementID: UUID?
    let onSelectPlacement: (@MainActor (UUID?) -> Void)?
    let cameraRequest: Scene3DCameraRequest
    let wallMode: Scene3DWallDisplayMode
    var appearance = Scene3DAppearance.standard
    /// The chosen finishes (Phase 8), applied by swapping materials: the scene is not
    /// rebuilt and the camera does not move.
    var finishes = Scene3DFinishes.none

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.graphicsQuality) private var graphicsQuality
    @Environment(\.scenePhase) private var scenePhase

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RenderPausingSCNView {
        let coordinator = context.coordinator
        coordinator.openToken = coordinator.performance.begin(.scene3DOpen)
        let view = RenderPausingSCNView()
        view.allowsCameraControl = true
        // The scene has its own lights (`SceneKitLightingRig`).
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
        view.isOpaque = false
        view.scene = coordinator.graph.scene
        view.pointOfView = coordinator.graph.cameraNode
        // The render delegate only reports that the camera moved; the wall nodes are
        // changed here, on the main actor.
        coordinator.wallFader.setCameraMovedHandler { [weak coordinator] in
            coordinator?.cameraDidMove()
        }
        view.delegate = coordinator.wallFader
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
        coordinator.view = view
        update(view, coordinator: coordinator)
        return view
    }

    func updateUIView(_ view: RenderPausingSCNView, context: Context) {
        update(view, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ view: RenderPausingSCNView, coordinator: Coordinator) {
        coordinator.graph.furniture.cancelLoads()
        view.releaseScene()
    }

    // MARK: Update

    private func update(_ view: RenderPausingSCNView, coordinator: Coordinator) {
        // Cheap (no lock, no allocation); ended only when the update did real work.
        let updateToken = coordinator.performance.begin(.scene3DUpdate)
        view.setAppActive(scenePhase == .active)
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        coordinator.onSelectPlacement = onSelectPlacement
        let graph = coordinator.graph
        // Before the plan, so the first lighting rig already has the quality's shadows.
        if view.apply(graphicsQuality) {
            graph.apply(Scene3DRenderSettings.settings(for: graphicsQuality))
        }

        // Scanned and placed furniture share one detail level, chosen by how much is shown.
        let objectCount = showsObjects ? plan.objects.count : 0
        let objectsRestyled = graph.setObjectStyle(ParametricRenderStyle.forScene(
            quality: graphicsQuality, itemCount: placedFurniture.count + objectCount
        ))
        // Before the plan, so nodes the plan update builds get their finishes at once.
        applyFinishes(to: view, coordinator: coordinator)
        let planUpdate = graph.update(plan: plan, appearance: appearance)
        graph.setWallMode(wallMode)
        if planUpdate != .unchanged || coordinator.wallMode != wallMode {
            coordinator.wallMode = wallMode
            coordinator.handOverWalls(plan: plan, mode: wallMode)
            coordinator.refreshWalls(in: view)
        }
        if planUpdate == .first {
            coordinator.lastCameraRequestID = cameraRequest.id
            coordinator.dollyStep = Float(graph.extent * 0.15)
            moveCamera(to: cameraRequest.preset, in: view, coordinator: coordinator, animated: false)
        } else if planUpdate == .changed {
            coordinator.dollyStep = Float(graph.extent * 0.15)
        }
        graph.setObjectsHidden(!showsObjects)

        let furnitureSynced = graph.furniture.sync(
            placedFurniture, catalogDirectory: catalogDirectory, quality: graphicsQuality, otherItemCount: objectCount
        )
        var modelsReplaced = false
        if coordinator.catalogRevision != catalogRevision {
            coordinator.catalogRevision = catalogRevision
            modelsReplaced = graph.furniture.refreshReplacedModels()
        }
        graph.furniture.apply(livePose: livePose)
        graph.furniture.select(selectedPlacementID)
        recordUpdate(
            planUpdate: planUpdate,
            furnitureChanged: furnitureSynced || modelsReplaced || objectsRestyled,
            token: updateToken,
            coordinator: coordinator
        )

        if cameraRequest.id != coordinator.lastCameraRequestID {
            coordinator.lastCameraRequestID = cameraRequest.id
            moveCamera(to: cameraRequest.preset, in: view, coordinator: coordinator, animated: !reduceMotion)
        }
        if let request = commandRequest, request.id != coordinator.lastRequestID {
            coordinator.lastRequestID = request.id
            perform(request.command, on: view, coordinator: coordinator)
        }
    }

    /// Shows the finishes when they or the quality differ from what the graph has.
    private func applyFinishes(to view: RenderPausingSCNView, coordinator: Coordinator) {
        let token = coordinator.performance.begin(.scene3DFinishes)
        guard coordinator.graph.apply(finishes: finishes, quality: graphicsQuality) else { return }
        coordinator.performance.end(token)
        // NOTE: SceneKit redraws on its own when a scene object changes; the explicit
        // request covers material swaps in case it does not notice them.
        view.setNeedsDisplay()
    }

    /// Ends `.scene3DOpen` after the first plan, `.scene3DUpdate` after a later update that
    /// changed something.
    private func recordUpdate(
        planUpdate: FloorPlanSceneGraph.PlanUpdate,
        furnitureChanged: Bool,
        token: PerformanceSpanToken,
        coordinator: Coordinator
    ) {
        if planUpdate == .first, let openToken = coordinator.openToken {
            coordinator.performance.end(openToken)
            coordinator.openToken = nil
        } else if planUpdate == .changed || furnitureChanged {
            coordinator.performance.end(token)
        }
    }

    private func moveCamera(
        to preset: Scene3DCameraPreset, in view: RenderPausingSCNView, coordinator: Coordinator, animated: Bool
    ) {
        let size = view.bounds.size
        let aspect = size.height > 0 ? Double(size.width / size.height) : 1
        let pose = coordinator.graph.cameraPose(for: preset, aspectRatio: aspect)
        if animated {
            // Scene time runs only for the move (the view does not play otherwise).
            view.playTemporarily(for: FloorPlanCameraRig.animationDuration + Self.animationSlack)
        }
        FloorPlanCameraRig.apply(pose, to: view, fallbackCamera: coordinator.graph.cameraNode, animated: animated)
        if !animated { coordinator.refreshWalls(in: view) }
    }

    /// Extra play time after a camera animation, so its last frame is drawn.
    private static let animationSlack: TimeInterval = 0.15

    // MARK: Commands

    // NOTE: Step sizes are guesses, as in `ModelViewer`. Tune on device.
    private static let rotateStep: Float = 40

    private func perform(_ command: ViewerCommand, on view: RenderPausingSCNView, coordinator: Coordinator) {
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
            // `FloorPlan3DView` marks the perspective preset as selected again.
            moveCamera(to: .perspective, in: view, coordinator: coordinator, animated: !reduceMotion)
        }
    }

    private func dolly(_ controller: SCNCameraController, in view: SCNView, by delta: Float) {
        let size = view.bounds.size
        controller.dolly(by: delta, onScreenPoint: CGPoint(x: size.width / 2, y: size.height / 2), viewport: size)
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject {
        let graph = FloorPlanSceneGraph()
        /// The render delegate. It never touches a node (see `FloorPlanWallFader`).
        let wallFader = FloorPlanWallFader()
        weak var view: SCNView?
        var onSelectPlacement: (@MainActor (UUID?) -> Void)?
        var lastRequestID: Int?
        var lastCameraRequestID: Int?
        var wallMode: Scene3DWallDisplayMode?
        var dollyStep: Float = 0.1
        var catalogRevision: Int?
        let performance: any PerformanceRecording = PerformanceMonitor.shared
        /// The running `.scene3DOpen` span until the first plan is in the scene.
        var openToken: PerformanceSpanToken?

        /// Gives the render delegate a fresh, immutable copy of the wall data.
        func handOverWalls(plan: FloorPlan, mode: Scene3DWallDisplayMode) {
            wallFader.update(FloorPlanWallFader.Snapshot(
                walls: Scene3DWallVisibility.segments(of: plan),
                planCenter: graph.planCenter,
                mode: mode
            ))
        }

        /// Applies the wall opacities now, for where the camera was just put (no frame
        /// may render until the next touch).
        func refreshWalls(in view: SCNView) {
            let camera = view.pointOfView ?? graph.cameraNode
            applyWallOpacities(cameraPosition: camera.simdWorldPosition)
        }

        /// The render delegate saw the camera move (orbit, inertia or a preset
        /// animation): apply the opacities for where the camera is on screen right now.
        func cameraDidMove() {
            let camera = view?.pointOfView ?? graph.cameraNode
            applyWallOpacities(cameraPosition: camera.presentation.simdWorldPosition)
        }

        private func applyWallOpacities(cameraPosition: SIMD3<Float>) {
            guard let decision = wallFader.decision(cameraPosition: cameraPosition) else { return }
            graph.setWallOpacities { id in decision.opacity(forWall: id) }
        }

        /// Tap to select: the placed item under the finger, or `nil` for anything else.
        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended, let view, let onSelectPlacement else { return }
            let point = recognizer.location(in: view)
            let options: [SCNHitTestOption: Any] = [
                .searchMode: NSNumber(value: SCNHitTestSearchMode.all.rawValue),
                .ignoreHiddenNodes: NSNumber(value: true),
            ]
            let hits = view.hitTest(point, options: options)
            onSelectPlacement(graph.placementID(forHits: hits.map(\.node)))
        }
    }
}
