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

    /// Prompts during which the session must not take photos.
    private enum PauseReason: Hashable {
        case passPrompt
        case discardPrompt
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
    /// Photos taken so far in the whole session.
    public private(set) var imageCount = 0
    /// The session's photo limit, when it reports one.
    public private(set) var maximumImageCount: Int?
    /// `false` while the session reports lost or limited camera tracking.
    public private(set) var isTrackingNormal = true
    /// The one live hint the overlay shows (see `ObjectCaptureGuidance.primaryHint`). A
    /// hint stays at least `CaptureGuidanceTiming.hintHoldSeconds`, so it does not flicker.
    /// `nil` outside `.ready`, `.detecting` and `.capturing`.
    public private(set) var primaryHint: ObjectCaptureHint?
    /// `true` once `.finishing` takes unusually long (e.g. the app was sent to the background
    /// while saving). The UI then offers `continueWithSavedPhotos()`.
    public private(set) var isFinishingOverdue = false

    /// Consumes `controller.events()`. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var eventsTask: Task<Void, Never>?

    /// Re-checks the held hint once its hold time is over. Exposed to tests.
    @ObservationIgnored internal private(set) var hintRefreshTask: Task<Void, Never>?

    @ObservationIgnored private let controller: any ObjectCaptureControlling
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let finishingTimeout: Duration
    @ObservationIgnored private var finishingTimeoutTask: Task<Void, Never>?
    /// The session is paused while this is not empty.
    @ObservationIgnored private var pauseReasons: Set<PauseReason> = []
    /// Stays `true` even if the session resets its counter, so photos are never overlooked.
    @ObservationIgnored private var hasTakenPhotos = false
    @ObservationIgnored private var hintHold = CaptureHintHold<ObjectCaptureHint>()
    @ObservationIgnored private var announcementGate = CaptureAnnouncementGate()
    /// `imageCount` when the current pass started.
    @ObservationIgnored private var imagesAtPassStart = 0

    public init(
        controller: any ObjectCaptureControlling,
        store: any ScanStoring,
        now: @escaping () -> Date = { Date() },
        finishingTimeout: Duration = .seconds(30)
    ) {
        self.controller = controller
        self.store = store
        self.now = now
        self.finishingTimeout = finishingTimeout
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
    /// cancel deletes them, also while the box is set up again after a flip; `cancel()`
    /// does nothing in `.finishing`.
    public var hasCapturedImages: Bool {
        switch phase {
        case .capturing, .passCompleted, .finishing: true
        case .ready, .detecting: hasTakenPhotos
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

    /// Photo counts for the guidance policy.
    public var progress: ObjectCaptureProgress {
        ObjectCaptureProgress(
            imageCount: imageCount,
            maximumImageCount: maximumImageCount,
            imagesThisPass: imageCount - imagesAtPassStart,
            scanPass: scanPass,
            maxScanPasses: Self.maxScanPasses
        )
    }

    /// "24 photos" or "24 of 200 photos".
    public var imageCountText: String {
        ObjectCaptureGuidance.imageCountText(for: progress)
    }

    /// "24 photos, pass 1 of 3. Aim for 20-30 per pass …".
    public var coverageText: String {
        ObjectCaptureGuidance.coverageText(for: progress)
    }

    public var primaryHintMessage: String? {
        primaryHint?.message
    }

    /// Shown next to Finish when there are few photos; Finish still works.
    public var finishWarning: String? {
        ObjectCaptureGuidance.finishWarning(imageCount: imageCount)
    }

    /// What VoiceOver should announce for the hint now on screen, or `nil` (no change,
    /// or the last announcement was too recent). Call when `primaryHint` changes.
    public func nextHintAnnouncement() -> String? {
        announcementGate.announcement(for: primaryHintMessage, at: now())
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
        resumeSession()
        controller.beginNewScanPass(afterFlip: true)
        scanPass += 1
        imagesAtPassStart = imageCount
        // NOTE: `beginNewScanPassAfterFlip()` resets the session to `.ready`; set it
        // here too so the UI does not wait for the state event.
        phase = .ready
        refreshPrimaryHint()
    }

    /// Next pass with the object in the same position (e.g. a different height).
    public func continueWithoutFlip() {
        guard canBeginAnotherPass else { return }
        errorMessage = nil
        resumeSession()
        controller.beginNewScanPass(afterFlip: false)
        scanPass += 1
        imagesAtPassStart = imageCount
        // The session stays in `.capturing`, so no state event follows.
        phase = .capturing
        refreshPrimaryHint()
    }

    public func finish() {
        guard phase == .capturing || phase == .passCompleted else { return }
        errorMessage = nil
        resumeSession()
        controller.finish()
        // `.finishing` always follows `finish()`; show it right away.
        enterFinishing()
        refreshPrimaryHint()
    }

    /// Stops waiting for a session that never reports `.completed` and goes on with the
    /// photos already on disk. Only once `isFinishingOverdue`.
    public func continueWithSavedPhotos() {
        guard phase == .finishing, isFinishingOverdue else { return }
        controller.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        complete()
    }

    /// Call when the "Discard this scan?" box opens or closes: no photos are taken behind it.
    public func setDiscardPromptShown(_ isShown: Bool) {
        if isShown {
            pauseSession(for: .discardPrompt)
        } else {
            resumeSession(after: .discardPrompt)
        }
    }

    // MARK: Pausing

    /// Only a session that takes photos is paused.
    private func pauseSession(for reason: PauseReason) {
        guard phase == .capturing || phase == .passCompleted else { return }
        if pauseReasons.isEmpty { controller.pause() }
        pauseReasons.insert(reason)
    }

    private func resumeSession(after reason: PauseReason) {
        guard pauseReasons.remove(reason) != nil, pauseReasons.isEmpty, isActive else { return }
        controller.resume()
    }

    /// Ends every pause: the next pass and `finish()` need a running session.
    private func resumeSession() {
        guard !pauseReasons.isEmpty else { return }
        pauseReasons = []
        controller.resume()
    }

    private func enterFinishing() {
        setPhase(.finishing)
        guard finishingTimeoutTask == nil else { return }
        let timeout = finishingTimeout
        finishingTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, !Task.isCancelled, self.phase == .finishing else { return }
            self.isFinishingOverdue = true
        }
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
        refreshPrimaryHint()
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
                // The user now turns the object over by hand; those photos would spoil the model.
                pauseSession(for: .passPrompt)
            }
        // Phase 7: an event that repeats the current value must not reassign it
        // (Observation reports every assignment, and the overlay would redraw).
        case .feedbackChanged(let newFeedback):
            if feedback != newFeedback { feedback = newFeedback }
        case .imageCountChanged(let taken, let maximum):
            let count = Swift.max(0, taken)
            let limit = maximum.flatMap { $0 > 0 ? $0 : nil }
            if imageCount != count { imageCount = count }
            if count > 0 { hasTakenPhotos = true }
            if maximumImageCount != limit { maximumImageCount = limit }
            // A session that restarted its count must not leave a negative pass count.
            imagesAtPassStart = Swift.min(imagesAtPassStart, imageCount)
        case .trackingChanged(let isNormal):
            if isTrackingNormal != isNormal { isTrackingNormal = isNormal }
        }
        refreshPrimaryHint()
    }

    private func handle(_ state: ObjectCaptureState) {
        if errorMessage != nil { errorMessage = nil }
        switch state {
        case .initializing:
            break
        case .ready:
            setPhase(.ready)
        case .detecting:
            setPhase(.detecting)
        case .capturing:
            // The session stays in `.capturing` while the pass prompt is shown.
            if phase != .passCompleted {
                setPhase(.capturing)
            }
        case .finishing:
            enterFinishing()
        case .completed:
            complete()
        case .failed(let message):
            deleteScanWithoutPhotos()
            phase = .failed(message)
        }
    }

    /// A session that failed before its first photo (e.g. no camera access) leaves nothing
    /// worth keeping, so no empty entry stays in the Objects list.
    private func deleteScanWithoutPhotos() {
        guard let scan, !hasTakenPhotos else { return }
        let images = ObjectScanLayout.imagesDirectory(in: store.folderURL(id: scan.id, kind: .object))
        guard !ObjectScanLayout.containsPhotos(in: images), deleteScan(scan) else { return }
        self.scan = nil
    }

    private func setPhase(_ newPhase: Phase) {
        if phase != newPhase { phase = newPhase }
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

    // MARK: Live hint

    /// Recomputes the live hint and applies the hold. Hints are only shown while the
    /// camera view is up and no prompt covers it; elsewhere the hint is cleared at once.
    internal func refreshPrimaryHint() {
        let showsHints: Bool
        switch phase {
        case .ready, .detecting, .capturing: showsHints = true
        default: showsHints = false
        }
        guard showsHints else {
            hintRefreshTask?.cancel()
            hintRefreshTask = nil
            hintHold.reset()
            if primaryHint != nil { primaryHint = nil }
            return
        }

        let candidate = ObjectCaptureGuidance.primaryHint(
            progress: progress,
            feedback: feedback,
            isTrackingNormal: isTrackingNormal,
            isCapturing: phase == .capturing
        )
        let date = now()
        let shown = hintHold.propose(candidate, at: date)
        if primaryHint != shown { primaryHint = shown }
        scheduleHintRefresh(after: hintHold.remainingHold(at: date))
    }

    /// A newer hint waits for the current one's hold time; check again once it is over.
    private func scheduleHintRefresh(after delay: TimeInterval?) {
        hintRefreshTask?.cancel()
        hintRefreshTask = nil
        guard let delay else { return }
        hintRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refreshPrimaryHint()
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
