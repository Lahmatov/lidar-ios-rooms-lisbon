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
/// renders only on change, pauses off screen, parses files and builds mesh geometry off
/// the main actor (`.modelLoad` is recorded for files) and releases its scene when it
/// goes away. Callers show their own retro placeholder until the model is in (the view
/// is transparent meanwhile) and a retro error state after `onLoadFailed`.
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
        // The geometry is built (mesh) or parsed (USDZ) and framed off the main actor. A
        // new file empties the view (transparent) meanwhile; a new mesh (orientation
        // controls) keeps the previous one on screen until it is ready, so it never blinks.
        if case .usdz = source { view.scene = SCNScene() }
        let report = onLoadFailed
        coordinator.loadTask = Task { [weak view, weak coordinator] in
            let prepared = await Self.prepare(source)
            guard !Task.isCancelled, let view, let coordinator, coordinator.lastSource == source else { return }
            coordinator.loadTask = nil
            switch prepared {
            case .success(let scene):
                Self.install(scene, in: view, coordinator: coordinator)
            case .failure:
                Self.install(Self.emptyScene(), in: view, coordinator: coordinator)
                report("The 3D model could not be displayed.")
            }
        }
    }

    private static func install(_ prepared: PreparedScene, in view: SCNView, coordinator: Coordinator) {
        let scene = prepared.scene
        // Physically based materials (Object Capture output) need an environment to
        // reflect; the default light (`autoenablesDefaultLighting`) still lights the rest.
        scene.lightingEnvironment.contents = ParametricSceneKitMaterials.environmentImage
        scene.lightingEnvironment.intensity = SceneKitLightingRig.scanViewerEnvironmentIntensity
        coordinator.initialCameraTransform = prepared.cameraNode.transform
        coordinator.dollyStep = prepared.extent * 0.15
        view.scene = scene
        view.pointOfView = prepared.cameraNode
        // NOTE: `defaultCameraController.target` makes orbiting rotate around the model's centre.
        view.defaultCameraController.target = prepared.center
    }

    // MARK: Scene building (GCD thread, detached scenes)

    private enum LoadFailure: Error {
        case unreadable
    }

    /// A scene with its camera, built off the main actor and not yet shown by any view,
    /// so handing it to the main actor once is safe.
    private struct PreparedScene: @unchecked Sendable {
        let scene: SCNScene
        let cameraNode: SCNNode
        let center: SCNVector3
        let extent: Float
    }

    /// Builds the scene of `source` on a GCD thread (`BlockingWork.run`), never on the
    /// main actor: a mesh's normals and geometry, or a USDZ parse (`.modelLoad` recorded),
    /// plus the framing camera. The work itself cannot be interrupted; a cancelled caller
    /// simply ignores the result.
    private static func prepare(_ source: Source) async -> Result<PreparedScene, LoadFailure> {
        switch source {
        case .mesh(let mesh):
            guard let prepared = try? await BlockingWork.run({ Self.framed(Self.meshScene(mesh)) }) else {
                return .failure(.unreadable)
            }
            return .success(prepared)
        case .usdz(let url):
            let performance = PerformanceMonitor.shared
            let span = performance.begin(.modelLoad)
            defer { performance.end(span) }
            do {
                let prepared = try await BlockingWork.run {
                    try Self.framed(SCNScene(url: url, options: nil))
                }
                return .success(prepared)
            } catch {
                return .failure(.unreadable)
            }
        }
    }

    private static func emptyScene() -> PreparedScene {
        framed(SCNScene())
    }

    private nonisolated static func meshScene(_ mesh: Mesh) -> SCNScene {
        let scene = SCNScene()
        if let geometry = makeGeometry(from: mesh) {
            scene.rootNode.addChildNode(SCNNode(geometry: geometry))
        }
        return scene
    }

    private nonisolated static func makeGeometry(from mesh: Mesh) -> SCNGeometry? {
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

    /// `scene` with a camera that looks at its bounding box from the front, slightly above.
    private nonisolated static func framed(_ scene: SCNScene) -> PreparedScene {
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
        return PreparedScene(scene: scene, cameraNode: cameraNode, center: centerVector, extent: extent)
    }

    @MainActor
    final class Coordinator {
        /// The source currently shown, so unrelated SwiftUI updates don't rebuild the scene.
        var lastSource: Source?
        var lastRequestID: Int?
        /// Camera pose right after framing, restored by `.reset`.
        var initialCameraTransform: SCNMatrix4?
        var dollyStep: Float = 0.1
        /// The running build or load, cancelled when the source changes.
        var loadTask: Task<Void, Never>?
    }
}
