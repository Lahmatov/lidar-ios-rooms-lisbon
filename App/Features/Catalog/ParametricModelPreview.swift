import Metal
import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

/// An orbitable SceneKit view of a catalog item's procedural model (`ParametricNodeCache`)
/// on a soft shadow, lit by `SceneKitLightingRig`. Used by the item detail screen when the
/// item has no attached 3D model.
struct ParametricModelPreview: UIViewRepresentable {
    let request: ParametricModelRequest

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `false` when the device has no Metal (then callers show `FurnitureBoxDrawing`).
    static let isSupported: Bool = MTLCreateSystemDefaultDevice() != nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.isOpaque = false
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        apply(request, to: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.defaultCameraController.inertiaEnabled = !reduceMotion
        apply(request, to: view, coordinator: context.coordinator)
    }

    private func apply(_ request: ParametricModelRequest, to view: SCNView, coordinator: Coordinator) {
        guard coordinator.lastRequest != request else { return }
        coordinator.lastRequest = request

        let scene = SCNScene()
        let model = ParametricNodeCache.shared.node(for: request)
        scene.rootNode.addChildNode(model)
        let size = request.sizeMeters
        let center = SIMD3<Float>(0, Float(size.y / 2), 0)
        let radius = Float(simd_length(size) / 2)
        scene.rootNode.addChildNode(Self.makeShadowCatcher(side: radius * 6))
        var shadows = SceneKitLightingRig.Shadows()
        shadows.mode = .deferred
        SceneKitLightingRig.install(in: scene, center: center, radius: radius, shadows: shadows)

        let cameraNode = Self.makeCamera(center: center, radius: radius)
        scene.rootNode.addChildNode(cameraNode)
        view.scene = scene
        view.pointOfView = cameraNode
        view.defaultCameraController.target = SCNVector3(center.x, center.y, center.z)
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
    private static func makeCamera(center: SIMD3<Float>, radius: Float) -> SCNNode {
        let safeRadius: Float = radius.isFinite && radius > 0 ? radius : 0.5
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(SceneKitThumbnailStudio.fieldOfViewDegrees)
        camera.zNear = Double(safeRadius) * 0.01
        camera.zFar = Double(safeRadius) * 40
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
        var lastRequest: ParametricModelRequest?
    }
}
