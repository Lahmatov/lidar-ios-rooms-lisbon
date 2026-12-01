import Foundation
import Observation

/// Drives the Object Capture screen: creates the scan folder, starts the capture
/// session through `ObjectCaptureControlling`, maps session events to UI phases and
/// syncs `meta.files` once all images are on disk.
///
/// Flow: `start()` → `.ready` → `startDetecting()` → `.detecting` → `startCapturing()`
/// → `.capturing` → `.passCompleted` → `flipAndContinue()` / `continueWithoutFlip()`
/// (up to `maxScanPasses`) or `finish()` → `.finishing` → `.completed(meta)`.
@MainActor
@Observable
public final class ObjectCaptureViewModel {
    public enum Phase: Equatable, Sendable {
        case idle
        case starting
        case ready
        case detecting
        case capturing
        /// The user went once around the object; the UI offers flip / continue / finish.
        case passCompleted
        case finishing
        /// All images are saved and `meta.files` is up to date.
        case completed(ScanMeta)
        /// User-facing message.
        case failed(String)
        case cancelled
    }

    /// Apple recommends up to three passes (e.g. upright, then on its side twice).
    public static let maxScanPasses = 3

    public private(set) var phase: Phase = .idle
    /// 1-based number of the current scan pass.
    public private(set) var scanPass = 1
    public private(set) var feedback: Set<ObjectCaptureFeedback> = []
    /// The scan folder created by `start()`; `nil` before start and after it was deleted.
    public private(set) var scan: ScanMeta?
    /// Non-fatal hint (e.g. detection could not start). Cleared by the next action or state change.
    public private(set) var errorMessage: String?

    /// Consumes `controller.events()`. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var eventsTask: Task<Void, Never>?

    @ObservationIgnored private let controller: any ObjectCaptureControlling
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let now: () -> Date

    public init(
        controller: any ObjectCaptureControlling,
        store: any ScanStoring,
        now: @escaping () -> Date = { Date() }
    ) {
        self.controller = controller
        self.store = store
        self.now = now
    }

    // MARK: Derived state

    /// `true` while the live camera view should be on screen. Like Apple's sample, the
    /// view appears right after `start()` started the session (the overlay shows
    /// "Starting camera…" on top) and is removed once the session is finishing,
    /// completed or failed.
    public var isShowingCaptureView: Bool {
        switch phase {
        case .starting, .ready, .detecting, .capturing, .passCompleted: true
        default: false
        }
    }

    /// `true` once photos may exist on disk. The UI asks for confirmation before a
    /// cancel in `.capturing` / `.passCompleted` deletes them; `cancel()` does nothing
    /// in `.finishing`.
    public var hasCapturedImages: Bool {
        switch phase {
        case .capturing, .passCompleted, .finishing: true
        default: false
        }
    }

    /// `true` while the flow has not reached a final phase.
    public var isActive: Bool {
        switch phase {
        case .completed, .failed, .cancelled: false
        default: true
        }
    }

    public var canBeginAnotherPass: Bool {
        phase == .passCompleted && scanPass < Self.maxScanPasses
    }

    /// The session suggests not flipping this object (symmetric or textureless).
    public var flipNotRecommended: Bool {
        feedback.contains(.objectNotFlippable)
    }

    /// Hints to show during capture, in a stable order. `objectNotFlippable` is shown
    /// separately in the pass-complete prompt.
    public var feedbackMessages: [String] {
        ObjectCaptureFeedback.allCases
            .filter { $0 != .objectNotFlippable && feedback.contains($0) }
            .map(\.message)
    }

    /// `true` in `.failed` when the scan folder still exists (it may hold images
    /// worth keeping for a later reconstruction).
    public var canKeepFailedScan: Bool {
        if case .failed = phase { return scan != nil }
        return false
    }

    public var passLabel: String {
        "Pass \(scanPass) of \(Self.maxScanPasses)"
    }

    public var instruction: String {
        switch phase {
        case .idle, .starting:
            "Starting camera…"
        case .ready:
            "Point at the object, then tap Continue."
        case .detecting:
            "Fit the box around the object, then tap Start capture."
        case .capturing:
            "Move slowly around the object."
        case .passCompleted:
            passPromptMessage
        case .finishing:
            "Saving images…"
        case .completed:
            "Images saved."
        case .failed(let message):
            message
        case .cancelled:
            "Scan cancelled."
        }
    }

    public var passPromptTitle: String { "Scan pass complete" }

    public var passPromptMessage: String {
        scanPass < Self.maxScanPasses
            ? "Flip the object on its side to capture the bottom, or finish now."
            : "That was the last pass. Tap Finish to save the images."
    }

    public var flipNotRecommendedHint: String {
        "This object may not scan well on its side. Continue without flipping instead."
    }

    // MARK: Flow

    /// Creates the scan folder and starts the session. Calling it twice has no effect.
    public func start() {
        guard phase == .idle else { return }
        phase = .starting
        errorMessage = nil

        let meta: ScanMeta
        do {
            meta = try store.create(kind: .object, name: defaultScanName())
        } catch {
            phase = .failed(Self.message(for: error))
            return
        }
        scan = meta

        // Subscribe before starting so no early state change is missed.
        let stream = controller.events()
        eventsTask = Task { [weak self] in
            for await event in stream {
                // A cancelled task may still receive buffered events; drop them.
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
            // The session ended the stream (completed or failed).
            self?.eventsTask = nil
        }

        let folder = store.folderURL(id: meta.id, kind: .object)
        do {
            try controller.start(
                imagesDirectory: ObjectScanLayout.imagesDirectory(in: folder),
                checkpointDirectory: ObjectScanLayout.checkpointDirectory(in: folder)
            )
        } catch {
            eventsTask?.cancel()
            eventsTask = nil
            // Nothing was captured; don't leave an empty scan in the list.
            if deleteScan(meta) {
                scan = nil
            }
            phase = .failed(Self.message(for: error))
        }
    }

    public func startDetecting() {
        guard phase == .ready else { return }
        errorMessage = nil
        if !controller.startDetecting() {
            errorMessage = "Couldn't find the object. Point at it and try again."
        }
    }

    public func resetDetection() {
        guard phase == .detecting else { return }
        errorMessage = nil
        controller.resetDetection()
    }

    public func startCapturing() {
        guard phase == .detecting else { return }
        errorMessage = nil
        controller.startCapturing()
    }

    /// Next pass after the user turned the object over. The session asks for a new
    /// bounding box, so the flow goes back to `.ready`.
    public func flipAndContinue() {
        guard canBeginAnotherPass else { return }
        errorMessage = nil
        controller.beginNewScanPass(afterFlip: true)
        scanPass += 1
        // NOTE: `beginNewScanPassAfterFlip()` resets the session to `.ready`; set it
        // here too so the UI does not wait for the state event.
        phase = .ready
    }

    /// Next pass with the object in the same position (e.g. a different height).
    public func continueWithoutFlip() {
        guard canBeginAnotherPass else { return }
        errorMessage = nil
        controller.beginNewScanPass(afterFlip: false)
        scanPass += 1
        // The session stays in `.capturing`, so no state event follows.
        phase = .capturing
    }

    public func finish() {
        guard phase == .capturing || phase == .passCompleted else { return }
        errorMessage = nil
        controller.finish()
        // `.finishing` always follows `finish()`; show it right away.
        phase = .finishing
    }

    /// Aborts the session and deletes the scan folder with any photos taken so far.
    ///
    /// Does nothing in `.finishing` (all photos are taken and being saved), `.failed`
    /// (use `discardFailedScan()`, which the user chooses explicitly), `.completed` and
    /// `.cancelled`, so a stray cancel (e.g. `onDisappear`) never deletes a full scan.
    public func cancel() {
        switch phase {
        case .finishing, .failed, .completed, .cancelled:
            return
        case .idle, .starting, .ready, .detecting, .capturing, .passCompleted:
            break
        }
        controller.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        if let scan {
            // A folder that can't be deleted stays visible in the Objects list,
            // where the user can delete it, so the cancel itself still succeeds.
            _ = deleteScan(scan)
        }
        scan = nil
        errorMessage = nil
        phase = .cancelled
    }

    /// In `.failed`: deletes the scan folder (images included). Best effort.
    public func discardFailedScan() {
        guard case .failed = phase, let scan else { return }
        if deleteScan(scan) {
            self.scan = nil
        }
    }

    // MARK: Events

    internal func handle(_ event: ObjectCaptureEvent) {
        // Final phases ignore late events (e.g. from a session that is shutting down).
        guard phase != .idle, isActive else { return }

        switch event {
        case .stateChanged(let state):
            handle(state)
        case .scanPassCompleted:
            if phase == .capturing {
                phase = .passCompleted
            }
        case .feedbackChanged(let newFeedback):
            feedback = newFeedback
        }
    }

    private func handle(_ state: ObjectCaptureState) {
        errorMessage = nil
        switch state {
        case .initializing:
            break
        case .ready:
            phase = .ready
        case .detecting:
            phase = .detecting
        case .capturing:
            // The session stays in `.capturing` while the pass prompt is shown.
            if phase != .passCompleted {
                phase = .capturing
            }
        case .finishing:
            phase = .finishing
        case .completed:
            complete()
        case .failed(let message):
            phase = .failed(message)
        }
    }

    private func complete() {
        // NOTE: Defensive only. `scan` is set for the whole active flow (it becomes `nil`
        // only in `.failed` or `.cancelled`, where events are ignored), so this branch is
        // unreachable from tests; it avoids a force unwrap and never leaves the UI stuck.
        guard let scan else {
            phase = .failed("The scan folder is missing.")
            return
        }
        do {
            let synced = try store.syncFileList(id: scan.id, kind: .object, thumbnailFile: nil)
            self.scan = synced
            phase = .completed(synced)
        } catch {
            phase = .failed("Couldn't update the scan. " + Self.message(for: error))
        }
    }

    // MARK: Helpers

    private func defaultScanName() -> String {
        let stamp = now().formatted(date: .abbreviated, time: .shortened)
        return "\(ScanKind.object.displayName) \(stamp)"
    }

    /// Deletes the scan folder. A folder that is already gone counts as deleted.
    private func deleteScan(_ meta: ScanMeta) -> Bool {
        do {
            try store.delete(id: meta.id, kind: meta.kind)
            return true
        } catch ScanStoreError.scanNotFound {
            return true
        } catch {
            return false
        }
    }

    private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
