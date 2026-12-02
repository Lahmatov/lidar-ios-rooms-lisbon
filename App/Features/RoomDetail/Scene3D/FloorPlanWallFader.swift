import Foundation
import SceneKit
import Synchronization
import ScanSpaceKit

/// Decides which walls fade: those between the camera and the plan's centre (cut-away),
/// or all of them (see-through).
///
/// Threading: this is the `SCNView`'s render delegate, so SceneKit calls
/// `renderer(_:updateAtTime:)` on its render thread. That thread only reads the camera
/// position and plain wall data (Sendable values behind a `Mutex`) to check whether the
/// camera moved more than `Scene3DWallVisibility.movementThresholdMeters`. It never
/// touches a wall node: when a refresh is due it asks the main actor (`onCameraMoved`),
/// and the coordinator applies `decision(cameraPosition:)` to the wall nodes there. So
/// every `SCNNode` of the scene is read and written on the main actor only, and a
/// refresh always uses the newest plan and wall mode.
///
/// Every member is `nonisolated` and the state is one Sendable `let`, so the class is
/// usable from the render thread whether or not the SDK isolates the delegate protocol.
final class FloorPlanWallFader: NSObject, SCNSceneRendererDelegate, Sendable {
    /// Plain wall data: the plan's wall lines, its centre and the wall mode.
    struct Snapshot: Sendable {
        let walls: [Scene3DWallSegment]
        let planCenter: PlanPoint
        let mode: Scene3DWallDisplayMode
    }

    /// The opacity of every wall for one camera position.
    struct Decision: Sendable {
        let mode: Scene3DWallDisplayMode
        let facingWallIDs: Set<UUID>

        func opacity(forWall id: UUID) -> Double {
            mode.opacity(isFacingCamera: facingWallIDs.contains(id))
        }
    }

    /// Called on the main actor when the walls should be re-evaluated.
    typealias CameraMovedHandler = @MainActor @Sendable () -> Void

    private struct State: Sendable {
        var snapshot: Snapshot?
        /// Where the camera was at the last `decision(cameraPosition:)`.
        var lastCamera: PlanPoint?
        /// The snapshot changed since the last decision.
        var needsRefresh = true
        /// `onCameraMoved` was called and `decision(cameraPosition:)` has not run yet,
        /// so the render thread does not queue a second request.
        var isRefreshPending = false
        var onCameraMoved: CameraMovedHandler?
    }

    private let state = Mutex(State())

    /// Sets what runs on the main actor when the camera moved far enough. Set once by the
    /// view's coordinator; the handler must end in `decision(cameraPosition:)`.
    nonisolated func setCameraMovedHandler(_ handler: @escaping CameraMovedHandler) {
        state.withLock { guarded in
            guarded.onCameraMoved = handler
        }
    }

    /// Replaces the wall data (the plan or the mode changed).
    nonisolated func update(_ snapshot: Snapshot) {
        state.withLock { guarded in
            guarded.snapshot = snapshot
            guarded.needsRefresh = true
        }
    }

    /// The wall opacities for a camera at `cameraPosition` (scene space) with the current
    /// wall data; `nil` before the first `update(_:)`. Remembers the position, so the
    /// render thread asks again only after the camera moved on.
    nonisolated func decision(cameraPosition: SIMD3<Float>) -> Decision? {
        let camera = PlanPoint(x: Double(cameraPosition.x), z: Double(cameraPosition.z))
        return state.withLock { guarded -> Decision? in
            guarded.isRefreshPending = false
            guard let snapshot = guarded.snapshot else { return nil }
            guarded.needsRefresh = false
            guarded.lastCamera = camera
            guard snapshot.mode.needsCamera else {
                return Decision(mode: snapshot.mode, facingWallIDs: [])
            }
            let facing = Scene3DWallVisibility.facingWallIDs(
                camera: camera, walls: snapshot.walls, planCenter: snapshot.planCenter
            )
            return Decision(mode: snapshot.mode, facingWallIDs: facing)
        }
    }

    // MARK: SCNSceneRendererDelegate

    // NOTE: Assumes `SCNSceneRenderer.pointOfView` may be read from the render delegate
    // (its presentation node is the documented way to follow the camera per frame) and
    // that the iOS 18 SDK does not isolate `SCNSceneRenderer` to the main actor. If the
    // device build disagrees, drop the delegate and call the coordinator's
    // `refreshWalls(in:)` after preset changes and camera commands instead.
    nonisolated func renderer(_ renderer: any SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let pointOfView = renderer.pointOfView else { return }
        let position = pointOfView.presentation.simdWorldPosition
        let camera = PlanPoint(x: Double(position.x), z: Double(position.z))
        let handler = state.withLock { guarded -> CameraMovedHandler? in
            guard !guarded.isRefreshPending,
                  let snapshot = guarded.snapshot,
                  let handler = guarded.onCameraMoved
            else { return nil }
            let moved = snapshot.mode.needsCamera
                && Scene3DWallVisibility.needsUpdate(previousCamera: guarded.lastCamera, camera: camera)
            guard guarded.needsRefresh || moved else { return nil }
            guarded.isRefreshPending = true
            return handler
        }
        guard let handler else { return }
        Task { @MainActor in handler() }
    }
}
