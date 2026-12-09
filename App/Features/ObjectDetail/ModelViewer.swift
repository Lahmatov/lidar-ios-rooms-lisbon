import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

// NOTE: The viewer uses SceneKit because `allowsCameraControl` gives rotate / zoom / pan
// for free. SceneKit is soft-deprecated in the iOS 26 SDK, but that does not produce
// warnings with an iOS 18 deployment target. Revisit with RealityView if it is removed.

/// Camera moves that buttons and VoiceOver actions can trigger, as an alternative to gestures.
enum ViewerCommand: Equatable, Sendable {
    case rotateLeft, rotateRight, rotateUp, rotateDown
    case zoomIn, zoomOut
    case reset
}

/// A command with an id, so sending the same command twice is still a change for SwiftUI.
struct ViewerCommandRequest: Equatable, Sendable {
    var id: Int
    var command: ViewerCommand
}

/// Interactive 3D viewer: drag to orbit, pinch to zoom, two fingers to pan.
///
/// Phase 7: the graphics quality from the environment sets the antialiasing; the view
/// renders only on change, pauses off screen, parses files off the main actor
/// (`.modelLoad` is recorded) and releases its scene when it goes away.
struct ModelViewer: UIViewRepresentable {
    enum Source: Equatable {
        /// `model.usdz` on disk (metres, +Y up).
        case usdz(URL)
        /// Geometry that was already loaded (e.g. the debug sample cube).
        case mesh(Mesh)
    }

    let source: Source
    /// The latest button / VoiceOver request; applied once per `id`.
    var commandRequest: ViewerCommandRequest?
    /// Called (on the main actor, after the view update) when a `.usdz` could not be read.
    var onLoadFailed: @MainActor (String) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.graphicsQuality) private var graphicsQuality
    @Environment(\.scenePhase) private var scenePhase

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RenderPausingSCNView {
        let view = RenderPausingSCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.backgroundColor = .clear
        view.isOpaque = false
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        view.apply(graphicsQuality)
        view.setAppActive(scenePhase == .active)
        apply(source, to: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: RenderPausingSCNView, context: Context) {
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        view.apply(graphicsQuality)
        view.setAppActive(scenePhase == .active)
        apply(source, to: view, coordinator: context.coordinator)
        if let request = commandRequest, request.id != context.coordinator.lastRequestID {
            context.coordinator.lastRequestID = request.id
            perform(request.command, on: view, coordinator: context.coordinator)
        }
    }

    /// Cancels a running load and drops the scene, so a large model's memory is freed as
    /// soon as the viewer leaves the screen.
    static func dismantleUIView(_ view: RenderPausingSCNView, coordinator: Coordinator) {
        coordinator.loadTask?.cancel()
        coordinator.loadTask = nil
        coordinator.lastSource = nil
        coordinator.initialCameraTransform = nil
        view.releaseScene()
    }

    // NOTE: Step sizes are guesses: `rotateBy` takes screen-space points (roughly a finger drag)
    // and `dolly` a world-space distance. Tune on device.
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

    private func apply(_ source: Source, to view: SCNView, coordinator: Coordinator) {
        guard coordinator.lastSource != source else { return }
        coordinator.lastSource = source
        coordinator.loadTask?.cancel()
        coordinator.loadTask = nil

        switch source {
        case .mesh(let mesh):
            let scene = SCNScene()
            if let geometry = Self.makeGeometry(from: mesh) {
                scene.rootNode.addChildNode(SCNNode(geometry: geometry))
            }
            Self.install(scene, in: view, coordinator: coordinator)
        case .usdz(let url):
            // Parsed off the main actor; the view stays empty (transparent) meanwhile.
            view.scene = SCNScene()
            let report = onLoadFailed
            coordinator.loadTask = Task { [weak view, weak coordinator] in
                let loaded = await Self.loadScene(at: url)
                guard !Task.isCancelled, let view, let coordinator, coordinator.lastSource == source else { return }
                switch loaded {
                case .success(let handoff):
                    Self.install(handoff.scene, in: view, coordinator: coordinator)
                case .failure:
                    Self.install(SCNScene(), in: view, coordinator: coordinator)
                    report("The 3D model could not be displayed.")
                }
            }
        }
    }

    private static func install(_ scene: SCNScene, in view: SCNView, coordinator: Coordinator) {
        // Physically based materials (Object Capture output) need an environment to
        // reflect; the default light (`autoenablesDefaultLighting`) still lights the rest.
        scene.lightingEnvironment.contents = ParametricSceneKitMaterials.environmentImage
        scene.lightingEnvironment.intensity = SceneKitLightingRig.environmentIntensity
        let framing = Self.addCamera(to: scene)
        coordinator.initialCameraTransform = framing.cameraNode.transform
        coordinator.dollyStep = framing.extent * 0.15
        view.scene = scene
        view.pointOfView = framing.cameraNode
        // NOTE: `defaultCameraController.target` makes orbiting rotate around the model's centre.
        view.defaultCameraController.target = framing.center
    }

    // MARK: Scene building

    private enum LoadFailure: Error {
        case unreadable
    }

    /// Reads the USDZ on a GCD thread (`BlockingWork.run`), never on the main actor, and
    /// records `.modelLoad`. The parse itself cannot be interrupted; a cancelled caller
    /// simply ignores the result (the hand-off keeps the scene on one thread at a time).
    private static func loadScene(at url: URL) async -> Result<SceneKitSceneHandoff, LoadFailure> {
        let performance = PerformanceMonitor.shared
        let span = performance.begin(.modelLoad)
        defer { performance.end(span) }
        do {
            let handoff = try await BlockingWork.run {
                try SceneKitSceneHandoff(scene: SCNScene(url: url, options: nil))
            }
            return .success(handoff)
        } catch {
            return .failure(.unreadable)
        }
    }

    private static func makeGeometry(from mesh: Mesh) -> SCNGeometry? {
        guard !mesh.isEmpty else { return nil }
        let smooth = mesh.withComputedVertexNormals()
        let vertices = smooth.positions.map { SCNVector3($0.x, $0.y, $0.z) }
        let normals = smooth.normals.map { SCNVector3($0.x, $0.y, $0.z) }
        let element = SCNGeometryElement(indices: smooth.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [element]
        )
        let material = SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents = UIColor.systemGray3
        material.isDoubleSided = true
        geometry.materials = [material]
        return geometry
    }

    /// Adds a camera that looks at the scene's bounding box from the front, slightly above.
    private static func addCamera(to scene: SCNScene) -> (cameraNode: SCNNode, center: SCNVector3, extent: Float) {
        let bounds = scene.rootNode.boundingBox
        let minimum = SIMD3<Float>(Float(bounds.min.x), Float(bounds.min.y), Float(bounds.min.z))
        let maximum = SIMD3<Float>(Float(bounds.max.x), Float(bounds.max.y), Float(bounds.max.z))
        let size = maximum - minimum
        let center = (minimum + maximum) * 0.5
        var extent = Swift.max(size.x, Swift.max(size.y, size.z))
        if !extent.isFinite || extent <= 0 { extent = 1 }

        let camera = SCNCamera()
        camera.zNear = Double(extent) * 0.01
        camera.zFar = Double(extent) * 20

        let cameraNode = SCNNode()
        cameraNode.camera = camera
        cameraNode.position = SCNVector3(center.x, center.y + extent * 0.4, center.z + extent * 2.2)
        let centerVector = SCNVector3(center.x, center.y, center.z)
        scene.rootNode.addChildNode(cameraNode)
        cameraNode.look(at: centerVector)
        return (cameraNode, centerVector, extent)
    }

    @MainActor
    final class Coordinator {
        /// The source currently shown, so unrelated SwiftUI updates don't rebuild the scene.
        var lastSource: Source?
        var lastRequestID: Int?
        /// Camera pose right after framing, restored by `.reset`.
        var initialCameraTransform: SCNMatrix4?
        var dollyStep: Float = 0.1
        /// The running USDZ load, cancelled when the source changes.
        var loadTask: Task<Void, Never>?
    }
}
