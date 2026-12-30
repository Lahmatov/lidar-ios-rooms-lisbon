import Foundation
import SceneKit
import simd
import Testing
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// The door to the AR session, and the pose mapping the 3D view shares with it.
@MainActor
@Suite("AR try-on platform")
struct ARTryOnPlatformTests {
    private func raisedSolid() -> PlacedFurnitureSolid {
        PlacedFurnitureSolid(
            id: UUID(), itemID: UUID(), center: SIMD3<Double>(1.25, 0.9, -2.5), size: SIMD3<Double>(1.2, 0.8, 0.4),
            rotationRadians: 0.7, color: .neutral, modelPath: nil
        )
    }

    #if targetEnvironment(simulator)
    @Test("the Simulator has no AR session")
    func simulatorIsUnsupported() {
        let support = ARTryOnPlatform.support
        let session = ARTryOnPlatform.makeSession(catalogDirectory: nil, performance: PerformanceMonitor.shared)
        let hasSession = session != nil
        #expect(!support.isSupported)
        #expect(!support.supportsSceneReconstruction)
        #expect(!hasSession)
    }
    #endif

    @Test("the 3D view places a rotated, raised item by the shared mapping")
    func committedPose() {
        let solid = raisedSolid()
        let pose = FurniturePose3D(solid: solid)
        let node = SCNNode()

        FloorPlanSceneBuilder.applyPose(of: solid, to: node)

        let distance = simd_length(node.simdPosition - pose.floatPosition)
        let yawError = abs(node.eulerAngles.y - Float(pose.yawRadians))
        #expect(distance < 1e-6)
        #expect(yawError < 1e-5)
        #expect(abs(node.position.y - 0.5) < 1e-6)
    }

    @Test("a live pose moves and turns the node and keeps its height")
    func livePose() {
        let solid = raisedSolid()
        let node = SCNNode()
        FloorPlanSceneBuilder.applyPose(of: solid, to: node)
        let live = LivePlacementPose(placementID: solid.id, position: PlanPoint(x: 3, z: 4), rotationDegrees: 60)

        FloorPlanSceneBuilder.applyPose(live, to: node)

        let distance = simd_length(node.simdPosition - SIMD3<Float>(3, 0.5, 4))
        #expect(distance < 1e-6)
        #expect(abs(node.eulerAngles.y - Float.pi / 3) < 1e-5)
    }
}
