import Foundation

/// Platform-neutral mirror of `ObjectCaptureSession.CaptureState`.
public enum ObjectCaptureState: Equatable, Sendable {
    case initializing
    /// Session started; waiting for the user to point at the object.
    case ready
    /// Bounding box is shown and can be adjusted.
    case detecting
    /// Taking photos.
    case capturing
    /// `finish()` was called; the session is writing the remaining images.
    case finishing
    /// All images are in the images directory; the session can be released.
    case completed
    /// User-facing error message.
    case failed(String)
}

/// Platform-neutral subset of `ObjectCaptureSession.Feedback` that the UI shows as hints.
public enum ObjectCaptureFeedback: String, CaseIterable, Sendable {
    case objectTooClose
    case objectTooFar
    case movingTooFast
    case environmentLowLight
    case environmentTooDark
    case outOfFieldOfView
    /// The session recommends *not* flipping the object (e.g. it is symmetric or textureless).
    case objectNotFlippable
    /// The current side already has enough photos.
    case overCapturing
    /// The session can't see the object inside the bounding box.
    case objectNotDetected

    public var message: String {
        switch self {
        case .objectTooClose: "Move further away"
        case .objectTooFar: "Move closer"
        case .movingTooFast: "Slow down"
        case .environmentLowLight: "More light needed"
        case .environmentTooDark: "It's too dark"
        case .outOfFieldOfView: "Keep the object in view"
        case .objectNotFlippable: "This object may not be suitable for flipping"
        case .overCapturing: "Enough photos of this side. Move to a part you haven't covered."
        case .objectNotDetected: "Can't find the object. Point the camera at it."
        }
    }
}

/// Events emitted by an `ObjectCaptureControlling` session.
public enum ObjectCaptureEvent: Equatable, Sendable {
    case stateChanged(ObjectCaptureState)
    /// The user went once around the object (`userCompletedScanPass` became true).
    /// The UI then offers: flip the object, continue without flipping, or finish.
    case scanPassCompleted
    /// The current set of feedback hints (empty when there is nothing to report).
    case feedbackChanged(Set<ObjectCaptureFeedback>)
    /// Photos taken so far in the whole session, and the session's limit when known
    /// (`ObjectCaptureSession.numberOfShotsTaken` / `maximumNumberOfInputImages`).
    case imageCountChanged(taken: Int, maximum: Int?)
    /// Camera tracking became normal again (`true`) or was lost / limited (`false`).
    case trackingChanged(isNormal: Bool)
}

public enum ObjectCaptureError: Error, Equatable, Sendable, LocalizedError {
    case notSupported
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notSupported: UnsupportedCaptureMessage.body(for: .object)
        case .failed(let message): "Object Capture failed: \(message)"
        }
    }
}

/// Abstraction over RealityKit's `ObjectCaptureSession`, so the capture flow view
/// model is testable with a fake. The live implementation lives in `App/Platform`
/// and also exposes the concrete session for `ObjectCaptureView`.
///
/// Flow (Apple's "Scanning objects using Object Capture" sample):
/// `start` → `.ready` → `startDetecting()` → `.detecting` → `startCapturing()` →
/// `.capturing` → `.scanPassCompleted` → `beginNewScanPass(afterFlip:)` (up to 3
/// passes) or `finish()` → `.finishing` → `.completed`.
@MainActor
public protocol ObjectCaptureControlling: AnyObject {
    /// A stream of session events. Call once, before `start`; there is one consumer.
    /// The stream finishes after `.completed`, `.failed` or `cancel()`.
    func events() -> AsyncStream<ObjectCaptureEvent>

    /// Creates both directories if needed and starts the session. Images are written
    /// directly into `imagesDirectory`.
    /// - Throws: `ObjectCaptureError` (e.g. `.notSupported`, or a directory failure).
    func start(imagesDirectory: URL, checkpointDirectory: URL) throws

    /// Shows the bounding box. Returns `false` if detection could not start.
    @discardableResult
    func startDetecting() -> Bool

    /// Goes back from `.detecting` to `.ready`.
    func resetDetection()

    /// Starts taking photos with the current bounding box.
    func startCapturing()

    /// Stops taking photos until `resume()`, while the user reads a prompt or handles the
    /// object. The session state stays `.capturing`.
    func pause()

    /// Takes photos again after `pause()`.
    func resume()

    /// Starts the next scan pass after `.scanPassCompleted`. `afterFlip == true` tells
    /// the session the object was turned over (new bounding box detection).
    func beginNewScanPass(afterFlip: Bool)

    /// Stops capturing and flushes the remaining images (`.finishing` → `.completed`).
    func finish()

    /// Aborts the session. Images written so far stay on disk; the caller decides
    /// whether to delete the scan folder.
    func cancel()
}
