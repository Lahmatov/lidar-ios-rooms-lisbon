import QuartzCore
import SceneKit
import ScanSpaceKit

/// A request to move the 3D view's camera to a preset. The id makes a repeated tap on
/// the same preset a change (to return to it after orbiting).
struct Scene3DCameraRequest: Equatable, Sendable {
    var id: Int
    var preset: Scene3DCameraPreset
}

/// Moves an `SCNView`'s camera to a `Scene3DCameraPose`, animated with an
/// `SCNTransaction` (or at once with Reduce Motion), and makes the camera controller
/// orbit around the pose's target.
@MainActor
enum FloorPlanCameraRig {
    static let animationDuration: CFTimeInterval = 0.6
    /// Made once, not per camera move.
    private static let timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    /// SceneKit cameras look down their local -Z axis.
    private static let cameraFront = SIMD3<Float>(0, 0, -1)

    static func apply(_ pose: Scene3DCameraPose, to view: SCNView, fallbackCamera: SCNNode, animated: Bool) {
        let controller = view.defaultCameraController
        controller.stopInertia()
        // `allowsCameraControl` moves `pointOfView` itself, so animate that node.
        let node = view.pointOfView ?? fallbackCamera
        let eye = SIMD3<Float>(Float(pose.eye.x), Float(pose.eye.y), Float(pose.eye.z))
        let target = SIMD3<Float>(Float(pose.target.x), Float(pose.target.y), Float(pose.target.z))
        let up = SIMD3<Float>(Float(pose.up.x), Float(pose.up.y), Float(pose.up.z))

        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? animationDuration : 0
        SCNTransaction.animationTimingFunction = timingFunction
        node.simdPosition = eye
        node.simdLook(at: target, up: up, localFront: cameraFront)
        if let camera = node.camera {
            camera.fieldOfView = CGFloat(pose.fieldOfViewDegrees)
            camera.zNear = pose.nearClip
            camera.zFar = pose.farClip
        }
        SCNTransaction.commit()
        // NOTE: `defaultCameraController.target` makes orbiting rotate around the pose's
        // target (the plan's or the room's centre). Check that it does not snap the camera
        // mid-animation on device; if it does, set it in the transaction's completion block.
        controller.target = SCNVector3(target.x, target.y, target.z)
    }
}
