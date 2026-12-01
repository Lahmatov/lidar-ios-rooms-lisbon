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
    var isSupported: Bool { PhotogrammetrySession.isSupported }

    func reconstruct(_ request: ReconstructionRequest) -> AsyncThrowingStream<ReconstructionEvent, any Error> {
        AsyncThrowingStream { continuation in
            // Detached: the work must not inherit the caller's (main) actor.
            let task = Task.detached(priority: .userInitiated) {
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
        guard PhotogrammetrySession.isSupported else {
            continuation.finish(throwing: ReconstructionError.notSupported)
            return
        }
        guard containsImages(request.imagesDirectory) else {
            continuation.finish(throwing: ReconstructionError.noImages)
            return
        }

        // The session writes to a temporary file next to the final model. The old model is
        // only replaced once the new one is complete, so a cancelled or failed run (or the
        // app being killed) never destroys a working model or leaves a partial `model.usdz`.
        let partialURL = Self.partialModelURL(for: request.outputModelURL)
        Self.removeIfPresent(partialURL)

        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = request.checkpointDirectory

        let box: SessionBox
        do {
            let session = try PhotogrammetrySession(input: request.imagesDirectory, configuration: configuration)
            box = SessionBox(session)
        } catch {
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
            return
        }

        // NOTE: On iPhone only some detail levels are supported (`.reduced` and
        // `.medium` at the time of writing). An unsupported level surfaces as
        // `.requestError`, which is reported as `ReconstructionError.failed`.
        let detail: PhotogrammetrySession.Request.Detail
        switch request.detail {
        case .reduced: detail = .reduced
        case .medium: detail = .medium
        }

        do {
            try box.session.process(requests: [.modelFile(url: partialURL, detail: detail)])
        } catch {
            Self.removeIfPresent(partialURL)
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
            return
        }

        do {
            try await withTaskCancellationHandler {
                var latestFraction = 0.0
                var latestRemaining: TimeInterval?
                for try await output in box.session.outputs {
                    switch output {
                    case .requestProgress(_, fractionComplete: let fraction):
                        latestFraction = fraction
                        continuation.yield(.progress(fraction: fraction, estimatedRemaining: latestRemaining))
                    case .requestProgressInfo(_, let info):
                        // NOTE: `estimatedRemainingTime` is `nil` until the session has an estimate.
                        latestRemaining = info.estimatedRemainingTime
                        continuation.yield(.progress(fraction: latestFraction, estimatedRemaining: latestRemaining))
                    case .requestError(_, let error):
                        Self.removeIfPresent(partialURL)
                        continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
                        return
                    case .processingComplete:
                        do {
                            try Self.installModel(from: partialURL, to: request.outputModelURL)
                            continuation.yield(.completed(request.outputModelURL))
                            continuation.finish()
                        } catch {
                            Self.removeIfPresent(partialURL)
                            continuation.finish(throwing: error)
                        }
                        return
                    case .processingCancelled:
                        Self.removeIfPresent(partialURL)
                        continuation.finish()
                        return
                    default:
                        // inputComplete, requestComplete, invalidSample, skippedSample,
                        // automaticDownsampling, …: nothing to show.
                        break
                    }
                }
                // Outputs ended without `.processingComplete` (e.g. after cancel).
                Self.removeIfPresent(partialURL)
                continuation.finish()
            } onCancel: {
                box.session.cancel()
            }
        } catch {
            Self.removeIfPresent(partialURL)
            continuation.finish(throwing: ReconstructionError.failed(error.localizedDescription))
        }
    }

    /// `model.usdz` → `model.partial.usdz` in the same folder, so the final swap is a rename
    /// on the same volume.
    private static func partialModelURL(for outputURL: URL) -> URL {
        let baseName = outputURL.deletingPathExtension().lastPathComponent
        return outputURL.deletingLastPathComponent()
            .appending(path: "\(baseName).partial.usdz", directoryHint: .notDirectory)
    }

    /// Moves the finished model into place, replacing an older model atomically if there is one.
    private static func installModel(from partialURL: URL, to outputURL: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: partialURL.path(percentEncoded: false)) else {
            throw ReconstructionError.outputMissing
        }
        do {
            if fileManager.fileExists(atPath: outputURL.path(percentEncoded: false)) {
                _ = try fileManager.replaceItemAt(outputURL, withItemAt: partialURL)
            } else {
                try fileManager.moveItem(at: partialURL, to: outputURL)
            }
        } catch {
            throw ReconstructionError.failed("Couldn't save the new model. \(error.localizedDescription)")
        }
    }

    private static func removeIfPresent(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// `true` if the folder holds at least one visible file. A missing folder counts as empty.
    private static func containsImages(_ directory: URL) -> Bool {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return !contents.isEmpty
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
