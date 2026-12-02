// The Simulator SDK does not provide a working ObjectCaptureSession, so the whole
// file only compiles for a real device. `ObjectCaptureScreen` shows an
// "unsupported" message in the Simulator instead.
#if canImport(RealityKit) && !targetEnvironment(simulator)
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
                self.continuation?.yield(.scanPassCompleted)
            }
        })

        tasks.append(Task { [weak self] in
            guard let updates = self?.session.feedbackUpdates else { return }
            for await feedback in updates {
                guard let self else { return }
                self.continuation?.yield(.feedbackChanged(Self.map(feedback)))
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
        configuration.checkpointDirectory = checkpointDirectory
        // Over-capture adds extra shots for later passes; keep the image set lean on iPhone.
        configuration.isOverCaptureEnabled = false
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
            // Other hints (e.g. over-capturing, object not detected) aren't shown.
            default: nil
            }
        })
    }
}
#endif
