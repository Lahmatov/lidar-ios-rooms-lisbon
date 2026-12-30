import Foundation
import Observation

/// Drives the "Edit Plan" mode of a room (Phase 9, docs/adr/0006): tools, selection,
/// dragging with snapping, typed values, locks, undo and redo, reset to the scan, and
/// saving the edited plan to `plan-edit.json`, debounced.
///
/// This file holds the state and the mode; the behaviour is in the extensions:
/// `+Selection` (taps), `+Gestures` (drags), `+Properties` (the panel's fields and
/// buttons), `+Placement` (adding without tapping the plan), `+Commit` (the one way an
/// edit gets into `state`), `+History` (undo, reset, confirmations) and `+Saving`.
///
/// Rules:
/// - Every edit goes through `PlanEditing.apply`; a refused edit changes nothing and
///   shows the failure's message (`errorMessage` for a tap or a typed value, the
///   preview's `refusal` during a drag).
/// - Drag ticks only write `interaction.preview`. `state` changes once, when the gesture
///   ends; that is one undo step, one `onPlanCommitted` call (which updates the 3D view,
///   the layout validation and the finishes through the room screen) and one scheduled
///   save.
/// - Saves are debounced, go through one serial chain and never replace a file this app
///   version cannot read. A state equal to the scan without locks removes the file.
/// - While `phase` is `.blocked`, nothing can be edited or written until the user
///   confirms to set the unreadable file aside.
/// - Furniture is never moved by the plan editor.
@MainActor
@Observable
public final class PlanEditorViewModel {
    public enum Phase: Equatable, Sendable {
        case ready
        /// The edit file cannot be used; the scan is shown and editing is off.
        case blocked(PlanEditNotice)
    }

    /// Most undo steps kept.
    public static let undoLimit = 50
    public static let defaultSaveDelay: Duration = .milliseconds(600)
    /// One press of a nudge button, in metres.
    public static let nudgeStepMeters: Double = 0.05
    /// Extra touch area around walls, corners and features, in view points. The views
    /// divide it by the plan's scale to get the `tolerance` of `tap` and `beginDrag`.
    public static let touchTolerancePoints: Double = 22

    // MARK: State

    public internal(set) var scan: ScanMeta
    public internal(set) var phase: Phase
    /// The scan, the stored edit and the notice, as last loaded or committed.
    public internal(set) var current: CurrentFloorPlan
    /// The committed plan and locks (unsaved edits included).
    public internal(set) var state: PlanEditState
    /// "Edit Plan" mode is on.
    public internal(set) var isEditing = false
    public internal(set) var tool: PlanEditTool = .select
    public internal(set) var selection: PlanEditSelection?
    /// The property panel of the selection; `nil` without one.
    public internal(set) var properties: PlanEditProperties?
    /// Every wall, door, window and opening of the committed plan, for VoiceOver elements.
    public internal(set) var elements: [PlanEditElement] = []
    /// The length of every wall of the committed plan, with the lock marks.
    public internal(set) var dimensions: [PlanEditDimension] = []
    /// A typed wall length moves this end.
    public internal(set) var movingEnd: PlanWallEnd = .end
    /// A typed wall height or thickness is applied to every wall of the selected wall's room.
    public var appliesWallSizeToRoom = false
    public internal(set) var canUndo = false
    public internal(set) var canRedo = false
    /// "Changed from scan".
    public internal(set) var isChangedFromScan: Bool
    /// What differs from the scan (for the before/after view).
    public internal(set) var changes: PlanChangeSet
    /// The before/after switch: `true` shows the scanned plan instead of the edited one.
    public var showsScannedPlan = false
    /// The last finished edit in words; announced to VoiceOver.
    public internal(set) var statusMessage: String?
    /// Why the last tap, button or typed value was refused.
    public internal(set) var errorMessage: String?
    public internal(set) var pendingConfirmation: PlanEditConfirmation?
    public internal(set) var saveError: String?
    public internal(set) var lengthUnit: LengthUnit

    /// The live preview of the running gesture. Never replaced.
    @ObservationIgnored public let interaction = PlanEditInteractionState()

    // MARK: Dependencies

    @ObservationIgnored let store: any ScanStoring
    @ObservationIgnored let planEditStore: any PlanEditStoring
    @ObservationIgnored let settingsStore: any SettingsStore
    @ObservationIgnored let engine: any PlanEditing
    @ObservationIgnored let locale: Locale
    @ObservationIgnored let performance: any PerformanceRecording
    @ObservationIgnored let makeID: @MainActor () -> UUID
    @ObservationIgnored let onPlanCommitted: @MainActor (CurrentFloorPlan) -> Void
    @ObservationIgnored let onFinishChanges: @MainActor ([PlanEditFinishChange]) -> Void
    @ObservationIgnored let onScanChanged: @MainActor (ScanMeta) -> Void
    @ObservationIgnored let debouncer: Debouncer

    // MARK: Bookkeeping

    @ObservationIgnored var history = LayoutHistory<PlanEditState>(limit: PlanEditorViewModel.undoLimit)
    /// The running drag; `nil` between gestures. No edit is accepted while one runs.
    @ObservationIgnored var gesture: PlanEditGestureSession?
    /// The first tap of the add-wall tool, snapped; the second tap adds the wall.
    @ObservationIgnored var wallDraftStart: PlanPoint?
    /// Goes up with every commit; there are unsaved edits while it differs from
    /// `savedRevision`.
    @ObservationIgnored var revision = 0
    @ObservationIgnored var savedRevision = 0
    /// Saves and removals run one after the other, so an older plan never lands last.
    @ObservationIgnored var writeChain: Task<Void, Never>?

    /// - Parameters:
    ///   - current: what `RoomDetailViewModel.current` holds for the room.
    ///   - makeID: ids of new walls, rooms and features (tests pass fixed ones).
    ///   - onPlanCommitted: called once per finished edit, undo, redo and reset with the
    ///     new current plan; the room screen passes it to `RoomDetailViewModel`.
    ///   - onFinishChanges: called when an edit split or merged rooms.
    ///   - onScanChanged: called when `meta.json` was updated after the first save.
    public init(
        scan: ScanMeta,
        current: CurrentFloorPlan,
        store: any ScanStoring,
        planEditStore: any PlanEditStoring,
        settingsStore: any SettingsStore,
        engine: any PlanEditing = PlanEditEngine(),
        locale: Locale = .current,
        saveDelay: Duration = PlanEditorViewModel.defaultSaveDelay,
        debounceSleep: @escaping Debouncer.Sleep = { duration in _ = try? await Task.sleep(for: duration) },
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        makeID: @escaping @MainActor () -> UUID = { UUID() },
        onPlanCommitted: @escaping @MainActor (CurrentFloorPlan) -> Void = { _ in },
        onFinishChanges: @escaping @MainActor ([PlanEditFinishChange]) -> Void = { _ in },
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.scan = scan
        self.current = current
        self.state = current.editState
        self.phase = PlanEditorViewModel.phase(for: current.notice)
        self.isChangedFromScan = current.isChangedFromScan
        self.changes = PlanChangeSet.make(scanned: current.scanned, edited: current.plan)
        self.store = store
        self.planEditStore = planEditStore
        self.settingsStore = settingsStore
        self.engine = engine
        self.locale = locale
        self.performance = performance
        self.makeID = makeID
        self.onPlanCommitted = onPlanCommitted
        self.onFinishChanges = onFinishChanges
        self.onScanChanged = onScanChanged
        self.debouncer = Debouncer(delay: saveDelay, sleep: debounceSleep)
        self.lengthUnit = settingsStore.load().lengthUnit
        refreshTexts()
    }

    static func phase(for notice: PlanEditNotice?) -> Phase {
        guard let notice, notice.blocksEditing else { return .ready }
        return .blocked(notice)
    }

    // MARK: Derived

    public var canEdit: Bool { phase == .ready }
    /// The notice of the current plan (blocking or not), for the room screen.
    public var notice: PlanEditNotice? { current.notice }
    public var scannedPlan: FloorPlan { current.scanned }
    /// The plan the 2D view shows in edit mode: the scan while the before/after switch
    /// is on "Scanned", else the committed plan.
    public var displayedPlan: FloorPlan { showsScannedPlan ? current.scanned : state.plan }

    /// Edits, undo and reset are accepted: not blocked and no drag is running (a drag is
    /// worked out from the committed state, which must not change under it).
    var acceptsEdits: Bool { canEdit && gesture == nil }
    /// Taps and drags on the plan are accepted.
    var acceptsTouches: Bool { acceptsEdits && isEditing && !showsScannedPlan }
    /// There are edits that are not on disk yet.
    var hasUnsavedChanges: Bool { revision != savedRevision }
    var style: PlanEditRows.Style { PlanEditRows.Style(unit: lengthUnit, locale: locale) }

    // MARK: Mode and tools

    /// Turns "Edit Plan" on. Does nothing while blocked.
    public func beginEditing() {
        guard canEdit, !isEditing else { return }
        refreshSettings()
        errorMessage = nil
        statusMessage = nil
        isEditing = true
    }

    /// Turns "Edit Plan" off: ends a running gesture, clears the selection and the tool
    /// and writes pending edits.
    public func endEditing() {
        endDrag()
        clearWallDraft()
        if tool != .select { tool = .select }
        setSelection(nil)
        pendingConfirmation = nil
        if isEditing { isEditing = false }
        flush()
    }

    /// Another tool drops a wall whose start was tapped but not its end.
    public func setTool(_ tool: PlanEditTool) {
        guard canEdit, tool != self.tool else { return }
        cancelDrag()
        clearWallDraft()
        errorMessage = nil
        self.tool = tool
    }

    public func dismissError() {
        errorMessage = nil
    }

    public func dismissStatus() {
        statusMessage = nil
    }

    /// The length unit may have been changed in Settings.
    public func refreshSettings() {
        let unit = settingsStore.load().lengthUnit
        guard unit != lengthUnit else { return }
        lengthUnit = unit
        refreshTexts()
    }
}
