// PhotogrammetrySession does not run in the Simulator, so the whole file only
// compiles for a real device. `ReconstructionScreen` uses `UnsupportedReconstructor`
// in the Simulator instead.
#if canImport(RealityKit) && !targetEnvironment(simulator)
import Foundation
import RealityKit
import ScanSpaceKit

/// `PhotogrammetryReconstructing` backed by RealityKit's `PhotogrammetrySession`.
/// Mirrors the reconstruction part of Apple's "Scanning objects using Object Capture"
/// sample. Apple requires the `ObjectCaptureSession` to be released before this runs.
struct LivePhotogrammetryReconstructor: PhotogrammetryReconstructing {
    /// A cancelled session needs time to stop. The next one starts only after it: two at
    /// once would exceed the memory limit and share the checkpoint and the partial model.
    private static let runs = SerialTaskChain()

    var isSupported: Bool { PhotogrammetrySession.isSupported }

    func reconstruct(_ request: ReconstructionRequest) -> AsyncThrowingStream<ReconstructionEvent, any Error> {
        AsyncThrowingStream { continuation in
            // A detached task: the work must not inherit the caller's (main) actor.
            let task = Self.runs.enqueue(priority: .userInitiated) {
                await Self.run(request, continuation: continuation)
            }
            // Consumer cancelled or dropped the stream → cancel the task, whose
            // cancellation handler cancels the session. A normal finish (we called
            // `finish` ourselves) must not cancel a session that just completed.
            continuation.onTermination = { termination in
                if case .cancelled = termination {
                    task.cancel()
                }
            }
        }
    }

    // MARK: Private

    private typealias Continuation = AsyncThrowingStream<ReconstructionEvent, any Error>.Continuation

    private static func run(_ request: ReconstructionRequest, continuation: Continuation) async {
        // Cancelled while it waited for the previous run.
        guard !Task.isCancelled else {
            continuation.finish()
            return
        }
        guard PhotogrammetrySession.isSupported else {
            continuation.finish(throwing: ReconstructionError.notSupported)
            return
        }
        guard ObjectScanLayout.containsPhotos(in: request.imagesDirectory) else {
            continuation.finish(throwing: ReconstructionError.noImages)
            return
        }

        // The session writes to a temporary file next to the final model. The old model is
        // only replaced once the new one is complete, so a cancelled or failed run (or the
        // app being killed) never destroys a working model or leaves a partial `model.usdz`.
        let partialURL = ModelInstaller.partialURL(for: request.outputModelURL)
        ModelInstaller.removeIfPresent(partialURL)

        let configuration = makeConfiguration(for: request)

        let box: SessionBox
        do {
            let session = try PhotogrammetrySession(input: request.imagesDirectory, configuration: configuration)
            box = SessionBox(session)
        } catch {
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
            return
        }

        // On iOS, PhotogrammetrySession.Request.Detail has no `.medium` (it is
        // macOS-only; the iOS SDK rejects it at compile time). On-device
        // reconstruction on iPhone uses `.reduced`. The UI only offers
        // `ReconstructionScreen.availableDetails`, so `.medium` never reaches here.
        let detail: PhotogrammetrySession.Request.Detail
        switch request.detail {
        case .reduced, .medium: detail = .reduced
        }

        do {
            try box.session.process(requests: [.modelFile(url: partialURL, detail: detail)])
        } catch {
            ModelInstaller.removeIfPresent(partialURL)
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
            return
        }

        do {
            try await withTaskCancellationHandler {
                var latestFraction = 0.0
                var latestRemaining: TimeInterval?
                var latestStage: ReconstructionStage?
                var unusablePhotoCount = 0
                for try await output in box.session.outputs {
                    switch output {
                    case .requestProgress(_, fractionComplete: let fraction):
                        latestFraction = fraction
                        continuation.yield(.progress(fraction: fraction, estimatedRemaining: latestRemaining))
                    case .requestProgressInfo(_, let info):
                        // NOTE: `estimatedRemainingTime` is `nil` until the session has an estimate.
                        latestRemaining = info.estimatedRemainingTime
                        continuation.yield(.progress(fraction: latestFraction, estimatedRemaining: latestRemaining))
                        // NOTE: `processingStage` (`ProcessingStage?`) is iOS 17+. Going through
                        // `Any?` compiles whether or not it is optional, and the stage is read by
                        // name, so new SDK stages are skipped rather than guessed.
                        let reportedStage: Any? = info.processingStage
                        if let reportedStage,
                           let stage = ReconstructionStage(sdkName: String(describing: reportedStage)),
                           stage != latestStage {
                            latestStage = stage
                            continuation.yield(.stage(stage))
                        }
                    case .invalidSample, .skippedSample:
                        // NOTE: Counts events. A photo reported as both invalid and skipped
                        // would count twice; verify on a device whether that happens.
                        unusablePhotoCount += 1
                        continuation.yield(.unusablePhotos(count: unusablePhotoCount))
                    case .requestError(_, let error):
                        // Finishing the stream ourselves does not trigger the cancellation
                        // handler, so stop the session explicitly before leaving the loop.
                        box.session.cancel()
                        ModelInstaller.removeIfPresent(partialURL)
                        continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
                        return
                    case .processingComplete:
                        do {
                            try ModelInstaller.install(partial: partialURL, to: request.outputModelURL)
                            continuation.yield(.completed(request.outputModelURL))
                            continuation.finish()
                        } catch {
                            ModelInstaller.removeIfPresent(partialURL)
                            continuation.finish(throwing: error)
                        }
                        return
                    case .processingCancelled:
                        ModelInstaller.removeIfPresent(partialURL)
                        continuation.finish()
                        return
                    default:
                        // inputComplete, requestComplete, automaticDownsampling, …:
                        // nothing to show.
                        break
                    }
                }
                // Outputs ended without `.processingComplete` (e.g. after cancel).
                ModelInstaller.removeIfPresent(partialURL)
                continuation.finish()
            } onCancel: {
                box.session.cancel()
            }
        } catch {
            ModelInstaller.removeIfPresent(partialURL)
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
        }
    }

    /// Session settings for photos from one Object Capture session.
    private static func makeConfiguration(for request: ReconstructionRequest) -> PhotogrammetrySession.Configuration {
        var configuration = PhotogrammetrySession.Configuration()
        // Reuses the capture session's checkpoint (`<scan>/Checkpoint/`) when present.
        configuration.checkpointDirectory = request.checkpointDirectory
        // The photos come from one capture session, in the order they were taken, so
        // neighbouring file names are neighbouring views; sequential ordering lets the
        // session match neighbours first.
        // NOTE: `sampleOrdering` / `featureSensitivity` exist on iOS 17+ (they predate
        // iOS support on macOS); verify the effect on a device.
        configuration.sampleOrdering = .sequential
        // `.high` finds more matching points on plain, low-texture objects but is slower.
        configuration.featureSensitivity = request.isLowTextureObject ? .high : .normal
        // NOTE: `isObjectMaskingEnabled` is left at its default (on): it separates the
        // object from the background using the capture's bounding box and depth data.
        return configuration
    }
}

/// Lets the `@Sendable` cancellation handler reach the session.
/// NOTE: `PhotogrammetrySession` may not be declared `Sendable`; `cancel()` is
/// documented to be callable while `outputs` is being iterated, which is all this box is used for.
private final class SessionBox: @unchecked Sendable {
    let session: PhotogrammetrySession

    init(_ session: PhotogrammetrySession) {
        self.session = session
    }
}
#endif
