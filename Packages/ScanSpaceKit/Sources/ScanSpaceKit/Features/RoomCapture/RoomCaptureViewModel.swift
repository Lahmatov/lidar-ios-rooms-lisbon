import Foundation
import Observation

/// Drives the room scanning screen: scans one or more rooms through
/// `RoomCaptureControlling`, then merges them, writes RoomPlan's files and the app's
/// `floorplan.json` into a new room scan.
///
/// Flow: `start()` → `.capturing` → `finishRoom()` → `.processing` → `.roomCaptured`
/// → `addAnotherRoom()` (back to `.capturing`) or `finish()` → `.merging` → `.saved(meta)`.
/// A room that fails (`.roomFailed`) can be scanned again with `retryRoom()`; rooms
/// captured earlier are kept and can still be saved with `finish()`.
/// While scanning, `.interrupted` (e.g. the app went to the background) offers
/// `continueScanning()` (same room, same AR session) or `finish()` with the rooms
/// captured so far.
///
/// While a room is scanned, RoomPlan's live instruction (held for at least
/// `CaptureGuidanceTiming.hintHoldSeconds`), the counts found so far and, before the first
/// wall, short scanning tips are shown.
///
/// Every captured room is saved at once as a draft: a normal room scan whose
/// `floorplan.json` holds the rooms so far, not merged. A crash or a kill (also during the
/// merge) therefore leaves a usable scan in the Rooms list. `finish()` adds RoomPlan's files
/// to the draft and replaces its plan with the merged one; `cancel()` deletes it. If saving
/// fails, the draft and the controller's rooms are kept, so `finish()` can be tried again
/// from `.failed`, or `keepUnmergedRooms()` ends the flow with the draft.
@MainActor
@Observable
public final class RoomCaptureViewModel {
    public enum Phase: Equatable, Sendable {
        case idle
        /// Scanning room `roomNumber`.
        case capturing
        /// The user tapped Done; RoomPlan is processing the room.
        case processing
        /// Room `roomNumber` is captured; the UI offers "Add another room" and "Finish".
        case roomCaptured(RoomCaptureSummary)
        /// The current room could not be captured (user-facing message). Not final:
        /// the UI offers Try again, Finish (when rooms exist) and Cancel.
        case roomFailed(String)
        /// Scanning room `roomNumber` paused. The UI offers Continue, Finish (when rooms
        /// exist) and Cancel.
        case interrupted(RoomCaptureInterruptionReason)
        /// Merging the rooms and writing the scan folder.
        case merging
        /// The scan is on disk and `meta.files` is up to date.
        case saved(ScanMeta)
        /// Saving or starting failed (user-facing message). `finish()` may be tried
        /// again when `canFinish`.
        case failed(String)
        case cancelled
    }

    public private(set) var phase: Phase = .idle
    /// 1-based number of the room being scanned or just scanned.
    public private(set) var roomNumber = 1
    /// Rooms the controller has captured so far.
    public private(set) var capturedRoomCount = 0
    /// The scan being saved or saved; `nil` before `finish()` and after a failed save.
    public private(set) var scan: ScanMeta?
    /// What RoomPlan has found so far in the room being scanned; `nil` before its first
    /// update. Reset when a new room starts.
    public private(set) var liveSummary: RoomCaptureSummary?
    /// RoomPlan's live instruction as shown (held against flicker); `nil` when there is
    /// nothing to fix or outside `.capturing`.
    public private(set) var scanningInstruction: RoomCaptureInstruction?

    /// Consumes `controller.events()`. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var eventsTask: Task<Void, Never>?
    /// The merge / export / save started by `finish()`. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var saveTask: Task<Void, Never>?
    /// Writes the draft after each captured room. Exposed to tests so they can await it.
    @ObservationIgnored internal private(set) var autosaveTask: Task<Void, Never>?
    /// Re-checks the held instruction once its hold time is over. Exposed to tests.
    @ObservationIgnored internal private(set) var instructionRefreshTask: Task<Void, Never>?

    /// The scan folder that holds the rooms captured so far.
    private struct Draft {
        var meta: ScanMeta
        /// Rooms in its floor plan; 0 for a folder without a plan that could not be deleted.
        var roomCount: Int
    }

    private var draft: Draft?

    @ObservationIgnored private let controller: any RoomCaptureControlling
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let floorPlanStore: any FloorPlanStoring
    @ObservationIgnored private let makeFloorPlan: @Sendable (CapturedStructureDTO) -> FloorPlan
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var latestInstruction: RoomCaptureInstruction = .normal
    @ObservationIgnored private var instructionHold = CaptureHintHold<RoomCaptureInstruction>()
    @ObservationIgnored private var announcementGate = CaptureAnnouncementGate()

    /// The default mapping: `FloorPlanMapper`, then the plan turned onto its main wall
    /// direction (`FloorPlanAxisAligner`), then the Phase 6 clean-up with its default
    /// settings (straightens walls within 3°, joins gaps up to 5 cm).
    public nonisolated static let defaultMakeFloorPlan: @Sendable (CapturedStructureDTO) -> FloorPlan = { structure in
        let aligned = FloorPlanAxisAligner.aligned(FloorPlanMapper.makeFloorPlan(from: structure))
        return FloorPlanPostProcessor().process(aligned).plan
    }

    public init(
        controller: any RoomCaptureControlling,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        makeFloorPlan: @escaping @Sendable (CapturedStructureDTO) -> FloorPlan = RoomCaptureViewModel.defaultMakeFloorPlan,
        now: @escaping () -> Date = { Date() }
    ) {
        self.controller = controller
        self.store = store
        self.floorPlanStore = floorPlanStore
        self.makeFloorPlan = makeFloorPlan
        self.now = now
    }

    // MARK: Derived state

    /// `true` while the live RoomPlan view should be on screen (it shows the result of
    /// the last room behind the prompts).
    public var isShowingCaptureView: Bool {
        switch phase {
        case .capturing, .processing, .roomCaptured, .roomFailed, .interrupted: true
        default: false
        }
    }

    /// `true` until the flow is saved or cancelled. `.failed` stays active: the session
    /// still holds the rooms, so leaving the screen must cancel it.
    public var isActive: Bool {
        switch phase {
        case .saved, .cancelled: false
        default: true
        }
    }

    /// At least one room is captured; the UI confirms a cancel that would drop it.
    public var hasCapturedRooms: Bool {
        capturedRoomCount > 0
    }

    /// `finish()` is available.
    public var canFinish: Bool {
        guard hasCapturedRooms else { return false }
        switch phase {
        case .roomCaptured, .roomFailed, .failed, .interrupted: return true
        default: return false
        }
    }

    /// The save failed, but the rooms are on disk without the merge: `keepUnmergedRooms()`.
    public var canKeepUnmergedRooms: Bool {
        guard case .failed = phase, let draft else { return false }
        return draft.roomCount > 0
    }

    /// RoomPlan ended the room early, so parts may be missing: `rescanRoom()`.
    public var canRescanRoom: Bool {
        guard case .roomCaptured(let summary) = phase else { return false }
        return summary.earlyEndMessage != nil
    }

    /// The room in progress already has walls, or is being processed.
    private var hasRoomDataInProgress: Bool {
        switch phase {
        case .processing: true
        case .capturing, .interrupted: (liveSummary?.wallCount ?? 0) > 0
        default: false
        }
    }

    /// The UI asks before a cancel that would drop scanned rooms, the current one included.
    public var needsCancelConfirmation: Bool {
        hasCapturedRooms || hasRoomDataInProgress
    }

    public var discardPromptMessage: String {
        let count = capturedRoomCount + (hasRoomDataInProgress ? 1 : 0)
        return count > 1
            ? "The \(count) rooms scanned so far will be discarded."
            : "The room scanned so far will be discarded."
    }

    /// `true` in `.interrupted`.
    public var isInterrupted: Bool {
        if case .interrupted = phase { return true }
        return false
    }

    /// Shown before RoomPlan found the first wall of a room.
    public static let scanningTips =
        "Tips: walk along the walls, keep 1-2 m from them, include the floor and ceiling edges, open interior doors and turn the lights on."

    /// Shown in `.interrupted`.
    public static let interruptionBanner =
        "Scanning paused. Point the phone at a part of the room you already scanned to continue."

    /// Scanning tips while scanning, until RoomPlan reports a wall; `nil` otherwise.
    public var tipsText: String? {
        guard phase == .capturing, (liveSummary?.wallCount ?? 0) == 0 else { return nil }
        return Self.scanningTips
    }

    /// "4 walls, 1 door, 2 windows" found so far while scanning (or paused); `nil` before
    /// RoomPlan's first update.
    public var liveSummaryText: String? {
        switch phase {
        case .capturing, .interrupted: liveSummary?.text
        default: nil
        }
    }

    /// The instruction text the overlay shows at the top; `nil` when there is none.
    public var scanningInstructionMessage: String? {
        scanningInstruction?.message
    }

    /// What VoiceOver should announce for the instruction now on screen, or `nil` (no
    /// change, or the last announcement was too recent). Call when `scanningInstruction`
    /// changes.
    public func nextInstructionAnnouncement() -> String? {
        announcementGate.announcement(for: scanningInstructionMessage, at: now())
    }

    public var roomCapturedTitle: String {
        "Room \(roomNumber) captured"
    }

    public var instruction: String {
        switch phase {
        case .idle:
            "Starting room scan…"
        case .capturing:
            roomNumber == 1
                ? "Move slowly around the room and point the camera at every wall, door and window. Tap Done when the room is complete."
                : "Scan room \(roomNumber) the same way. Tap Done when it is complete."
        case .processing:
            "Processing room…"
        case .roomCaptured(let summary):
            Self.capturedText(for: summary)
        case .roomFailed(let message):
            message
        case .interrupted(.appInBackground):
            Self.interruptionBanner
        case .interrupted(.sessionError(let message)):
            "Scanning stopped. \(message) Tap Continue to scan room \(roomNumber) again"
                + (capturedRoomCount > 0 ? ", or Finish to save the rooms scanned so far." : ".")
        case .merging:
            capturedRoomCount > 1 ? "Merging rooms…" : "Saving room…"
        case .saved:
            "Room scan saved."
        case .failed(let message):
            message
        case .cancelled:
            "Scan cancelled."
        }
    }

    private static func capturedText(for summary: RoomCaptureSummary) -> String {
        guard let reason = summary.earlyEndMessage else { return summary.text }
        return "\(summary.text). The scan ended early: \(reason) Check that nothing is missing, or scan the room again."
    }

    // MARK: Flow

    /// Starts scanning the first room. Calling it twice has no effect. Nothing is
    /// written to disk.
    public func start() {
        guard phase == .idle else { return }

        // Subscribe before starting so no early event is missed.
        let stream = controller.events()
        eventsTask = Task { [weak self] in
            for await event in stream {
                // A cancelled task may still receive buffered events; drop them.
                guard let self, !Task.isCancelled else { return }
                self.handle(event)
            }
            // The session ended the stream (cancelled).
            self?.eventsTask = nil
        }

        do {
            try controller.startRoom()
            roomNumber = 1
            phase = .capturing
        } catch {
            eventsTask?.cancel()
            eventsTask = nil
            phase = .failed(Self.message(for: error))
        }
    }

    /// The user is done with the current room; RoomPlan processes it.
    public func finishRoom() {
        guard phase == .capturing else { return }
        controller.finishRoom()
        phase = .processing
        refreshInstruction()
    }

    /// After an interruption: continue scanning the current room in the same session.
    /// If RoomPlan ended the room meanwhile (`.sessionError`), it is scanned again and
    /// what was found so far is cleared.
    public func continueScanning() {
        guard case .interrupted(let reason) = phase else { return }
        do {
            try controller.resumeRoom()
            if case .sessionError = reason {
                liveSummary = nil
            }
            phase = .capturing
        } catch {
            phase = .roomFailed(Self.message(for: error))
        }
        refreshInstruction()
    }

    /// After a captured room: scan the next one in the same session.
    public func addAnotherRoom() {
        guard case .roomCaptured = phase else { return }
        beginNextRoom()
    }

    /// After a failed room: scan it again. Rooms captured earlier are kept.
    public func retryRoom() {
        guard case .roomFailed = phase else { return }
        beginNextRoom()
    }

    /// After a room that ended early: drops it and scans it again.
    public func rescanRoom() {
        guard canRescanRoom else { return }
        controller.discardLastRoom()
        capturedRoomCount = controller.capturedRoomCount
        updateDraft()
        beginNextRoom()
    }

    /// After a failed save: ends the flow with the rooms as they are on disk, not merged.
    public func keepUnmergedRooms() {
        guard canKeepUnmergedRooms, let draft else { return }
        controller.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        // `files` is only used for display, so a failed update must not block the way out.
        let saved = (try? store.syncFileList(id: draft.meta.id, kind: .room, thumbnailFile: nil)) ?? draft.meta
        scan = saved
        phase = .saved(saved)
    }

    /// Merges and exports the rooms into the scan folder and saves the floor plan.
    /// Available when `canFinish`; a second call while merging does nothing.
    public func finish() {
        guard canFinish else { return }
        phase = .merging
        refreshInstruction()
        saveTask = Task { [weak self] in
            await self?.save()
        }
    }

    /// Stops the session, drops all rooms and deletes the draft. Does nothing while merging
    /// (the save completes) and once saved or cancelled.
    public func cancel() {
        switch phase {
        case .merging, .saved, .cancelled:
            return
        case .idle, .capturing, .processing, .roomCaptured, .roomFailed, .interrupted, .failed:
            break
        }
        controller.cancel()
        eventsTask?.cancel()
        eventsTask = nil
        capturedRoomCount = 0
        liveSummary = nil
        // A draft that is being written right now is deleted by `saveDraft`. A folder that
        // can't be deleted stays in the Rooms list, where the user can delete it.
        if let draft { _ = deleteScan(draft.meta) }
        draft = nil
        phase = .cancelled
        refreshInstruction()
    }

    // MARK: Events

    internal func handle(_ event: RoomCaptureEvent) {
        switch event {
        case .roomCaptured(let summary):
            // Only a room that is being scanned, paused or processed can end; late events
            // from a session that is shutting down, or duplicates, are ignored.
            guard isRoomInProgress else { return }
            capturedRoomCount = controller.capturedRoomCount
            phase = .roomCaptured(summary)
            updateDraft()
        case .roomFailed(let message):
            guard isRoomInProgress else { return }
            if isInterrupted {
                // RoomPlan gave up while scanning was paused: stay paused, so the user can
                // scan the room again or finish with the rooms captured so far.
                phase = .interrupted(.sessionError(message))
            } else {
                phase = .roomFailed(message)
            }
        case .instructionChanged(let instruction):
            guard phase == .capturing else { return }
            latestInstruction = instruction
        case .liveSummaryChanged(let summary):
            guard phase == .capturing || isInterrupted else { return }
            // Phase 7: the same counts again must not redraw the overlay.
            if liveSummary != summary { liveSummary = summary }
        case .interrupted(let reason):
            guard phase == .capturing else { return }
            phase = .interrupted(reason)
        case .resumed:
            guard isInterrupted else { return }
            phase = .capturing
        }
        refreshInstruction()
    }

    /// `true` while a room is being scanned, paused or processed.
    private var isRoomInProgress: Bool {
        switch phase {
        case .capturing, .processing, .interrupted: true
        default: false
        }
    }

    // MARK: Live instruction

    /// Recomputes the shown instruction and applies the hold. Instructions are only shown
    /// while scanning; elsewhere the instruction is cleared at once and RoomPlan's last
    /// one is forgotten (a new room starts without stale advice).
    internal func refreshInstruction() {
        guard phase == .capturing else {
            instructionRefreshTask?.cancel()
            instructionRefreshTask = nil
            instructionHold.reset()
            latestInstruction = .normal
            if scanningInstruction != nil { scanningInstruction = nil }
            return
        }
        let candidate: RoomCaptureInstruction? = latestInstruction == .normal ? nil : latestInstruction
        let date = now()
        let shown = instructionHold.propose(candidate, at: date)
        if scanningInstruction != shown { scanningInstruction = shown }
        scheduleInstructionRefresh(after: instructionHold.remainingHold(at: date))
    }

    private func scheduleInstructionRefresh(after delay: TimeInterval?) {
        instructionRefreshTask?.cancel()
        instructionRefreshTask = nil
        guard let delay else { return }
        instructionRefreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refreshInstruction()
        }
    }

    // MARK: Private

    private func beginNextRoom() {
        do {
            try controller.startRoom()
            roomNumber = capturedRoomCount + 1
            liveSummary = nil
            phase = .capturing
        } catch {
            phase = .roomFailed(Self.message(for: error))
        }
        refreshInstruction()
    }

    // MARK: Draft

    /// Brings the draft up to date with the captured rooms. One update runs at a time.
    private func updateDraft() {
        let structure = controller.capturedStructure()
        let roomCount = capturedRoomCount
        let previous = autosaveTask
        autosaveTask = Task { [weak self] in
            await previous?.value
            guard let self, self.phase != .cancelled else { return }
            if roomCount == 0 {
                self.deleteDraft()
            } else {
                // Best effort: the scan goes on, and `finish()` tries again and reports the error.
                _ = try? await self.saveDraft(structure, roomCount: roomCount)
            }
        }
    }

    private func saveDraft(_ structure: CapturedStructureDTO, roomCount: Int) async throws -> ScanMeta {
        let meta = try draft?.meta ?? store.create(kind: .room, name: defaultScanName())
        do {
            try await saveFloorPlan(of: structure, for: meta)
        } catch {
            // A folder without a plan must not show up in the Rooms list; an older plan stays.
            if (draft?.roomCount ?? 0) == 0 {
                draft = deleteScan(meta) ? nil : Draft(meta: meta, roomCount: 0)
            }
            throw error
        }
        guard phase != .cancelled else {
            // Cancelled during the write.
            _ = deleteScan(meta)
            throw CancellationError()
        }
        draft = Draft(meta: meta, roomCount: roomCount)
        return meta
    }

    private func deleteDraft() {
        guard let draft else { return }
        self.draft = deleteScan(draft.meta) ? nil : Draft(meta: draft.meta, roomCount: 0)
    }

    /// Mapping and the (atomic) JSON write both run off the main actor.
    private func saveFloorPlan(of structure: CapturedStructureDTO, for meta: ScanMeta) async throws {
        let folder = store.folderURL(id: meta.id, kind: .room)
        let makeFloorPlan = self.makeFloorPlan
        let floorPlanStore = self.floorPlanStore
        try await BlockingWork.run {
            let plan = makeFloorPlan(structure)
            try floorPlanStore.saveFloorPlan(plan, inScanFolder: folder)
        }
    }

    // MARK: Save

    private func save() async {
        await autosaveTask?.value
        let meta: ScanMeta
        do {
            // Normally the draft is complete; if its last update failed, try again.
            if let draft, draft.roomCount == capturedRoomCount {
                meta = draft.meta
            } else {
                meta = try await saveDraft(controller.capturedStructure(), roomCount: capturedRoomCount)
            }
        } catch {
            // Only a folder without a plan is incomplete; it could not be deleted.
            fail(error, leavesIncompleteScan: draft?.roomCount == 0)
            return
        }
        scan = meta

        let folder = store.folderURL(id: meta.id, kind: .room)
        do {
            let structure = try await controller.exportStructure(toScanFolder: folder)
            try await saveFloorPlan(of: structure, for: meta)
            let synced = try store.syncFileList(id: meta.id, kind: .room, thumbnailFile: nil)
            scan = synced
            phase = .saved(synced)
        } catch {
            // The draft stays: it is a complete scan of the unmerged rooms. The controller
            // keeps its rooms too, so the user can try again.
            fail(error)
        }
    }

    /// Added to the failure message when the folder of a failed save could not be deleted.
    static let incompleteScanHint = "An incomplete scan may remain in the Rooms list. You can delete it there."

    private func fail(_ error: any Error, leavesIncompleteScan: Bool = false) {
        scan = nil
        var message = "Couldn't save the room scan. " + Self.message(for: error)
        if leavesIncompleteScan {
            message += " " + Self.incompleteScanHint
        }
        phase = .failed(message)
    }

    private func defaultScanName() -> String {
        let stamp = now().formatted(date: .abbreviated, time: .shortened)
        return "\(ScanKind.room.displayName) \(stamp)"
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
