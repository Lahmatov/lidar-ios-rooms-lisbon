// The Simulator SDK does not provide a working ObjectCaptureSession, so the whole
// file only compiles for a real device. `ObjectCaptureScreen` shows an
// "unsupported" message in the Simulator instead.
#if canImport(RealityKit) && !targetEnvironment(simulator)
import ARKit
import Foundation
import RealityKit
// ObjectCaptureSession/ObjectCaptureView live in RealityKit's SwiftUI cross-import
// overlay (_RealityKit_SwiftUI), which is only visible when SwiftUI is imported too.
import SwiftUI
import ScanSpaceKit

/// `ObjectCaptureControlling` backed by RealityKit's `ObjectCaptureSession`.
/// Mirrors `AppDataModel` in Apple's "Scanning objects using Object Capture" sample.
///
/// Owned by `ObjectCaptureScreen` only. Apple asks to release the capture session
/// before a `PhotogrammetrySession` starts, so no other object may keep a reference
/// to `session`.
@MainActor
final class LiveObjectCaptureController: ObjectCaptureControlling {
    /// Created on first use, so a controller that SwiftUI builds and throws away
    /// (a re-created view struct) never allocates a session.
    private(set) lazy var session = ObjectCaptureSession()

    private var continuation: AsyncStream<ObjectCaptureEvent>.Continuation?
    private var tasks: [Task<Void, Never>] = []
    /// Last values sent, so the poll only emits changes.
    private var lastImageCount: (taken: Int, maximum: Int?)?
    private var lastTrackingIsNormal: Bool?

    /// How often the photo count and camera tracking are re-read while events flow.
    private static let pollInterval: Duration = .milliseconds(500)

    func events() -> AsyncStream<ObjectCaptureEvent> {
        // A second call replaces the first consumer.
        finishEvents()
        let (stream, continuation) = AsyncStream.makeStream(of: ObjectCaptureEvent.self)
        self.continuation = continuation

        tasks.append(Task { [weak self] in
            guard let updates = self?.session.stateUpdates else { return }
            for await state in updates {
                guard let self else { return }
                let mapped = Self.map(state)
                self.pollCountersAndTracking()
                self.continuation?.yield(.stateChanged(mapped))
                switch mapped {
                case .completed, .failed:
                    self.finishEvents()
                    return
                default:
                    break
                }
            }
        })

        tasks.append(Task { [weak self] in
            guard let updates = self?.session.userCompletedScanPassUpdates else { return }
            for await passCompleted in updates where passCompleted {
                guard let self else { return }
                self.pollCountersAndTracking()
                self.continuation?.yield(.scanPassCompleted)
            }
        })

        tasks.append(Task { [weak self] in
            guard let updates = self?.session.feedbackUpdates else { return }
            for await feedback in updates {
                guard let self else { return }
                self.continuation?.yield(.feedbackChanged(Self.map(feedback)))
                self.pollCountersAndTracking()
            }
        })

        // NOTE: The photo count and tracking state are re-read on every state, feedback
        // and pass event and on a 0.5 s poll, instead of observing
        // `numberOfShotsTakenUpdates` / `cameraTrackingUpdates`: those sequence names
        // could not be verified for the iOS 18 SDK here, while plain property reads
        // are cheap and certain. Switch to the update sequences once verified on a device.
        tasks.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard let self else { return }
                self.pollCountersAndTracking()
            }
        })

        return stream
    }

    func start(imagesDirectory: URL, checkpointDirectory: URL) throws {
        guard ObjectCaptureSession.isSupported else {
            throw ObjectCaptureError.notSupported
        }
        do {
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: checkpointDirectory, withIntermediateDirectories: true)
        } catch {
            throw ObjectCaptureError.failed("Couldn't create the image folder. \(error.localizedDescription)")
        }

        var configuration = ObjectCaptureSession.Configuration()
        // The checkpoint is reused by `LivePhotogrammetryReconstructor`, which speeds up
        // reconstruction.
        configuration.checkpointDirectory = checkpointDirectory
        // Over-capture stays off on purpose. It takes extra photos meant for a higher
        // detail rebuild on a Mac. On iPhone the reconstruction runs at `.reduced` detail
        // and gains nothing from them, while they cost capture time, storage and memory
        // and use up the session's photo limit sooner. See docs/scanning-limits.md.
        configuration.isOverCaptureEnabled = false
        // Photos are written straight into `imagesDirectory` (`<scan>/Images/`) and the
        // reconstruction reads them from there; nothing copies them.
        session.start(imagesDirectory: imagesDirectory, configuration: configuration)
    }

    @discardableResult
    func startDetecting() -> Bool {
        session.startDetecting()
    }

    func resetDetection() {
        session.resetDetection()
    }

    func startCapturing() {
        session.startCapturing()
    }

    func pause() {
        session.pause()
    }

    func resume() {
        session.resume()
    }

    func beginNewScanPass(afterFlip: Bool) {
        if afterFlip {
            session.beginNewScanPassAfterFlip()
        } else {
            session.beginNewScanPass()
        }
    }

    func finish() {
        session.finish()
    }

    func cancel() {
        session.cancel()
        finishEvents()
    }

    // MARK: Private

    private func finishEvents() {
        continuation?.finish()
        continuation = nil
        for task in tasks {
            task.cancel()
        }
        tasks = []
        lastImageCount = nil
        lastTrackingIsNormal = nil
    }

    /// Sends `.imageCountChanged` and `.trackingChanged` when the values changed.
    private func pollCountersAndTracking() {
        guard let continuation else { return }
        // NOTE: `numberOfShotsTaken` and `maximumNumberOfInputImages` are iOS 17+
        // instance properties of `ObjectCaptureSession` (used by Apple's sample for its
        // "N/M" counter). Verify on a device that the limit is non-zero.
        let taken = session.numberOfShotsTaken
        let maximum = session.maximumNumberOfInputImages
        let reportedMaximum: Int? = maximum > 0 ? maximum : nil
        if lastImageCount?.taken != taken || lastImageCount?.maximum != reportedMaximum {
            lastImageCount = (taken, reportedMaximum)
            continuation.yield(.imageCountChanged(taken: taken, maximum: reportedMaximum))
        }

        // NOTE: `ObjectCaptureSession.cameraTracking` is documented as an
        // `ARCamera.TrackingState` (iOS 17+). The case pattern compiles for any enum with
        // a payload-free `normal` case. If the device build fails here, set
        // `isNormal = true` and drop the tracking hint; nothing else depends on it.
        let isNormal: Bool
        if case .normal = session.cameraTracking {
            isNormal = true
        } else {
            isNormal = false
        }
        if lastTrackingIsNormal != isNormal {
            lastTrackingIsNormal = isNormal
            continuation.yield(.trackingChanged(isNormal: isNormal))
        }
    }

    private static func map(_ state: ObjectCaptureSession.CaptureState) -> ObjectCaptureState {
        switch state {
        case .initializing: .initializing
        case .ready: .ready
        case .detecting: .detecting
        case .capturing: .capturing
        case .finishing: .finishing
        case .completed: .completed
        case .failed(let error): .failed(error.localizedDescription)
        @unknown default: .failed("Object Capture stopped unexpectedly.")
        }
    }

    private static func map(_ feedback: Set<ObjectCaptureSession.Feedback>) -> Set<ObjectCaptureFeedback> {
        Set(feedback.compactMap { item -> ObjectCaptureFeedback? in
            switch item {
            case .objectTooClose: .objectTooClose
            case .objectTooFar: .objectTooFar
            case .movingTooFast: .movingTooFast
            case .environmentLowLight: .environmentLowLight
            case .environmentTooDark: .environmentTooDark
            case .outOfFieldOfView: .outOfFieldOfView
            case .objectNotFlippable: .objectNotFlippable
            // NOTE: iOS 17+ cases; verify on a device that they are reported.
            case .overCapturing: .overCapturing
            case .objectNotDetected: .objectNotDetected
            // Hints from newer SDKs are not shown.
            default: nil
            }
        })
    }
}
#endif
