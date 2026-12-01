import SceneKit
import SwiftUI
import UIKit
import ScanSpaceKit

// NOTE: The viewer uses SceneKit because `allowsCameraControl` gives rotate / zoom / pan
// for free. SceneKit is soft-deprecated in the iOS 26 SDK, but that does not produce
// warnings with an iOS 18 deployment target. Revisit with RealityView if it is removed.

/// Interactive 3D viewer: drag to orbit, pinch to zoom, two fingers to pan.
struct ModelViewer: UIViewRepresentable {
    enum Source: Equatable {
        /// `model.usdz` on disk (metres, +Y up).
        case usdz(URL)
        /// Geometry that was already loaded (e.g. the debug sample cube).
        case mesh(Mesh)
    }

    let source: Source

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
        apply(source, to: view, coordinator: context.coordinator)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        apply(source, to: view, coordinator: context.coordinator)
    }

    private func apply(_ source: Source, to view: SCNView, coordinator: Coordinator) {
        guard coordinator.lastSource != source else { return }
        coordinator.lastSource = source

        let scene = Self.makeScene(for: source)
        let framing = Self.addCamera(to: scene)
        view.scene = scene
        view.pointOfView = framing.cameraNode
        // NOTE: `defaultCameraController.target` makes orbiting rotate around the model's centre.
        view.defaultCameraController.target = framing.center
    }

    // MARK: Scene building

    private static func makeScene(for source: Source) -> SCNScene {
        switch source {
        case .usdz(let url):
            // NOTE: Parsing a large USDZ on the main actor can stall the UI for a moment.
            do {
                return try SCNScene(url: url, options: nil)
            } catch {
                return SCNScene()
            }
        case .mesh(let mesh):
            let scene = SCNScene()
            if let geometry = makeGeometry(from: mesh) {
                scene.rootNode.addChildNode(SCNNode(geometry: geometry))
            }
            return scene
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
    private static func addCamera(to scene: SCNScene) -> (cameraNode: SCNNode, center: SCNVector3) {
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
        return (cameraNode, centerVector)
    }

    @MainActor
    final class Coordinator {
        /// The source currently shown, so unrelated SwiftUI updates don't rebuild the scene.
        var lastSource: Source?
    }
}
