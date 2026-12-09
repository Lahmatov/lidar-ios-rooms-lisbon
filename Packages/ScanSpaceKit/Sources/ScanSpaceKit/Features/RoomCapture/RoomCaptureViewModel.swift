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
/// The scan folder is created only by `finish()`, so cancelling a capture leaves
/// nothing on disk. If saving fails, the new folder is deleted again (when that is
/// not possible, the failure message says an incomplete scan may remain) and the
/// controller keeps its rooms, so `finish()` can be tried again from `.failed`.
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
    /// The saved scan; `nil` until `.saved` (a failed save deletes its folder again).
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
    /// Re-checks the held instruction once its hold time is over. Exposed to tests.
    @ObservationIgnored internal private(set) var instructionRefreshTask: Task<Void, Never>?

    @ObservationIgnored private let controller: any RoomCaptureControlling
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let floorPlanStore: any FloorPlanStoring
    @ObservationIgnored private let makeFloorPlan: @Sendable (CapturedStructureDTO) -> FloorPlan
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var latestInstruction: RoomCaptureInstruction = .normal
    @ObservationIgnored private var instructionHold = CaptureHintHold<RoomCaptureInstruction>()
    @ObservationIgnored private var announcementGate = CaptureAnnouncementGate()

    /// The default mapping: `FloorPlanMapper`, then the Phase 6 clean-up with its default
    /// settings (straightens walls within 3°, joins gaps up to 5 cm).
    public nonisolated static let defaultMakeFloorPlan: @Sendable (CapturedStructureDTO) -> FloorPlan = { structure in
        FloorPlanPostProcessor().process(FloorPlanMapper.makeFloorPlan(from: structure)).plan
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
            summary.text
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

    /// Creates the scan folder, merges and exports the rooms and saves the floor plan.
    /// Available when `canFinish`; a second call while merging does nothing.
    public func finish() {
        guard canFinish else { return }
        phase = .merging
        refreshInstruction()
        saveTask = Task { [weak self] in
            await self?.save()
        }
    }

    /// Stops the session and drops all rooms. Nothing is on disk before `finish()`, so
    /// there is nothing to delete. Does nothing while merging (the save completes) and
    /// once saved or cancelled.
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

    private func save() async {
        let meta: ScanMeta
        do {
            meta = try store.create(kind: .room, name: defaultScanName())
        } catch {
            fail(error)
            return
        }
        scan = meta

        let folder = store.folderURL(id: meta.id, kind: .room)
        do {
            let structure = try await controller.exportStructure(toScanFolder: folder)
            let makeFloorPlan = self.makeFloorPlan
            let floorPlanStore = self.floorPlanStore
            // Mapping and the JSON write both run off the main actor.
            try await BlockingWork.run {
                let plan = makeFloorPlan(structure)
                try floorPlanStore.saveFloorPlan(plan, inScanFolder: folder)
            }
            let synced = try store.syncFileList(id: meta.id, kind: .room, thumbnailFile: nil)
            scan = synced
            phase = .saved(synced)
        } catch {
            // A half-written scan must not show up in the Rooms list. The controller keeps
            // its rooms, so the user can try again. If the folder can't be removed, it
            // stays in the list (without a floor plan), so the message says so.
            let isFolderRemoved = deleteScan(meta)
            fail(error, leavesIncompleteScan: !isFolderRemoved)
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
