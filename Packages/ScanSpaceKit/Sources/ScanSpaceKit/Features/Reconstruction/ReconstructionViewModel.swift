import Foundation
import Observation

/// Drives the "Create 3D model" screen: runs the on-device photogrammetry through
/// `PhotogrammetryReconstructing`, writes the scan-list thumbnail and syncs
/// `meta.files` once `model.usdz` is on disk.
///
/// Flow: `start()` → `.running` (progress events) → `.finalizing` (thumbnail, meta)
/// → `.completed(meta)`. Errors end in `.failed(message)`, `cancel()` in `.cancelled`;
/// both allow `start()` again. `cancel()` only works in `.running`: once `.finalizing`
/// starts, `model.usdz` is already installed and the run is finished so `meta.json`
/// matches the folder. The captured images are never touched, so a failed or cancelled
/// run can always be retried.
///
/// iOS allows no GPU work in the background, so leaving the app can make a run fail. Such a
/// run is started again once, automatically, when the app is active (the session continues
/// from its checkpoint); if it fails again, the message says why.
@MainActor
@Observable
public final class ReconstructionViewModel {
    public enum Phase: Equatable, Sendable {
        case idle
        /// `fraction` in `0...1`; `estimatedRemaining` in seconds when known.
        case running(fraction: Double, estimatedRemaining: TimeInterval?)
        /// The model file exists; the thumbnail and `meta.json` are being written.
        case finalizing
        /// `meta` as returned by `ScanStoring.syncFileList`.
        case completed(ScanMeta)
        /// User-facing message.
        case failed(String)
        case cancelled
    }

    /// Longest edge of `thumbnail.jpg` in pixels.
    public static let thumbnailMaxPixelSize = 512

    /// Progress updates that do not change the shown percentage (a new ETA, a fraction
    /// within the same percent) are applied at most this often: 4 Hz
    /// (Phase 7). Photogrammetry reports progress many times per second, and every
    /// applied update redraws the screen.
    public static let progressInterval: TimeInterval = 0.25

    /// Shown while the model is being built. Leaving the app suspends the session.
    public static let keepOpenHint = "Keep ScanSpace open until the model is ready."

    /// Shown when a run failed because the app was left, and the automatic restart failed too.
    public static let interruptedMessage =
        "The work stopped because ScanSpace was in the background. Keep ScanSpace open and try again."

    /// A failure this soon after the app became active again still counts as caused by
    /// having been in the background.
    // NOTE: Tune on a device: it is not documented when a suspended session reports its error.
    public static let interruptionGrace: TimeInterval = 15

    /// Shown instead of the controls when the device can't reconstruct (always in the Simulator).
    public static var unsupportedMessage: String {
        message(for: ReconstructionError.notSupported)
    }

    public let scan: ScanMeta
    public private(set) var phase: Phase = .idle
    /// Chosen by the user before starting. Changing it during a run has no effect on that run.
    public var detail: ReconstructionDetail = .reduced
    /// "Low-texture object" switch: plain, smooth or single-colour objects. Selects the
    /// session's high feature sensitivity (slower). Like `detail`, read at `start()`.
    public var isLowTextureObject = false
    /// The processing stage the running session reported last; reset by `start()`.
    public private(set) var stage: ReconstructionStage?
    /// Photos the session could not use in the current or last run; reset by `start()`.
    public private(set) var unusablePhotoCount = 0

    /// The task consuming the reconstruction stream. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var task: Task<Void, Never>?
    /// Incremented by every `start()` and `cancel()`. Events from an older run are ignored.
    @ObservationIgnored private var runID = 0

    /// Whether the app was left during the current run.
    private enum Interruption {
        case none
        case inBackground
        case returned(at: Date)
    }

    @ObservationIgnored private var interruption = Interruption.none
    /// The current run was started by the automatic restart; it is not restarted again.
    @ObservationIgnored private var isAutomaticRestart = false

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let reconstructor: any PhotogrammetryReconstructing
    @ObservationIgnored private let thumbnails: any ThumbnailGenerating
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    @ObservationIgnored private let containsPhotos: @Sendable (URL) -> Bool
    @ObservationIgnored private let removeFile: @Sendable (URL) -> Void
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var progressThrottle: CaptureThrottle

    /// - Parameters:
    ///   - fileExists: Injected for tests; defaults to `FileManager`.
    ///   - containsPhotos: `true` if the images folder holds a photo; injected for tests.
    ///   - removeFile: Deletes a file or folder, ignoring errors. Used to clear a stale
    ///     `model.partial.usdz` before each run and the checkpoint after it. Defaults to `ModelInstaller.removeIfPresent`.
    ///   - now: The clock of the progress throttle (`progressInterval`); injected for tests.
    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        reconstructor: any PhotogrammetryReconstructing,
        thumbnails: any ThumbnailGenerating,
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) },
        containsPhotos: @escaping @Sendable (URL) -> Bool = { ObjectScanLayout.containsPhotos(in: $0) },
        removeFile: @escaping @Sendable (URL) -> Void = { ModelInstaller.removeIfPresent($0) },
        now: @escaping () -> Date = { Date() }
    ) {
        self.now = now
        self.progressThrottle = CaptureThrottle(minimumInterval: Self.progressInterval)
        self.scan = scan
        self.store = store
        self.reconstructor = reconstructor
        self.thumbnails = thumbnails
        self.fileExists = fileExists
        self.containsPhotos = containsPhotos
        self.removeFile = removeFile
    }

    // MARK: Derived state

    public var isSupported: Bool { reconstructor.isSupported }

    /// `true` while a run is in progress (building or saving the model).
    public var isBusy: Bool {
        switch phase {
        case .running, .finalizing: true
        default: false
        }
    }

    public var canStart: Bool {
        guard isSupported else { return false }
        switch phase {
        case .idle, .failed, .cancelled: return true
        case .running, .finalizing, .completed: return false
        }
    }

    public var canChangeDetail: Bool { canStart }

    /// `true` only while the model is being built. In `.finalizing` the model is already
    /// saved and the run must finish, so the UI hides or disables Cancel.
    public var canCancel: Bool {
        if case .running = phase { return true }
        return false
    }

    /// Progress for a determinate progress bar; `nil` outside `.running`.
    public var progressFraction: Double? {
        if case .running(let fraction, _) = phase { return fraction }
        return nil
    }

    /// Short headline for the current phase.
    public var statusTitle: String {
        switch phase {
        case .idle: "Ready to create the model"
        case .running: "Creating model…"
        case .finalizing: "Saving model…"
        case .completed: "Model ready"
        case .failed: "Couldn't create the model"
        case .cancelled: "Stopped. Your photos are kept, so you can try again."
        }
    }

    /// `"42%"` or `"42% · About 3 min left"` while running, empty otherwise.
    public var progressText: String {
        guard case .running(let fraction, let remaining) = phase else { return "" }
        let percent = Self.percentText(for: fraction)
        guard let remainingText = Self.remainingText(for: remaining) else { return percent }
        return "\(percent) · \(remainingText)"
    }

    /// "Aligning photos", "Building mesh", … while running and once the session reported
    /// a stage; `nil` otherwise.
    public var stageText: String? {
        guard case .running = phase else { return nil }
        return stage?.title
    }

    /// "3 photos could not be used", or `nil` when every photo was used (or before any
    /// run). Stays visible after the run so the result can be judged.
    public var unusablePhotosText: String? {
        switch unusablePhotoCount {
        case ...0: nil
        case 1: "1 photo could not be used"
        default: "\(unusablePhotoCount) photos could not be used"
        }
    }

    /// The error message in `.failed`, otherwise `nil`.
    public var failureMessage: String? {
        if case .failed(let message) = phase { return message }
        return nil
    }

    // MARK: Flow

    /// Starts a reconstruction with the current `detail`. Ignored while a run is in
    /// progress or after completion; allowed again after `.failed` and `.cancelled`.
    public func start() {
        isAutomaticRestart = false
        beginRun()
    }

    private func beginRun() {
        switch phase {
        case .running, .finalizing, .completed:
            return
        case .idle, .failed, .cancelled:
            break
        }
        runID += 1
        let run = runID
        interruption = .none
        stage = nil
        unusablePhotoCount = 0
        progressThrottle = CaptureThrottle(minimumInterval: Self.progressInterval)

        guard isSupported else {
            phase = .failed(Self.unsupportedMessage)
            return
        }

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let imagesDirectory = ObjectScanLayout.imagesDirectory(in: folder)
        guard containsPhotos(imagesDirectory) else {
            phase = .failed(Self.message(for: ReconstructionError.noImages))
            return
        }
        let checkpointDirectory = ObjectScanLayout.checkpointDirectory(in: folder)
        let outputModelURL = ObjectScanLayout.modelURL(in: folder)
        // A run interrupted by the app being killed leaves its in-progress file behind.
        removeFile(ModelInstaller.partialURL(for: outputModelURL))
        let request = ReconstructionRequest(
            imagesDirectory: imagesDirectory,
            // The capture session's checkpoint speeds up reconstruction, but it is optional.
            checkpointDirectory: fileExists(checkpointDirectory) ? checkpointDirectory : nil,
            outputModelURL: outputModelURL,
            detail: detail,
            isLowTextureObject: isLowTextureObject
        )

        phase = .running(fraction: 0, estimatedRemaining: nil)
        let stream = reconstructor.reconstruct(request)
        task = Task { [weak self] in
            do {
                for try await event in stream {
                    guard let self, self.runID == run else { return }
                    switch event {
                    case .progress(let fraction, let estimatedRemaining):
                        self.handleProgress(fraction: fraction, estimatedRemaining: estimatedRemaining)
                    case .stage(let stage):
                        self.handleStage(stage)
                    case .unusablePhotos(let count):
                        self.handleUnusablePhotos(count: count)
                    case .completed(let modelURL):
                        await self.finalize(modelURL: modelURL, run: run)
                        return
                    }
                }
            } catch {
                guard let self, self.runID == run else { return }
                self.runFailed(error)
                return
            }
            // The stream ended without `.completed`. After `cancel()` that is expected.
            guard let self, self.runID == run, !Task.isCancelled else { return }
            self.runFailed(ReconstructionError.outputMissing)
        }
    }

    // MARK: Background

    /// Call when the app goes to the background.
    public func appDidEnterBackground() {
        guard canCancel else { return }
        interruption = .inBackground
    }

    /// Call when the app is active again. Restarts a run that failed in the background.
    public func appDidBecomeActive() {
        guard case .inBackground = interruption else { return }
        switch phase {
        case .running:
            interruption = .returned(at: now())
        case .failed where !isAutomaticRestart:
            restart()
        default:
            interruption = .none
        }
    }

    private func runFailed(_ error: any Error) {
        switch interruption {
        case .none:
            phase = .failed(Self.message(for: error))
        case .inBackground:
            // `appDidBecomeActive` restarts it; a new session could not run now.
            phase = .failed(Self.interruptedMessage)
        case .returned(let date):
            if now().timeIntervalSince(date) > Self.interruptionGrace {
                phase = .failed(Self.message(for: error))
            } else {
                phase = .failed(Self.interruptedMessage)
                if !isAutomaticRestart { restart() }
            }
        }
    }

    private func restart() {
        isAutomaticRestart = true
        beginRun()
    }

    /// Stops the running reconstruction (the stream's termination cancels the
    /// `PhotogrammetrySession`). Images stay on disk.
    ///
    /// Only has an effect in `.running` (see `canCancel`). In `.finalizing` the new
    /// `model.usdz` is already in place, so the run is allowed to finish and sync
    /// `meta.files`; stopping it there would leave the metadata stale.
    public func cancel() {
        guard canCancel else { return }
        runID += 1
        task?.cancel()
        phase = .cancelled
    }

    // MARK: Events

    /// Applies a progress event, throttled: a new percentage passes at once (100 % is one:
    /// `percentText` rounds down), other changes at most every `progressInterval`; an
    /// unchanged phase is not reassigned.
    internal func handleProgress(fraction: Double, estimatedRemaining: TimeInterval?) {
        guard case .running(let shownFraction, _) = phase,
              let next = Self.runningPhase(fraction: fraction, estimatedRemaining: estimatedRemaining),
              next != phase,
              case .running(let nextFraction, _) = next
        else { return }
        let intervalPassed = progressThrottle.allows(at: now())
        let percentChanged = Self.percentText(for: nextFraction) != Self.percentText(for: shownFraction)
        guard intervalPassed || percentChanged else { return }
        phase = next
    }

    /// A new stage passes at once (there are only a few per run, each one announced);
    /// a repeated one is not reassigned.
    internal func handleStage(_ newStage: ReconstructionStage) {
        guard case .running = phase, stage != newStage else { return }
        stage = newStage
    }

    /// Negative counts are ignored, and the count never goes down within a run.
    internal func handleUnusablePhotos(count: Int) {
        guard case .running = phase, count > unusablePhotoCount else { return }
        unusablePhotoCount = count
    }

    /// Validated `.running` phase: NaN fractions are dropped (`nil`), others clamped to
    /// `0...1`; negative or non-finite estimates become `nil`.
    internal static func runningPhase(fraction: Double, estimatedRemaining: TimeInterval?) -> Phase? {
        guard !fraction.isNaN else { return nil }
        let clamped = min(max(fraction, 0), 1)
        let remaining = estimatedRemaining.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        return .running(fraction: clamped, estimatedRemaining: remaining)
    }

    private func finalize(modelURL: URL, run: Int) async {
        guard fileExists(modelURL) else {
            phase = .failed(Self.message(for: ReconstructionError.outputMissing))
            return
        }
        phase = .finalizing

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let imagesDirectory = ObjectScanLayout.imagesDirectory(in: folder)
        let thumbnailURL = ObjectScanLayout.thumbnailURL(in: folder)
        let thumbnails = self.thumbnails
        let maxPixelSize = Self.thumbnailMaxPixelSize
        // Decoding a 48 MP HEIC takes a moment: keep it off the main actor. The
        // thumbnail is optional, so a failure only means the list shows a placeholder.
        let madeThumbnail: Bool
        do {
            try await BlockingWork.run(qos: .utility) {
                try thumbnails.makeThumbnail(fromImagesIn: imagesDirectory, to: thumbnailURL, maxPixelSize: maxPixelSize)
            }
            madeThumbnail = true
        } catch {
            madeThumbnail = false
        }
        // The model is installed, so the checkpoint has no more use. It can be larger than the
        // photos, and Documents is part of the device backup.
        let removeFile = self.removeFile
        let checkpointDirectory = ObjectScanLayout.checkpointDirectory(in: folder)
        try? await BlockingWork.run(qos: .utility) { removeFile(checkpointDirectory) }
        guard run == runID else { return }

        // `ScanStore.syncFileList` rejects a thumbnail name whose file is missing.
        let thumbnailFile = madeThumbnail && fileExists(thumbnailURL) ? ObjectScanLayout.thumbnailFileName : nil
        do {
            let meta = try store.syncFileList(id: scan.id, kind: scan.kind, thumbnailFile: thumbnailFile)
            phase = .completed(meta)
        } catch {
            phase = .failed("The model was saved, but the scan couldn't be updated. " + Self.message(for: error))
        }
    }

    // MARK: Accessibility

    /// What VoiceOver should announce when the phase changes from `old` to `new`, or
    /// `nil` when nothing worth announcing happened (progress updates, no change, reset).
    public nonisolated static func accessibilityAnnouncement(from old: Phase, to new: Phase) -> String? {
        guard old != new else { return nil }
        switch new {
        case .idle:
            return nil
        case .running:
            if case .running = old { return nil }
            return "Creating 3D model"
        case .finalizing:
            return "Saving 3D model"
        case .completed:
            return "3D model ready"
        case .failed(let message):
            return "Couldn't create the 3D model. \(message)"
        case .cancelled:
            return "Stopped. Your photos are kept."
        }
    }

    /// What VoiceOver should announce when the processing stage changes; `nil` for no
    /// change. Progress percentages are not announced (too chatty).
    public nonisolated static func accessibilityAnnouncement(
        fromStage old: ReconstructionStage?,
        to new: ReconstructionStage?
    ) -> String? {
        guard let new, new != old else { return nil }
        return new.title
    }

    // MARK: Formatting

    /// `"42%"`. Rounded down, so 100% only appears when the work is done.
    public static func percentText(for fraction: Double) -> String {
        let clamped = fraction.isNaN ? 0 : min(max(fraction, 0), 1)
        // The epsilon keeps values like 0.29 (28.999… after multiplying) at 29%.
        return "\(Int((clamped * 100 + 1e-9).rounded(.down)))%"
    }

    /// `"Less than a minute left"`, `"About 3 min left"`, `"About 1 h 5 min left"`;
    /// `nil` when unknown or invalid. Minutes are rounded up so the estimate is not optimistic.
    public static func remainingText(for seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        if seconds < 60 { return "Less than a minute left" }
        // Cap absurd estimates to keep the Int conversion safe.
        let totalMinutes = Int(min(seconds / 60, 100_000).rounded(.up))
        if totalMinutes < 60 { return "About \(totalMinutes) min left" }
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        return minutes == 0 ? "About \(hours) h left" : "About \(hours) h \(minutes) min left"
    }

    private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
