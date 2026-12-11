import Metal
import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

/// An orbitable SceneKit view of a catalog item's procedural model (`ParametricNodeCache`)
/// on its shadow, lit by `SceneKitLightingRig`. Used by the item detail screen when the
/// item has no attached 3D model.
///
/// Follows the graphics quality from the environment (antialiasing, shadows, segment
/// counts), renders only on change, pauses off screen and releases its scene when it
/// goes away.
struct ParametricModelPreview: UIViewRepresentable {
    let request: ParametricModelRequest

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.graphicsQuality) private var graphicsQuality
    @Environment(\.scenePhase) private var scenePhase

    /// `false` when the device has no Metal (then callers show `FurnitureBoxDrawing`).
    static let isSupported: Bool = MTLCreateSystemDefaultDevice() != nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> RenderPausingSCNView {
        let view = RenderPausingSCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = .clear
        view.isOpaque = false
        update(view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: RenderPausingSCNView, context: Context) {
        update(view, coordinator: context.coordinator)
    }

    static func dismantleUIView(_ view: RenderPausingSCNView, coordinator: Coordinator) {
        view.releaseScene()
        coordinator.shown = nil
    }

    private func update(_ view: RenderPausingSCNView, coordinator: Coordinator) {
        view.setAppActive(scenePhase == .active)
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        view.apply(graphicsQuality)
        let shown = Coordinator.Shown(request: request, quality: graphicsQuality)
        guard coordinator.shown != shown else { return }
        coordinator.shown = shown
        install(Self.makeScene(for: request, quality: graphicsQuality), in: view)
    }

    private func install(_ prepared: (scene: SCNScene, camera: SCNNode, center: SIMD3<Float>), in view: SCNView) {
        view.scene = prepared.scene
        view.pointOfView = prepared.camera
        view.defaultCameraController.target = SCNVector3(prepared.center.x, prepared.center.y, prepared.center.z)
    }

    /// The model, its shadow (when the quality has shadows), the lights and the camera.
    private static func makeScene(
        for request: ParametricModelRequest, quality: GraphicsQuality
    ) -> (scene: SCNScene, camera: SCNNode, center: SIMD3<Float>) {
        let settings = Scene3DRenderSettings.settings(for: quality)
        let scene = SCNScene()
        let model = ParametricNodeCache.shared.node(for: request, style: ParametricRenderStyle(quality: quality))
        scene.rootNode.addChildNode(model)
        let size = request.sizeMeters
        let center = SIMD3<Float>(0, Float(size.y / 2), 0)
        let radius = Float(simd_length(size) / 2)
        var shadows = SceneKitLightingRig.Shadows(settings.shadows)
        if shadows != nil {
            // `.shadowOnly` materials need the deferred shadow mode.
            shadows?.mode = .deferred
            scene.rootNode.addChildNode(makeShadowCatcher(side: radius * 6))
        }
        SceneKitLightingRig.install(in: scene, center: center, radius: radius, shadows: shadows)

        let cameraNode = makeCamera(center: center, radius: radius, settings: settings)
        scene.rootNode.addChildNode(cameraNode)
        return (scene, cameraNode, center)
    }

    /// A floor that shows only the shadow, so the model does not float.
    // NOTE: `.shadowOnly` needs the key light's `.deferred` shadow mode; check on device
    // that the shadow appears and the floor itself stays invisible.
    private static func makeShadowCatcher(side: Float) -> SCNNode {
        let plane = SCNPlane(width: CGFloat(side), height: CGFloat(side))
        let material = SCNMaterial()
        material.lightingModel = .shadowOnly
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.eulerAngles.x = -.pi / 2
        node.castsShadow = false
        return node
    }

    /// Front-right, slightly above, the whole item in view (same direction as thumbnails).
    private static func makeCamera(center: SIMD3<Float>, radius: Float, settings: Scene3DRenderSettings) -> SCNNode {
        let safeRadius: Float = radius.isFinite && radius > 0 ? radius : 0.5
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(SceneKitThumbnailStudio.fieldOfViewDegrees)
        camera.zNear = Double(safeRadius) * 0.01
        camera.zFar = Double(safeRadius) * 40
        SceneKitViewSettings.apply(settings, to: camera, usesAmbientOcclusion: false)
        let halfAngle = SceneKitThumbnailStudio.fieldOfViewDegrees * .pi / 360
        let distance = safeRadius / sin(halfAngle) * SceneKitThumbnailStudio.framingMargin * 1.1
        let node = SCNNode()
        node.camera = camera
        node.simdPosition = center + SceneKitThumbnailStudio.viewDirection * distance
        node.simdLook(at: center)
        return node
    }

    @MainActor
    final class Coordinator {
        struct Shown: Equatable {
            var request: ParametricModelRequest
            var quality: GraphicsQuality
        }

        /// What the view shows, so unrelated SwiftUI updates don't rebuild the scene.
        var shown: Shown?
    }
}
