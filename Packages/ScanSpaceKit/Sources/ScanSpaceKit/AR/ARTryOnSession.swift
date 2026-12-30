import Foundation
import simd

/// Events of an `ARTryOnSessionControlling` session.
public enum ARTryOnSessionEvent: Equatable, Sendable {
    case trackingChanged(ARTrackingQuality)
    /// The first horizontal plane was found: taps on the floor now give positions.
    case floorDetected
    /// The camera stopped (the app went to the background, a call came in).
    case interrupted
    /// The camera runs again. ARKit may need to find the room again
    /// (`.limited(.relocalizing)` follows); what was placed stays where the session
    /// believes it is and can be off until tracking is normal.
    case interruptionEnded
    /// The session stopped with an error; the text is for the user.
    case failed(String)
    case thermalChanged(ARThermalLevel)
    /// A tap met the floor (never an item).
    case floorTapped(ARFloorHit)
    /// A tap met the item with this id.
    case itemTapped(UUID)
    /// A drag or a two-finger turn of an item ended; `pose` is where it stands now, in
    /// the AR world frame. Gesture ticks in between are not reported: the session moves
    /// the item itself.
    case itemMoved(id: UUID, pose: FurniturePose3D)
}

public enum ARTryOnError: Error, Equatable, Sendable, LocalizedError {
    case notSupported
    /// The session is not running (never started, paused or stopped).
    case notRunning
    case photoFailed

    public var errorDescription: String? {
        switch self {
        case .notSupported: ARTryOnSupport.unsupportedMessage
        case .notRunning: "The camera is not running."
        case .photoFailed: "The photo couldn't be taken. Try again."
        }
    }
}

/// Abstraction over the ARKit session and the RealityKit view of the try-on, so its
/// state machine is testable with a fake. The live implementation lives in
/// `App/Platform/AR` and also owns the `ARView` on screen.
///
/// Flow: `events()` → `start(options:)` → (`.trackingChanged`, `.floorDetected`) →
/// `setInteraction`, `setItems`, `setMarkers`, taps and moves → `pause()` / `resume()`
/// when the app leaves and returns → `stop()` when the screen closes.
///
/// Rules every implementation keeps:
/// - Nothing is ever scaled by a gesture.
/// - A session never runs together with RoomPlan or Object Capture: it is owned by one
///   full-screen cover and `stop()` is final.
/// - Camera frames stay inside the implementation. Only `capturePhoto()` hands out an
///   image, and only when the user asked for it.
@MainActor
public protocol ARTryOnSessionControlling: AnyObject {
    /// What this device can do. `isSupported == false` makes `start` throw.
    var support: ARTryOnSupport { get }

    /// A stream of session events. Call once, before `start`; there is one consumer.
    /// The stream finishes after `stop()`.
    func events() -> AsyncStream<ARTryOnSessionEvent>

    /// Starts world tracking with horizontal plane detection, gravity alignment and the
    /// given options.
    /// - Throws: `ARTryOnError.notSupported`.
    func start(options: ARTryOnSessionOptions) throws

    /// Changes occlusion and scene reconstruction while running, without resetting
    /// tracking or removing anchors. Does nothing when not running.
    func update(options: ARTryOnSessionOptions)

    /// Pauses the camera and tracking (the app is not active). Content is kept.
    func pause()

    /// Runs again after `pause()`, keeping the world origin and what was placed.
    func resume()

    /// Stops for good and releases the camera, the scene and every loaded model.
    func stop()

    /// Shows exactly `items`: new ids appear, missing ids go away, known ids take the
    /// given pose and look (an item the user is dragging keeps its live pose until the
    /// gesture ends).
    func setItems(_ items: [ARTryOnItem])

    /// Moves one shown item (nudge and turn buttons). Unknown ids are ignored.
    func setPose(_ pose: FurniturePose3D, forItemID id: UUID)

    /// Outlines one item; `nil` clears the outline.
    func setSelectedItem(_ id: UUID?)

    /// Shows exactly these floor marks.
    func setMarkers(_ markers: [ARTryOnMarker])

    func setInteraction(_ interaction: ARTryOnInteraction)

    /// Where the phone is now; `nil` while tracking has no pose.
    func cameraPose() -> ARCameraPose?

    /// The floor under the centre of the screen (the reticle): the non-gesture way to
    /// place an item or mark a corner. `nil` when the ray meets no floor.
    func floorHitAtScreenCenter() -> ARFloorHit?

    /// A still image of the camera view with the furniture and without the app's
    /// controls, JPEG encoded. Kept in memory only; the caller shares it at the user's
    /// request and stores it nowhere.
    /// - Throws: `ARTryOnError.notRunning`, `.photoFailed`.
    func capturePhoto() async throws -> Data
}
