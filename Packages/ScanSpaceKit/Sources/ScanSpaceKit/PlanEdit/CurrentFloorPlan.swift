import Foundation

/// Something the user should know about the edited plan of a room.
public enum PlanEditNotice: Equatable, Sendable {
    /// `plan-edit.json` is damaged. The scan is shown. Editing stays off until the user
    /// confirms to set the file aside.
    case editUnreadable(String)
    /// `plan-edit.json` was written by a newer app version. The scan is shown and the
    /// file is left alone; editing stays off unless the user confirms to set it aside.
    case editFromNewerVersion(Int)
    /// The file exists but could not be read just now. The scan is shown; opening the
    /// room again tries again. Editing stays off, so nothing is overwritten.
    case editTemporarilyUnavailable(String)
    /// The scan was processed again after the plan was edited. The edited plan is still
    /// the current one; "Reset to scan" switches to the new scan.
    case scanChangedSinceEdit

    /// Whether the plan must not be edited (and the edit file not written) right now.
    public var blocksEditing: Bool {
        switch self {
        case .editUnreadable, .editFromNewerVersion, .editTemporarilyUnavailable: true
        case .scanChangedSinceEdit: false
        }
    }

    /// Whether the user can get out of the block by setting the file aside.
    public var canSetAside: Bool {
        switch self {
        case .editUnreadable, .editFromNewerVersion: true
        case .editTemporarilyUnavailable, .scanChangedSinceEdit: false
        }
    }

    /// One or two sentences for the room screen.
    public var message: String {
        switch self {
        case .editUnreadable:
            "The edited plan of this room can't be read, so the scanned plan is shown. To edit the plan again, set the damaged file aside."
        case .editFromNewerVersion:
            "This plan was edited with a newer version of ScanSpace, so the scanned plan is shown. Update ScanSpace to see the edits."
        case .editTemporarilyUnavailable:
            "The edited plan couldn't be opened just now, so the scanned plan is shown. Open the room again to retry."
        case .scanChangedSinceEdit:
            "The scan was processed again after you edited the plan. Your edited plan is still shown. Reset to scan to use the new scan."
        }
    }
}

/// The plan a room uses, and where it came from. Made in one place only
/// (`CurrentPlanResolver`), so the 2D plan, the 3D view, the layout validator, the
/// assistant, the finishes, the estimate and the exports can never disagree about which
/// plan is current: all of them get `plan`.
public struct CurrentFloorPlan: Equatable, Sendable {
    /// The plan in `floorplan.json`, as scanned. Never changed by editing.
    public var scanned: FloorPlan
    /// The stored edit, when there is a usable one.
    public var edit: PlanEditDocument?
    public var notice: PlanEditNotice?

    public init(scanned: FloorPlan, edit: PlanEditDocument? = nil, notice: PlanEditNotice? = nil) {
        self.scanned = scanned
        self.edit = edit
        self.notice = notice
    }

    /// The plan everything shows and calculates with: the edited plan when there is one,
    /// else the scan.
    public var plan: FloorPlan { edit?.plan ?? scanned }

    /// What the plan editor continues from.
    public var editState: PlanEditState { edit?.state ?? PlanEditState(plan: scanned) }

    /// "Changed from scan": the current plan differs from the scan, or has a locked length.
    public var isChangedFromScan: Bool {
        guard let edit else { return false }
        return edit.plan != scanned || !edit.state.locks.isEmpty
    }

    /// `false` while a notice blocks editing.
    public var canEdit: Bool { notice?.blocksEditing != true }

    /// A copy with the editor's state as the stored edit; `nil` when the state is the
    /// scan itself without locks (then there is nothing to store).
    public func replacingEdit(with state: PlanEditState) -> CurrentFloorPlan {
        var copy = self
        if state.plan == scanned, state.locks.isEmpty {
            copy.edit = nil
        } else {
            copy.edit = PlanEditDocument(state: state, scanFingerprint: PlanFingerprint.make(of: scanned))
        }
        // An edit made now is made on the scan as it is now.
        if copy.notice == .scanChangedSinceEdit { copy.notice = nil }
        return copy
    }
}

/// THE place that decides which plan is current (docs/adr/0006). Pure.
public enum CurrentPlanResolver {
    /// - Parameters:
    ///   - scanned: the plan read from `floorplan.json`.
    ///   - edit: what reading `plan-edit.json` gave: a document, `nil` for no file, or
    ///     the error.
    public static func resolve(
        scanned: FloorPlan,
        edit: Result<PlanEditDocument?, any Error>
    ) -> CurrentFloorPlan {
        switch edit {
        case .success(.none):
            return CurrentFloorPlan(scanned: scanned)
        case .success(.some(let document)):
            let isSameScan = document.scanFingerprint == PlanFingerprint.make(of: scanned)
            return CurrentFloorPlan(
                scanned: scanned,
                edit: document,
                notice: isSameScan ? nil : .scanChangedSinceEdit
            )
        case .failure(let error):
            return CurrentFloorPlan(scanned: scanned, edit: nil, notice: notice(for: error))
        }
    }

    private static func notice(for error: any Error) -> PlanEditNotice {
        guard let editError = error as? PlanEditError else {
            return .editTemporarilyUnavailable(error.localizedDescription)
        }
        switch editError {
        case .unreadable(let reason):
            return .editUnreadable(reason)
        case .unsupportedSchemaVersion(let version):
            return .editFromNewerVersion(version)
        case .writeFailed(let reason):
            return .editTemporarilyUnavailable(reason)
        case .existingFileNotReadable:
            return .editTemporarilyUnavailable("The file is not readable.")
        }
    }
}

/// Loads the current plan of a room scan, so view models can be tested without files.
public protocol CurrentPlanLoading: Sendable {
    /// Synchronous and blocking; call it through `BlockingWork.run`.
    /// - Throws: `FloorPlanError` exactly as `FloorPlanStoring.loadFloorPlan` does (a
    ///   room needs its scanned plan). A missing, damaged or newer `plan-edit.json`
    ///   never throws: the result then carries the scan and a `notice`.
    func loadCurrentPlan(inScanFolder folder: URL) throws -> CurrentFloorPlan
}

/// `CurrentPlanLoading` on top of the two stores: reads `floorplan.json`, then
/// `plan-edit.json`, and lets `CurrentPlanResolver` decide.
///
/// `RoomDetailViewModel` does not use it: it reads the two files itself, so each read
/// gets its own performance span, and calls `CurrentPlanResolver` directly. Keep the two
/// in step: neither may decide anything the resolver does not.
public struct CurrentFloorPlanLoader: CurrentPlanLoading {
    private let floorPlanStore: any FloorPlanStoring
    private let planEditStore: any PlanEditStoring

    public init(floorPlanStore: any FloorPlanStoring, planEditStore: any PlanEditStoring) {
        self.floorPlanStore = floorPlanStore
        self.planEditStore = planEditStore
    }

    public func loadCurrentPlan(inScanFolder folder: URL) throws -> CurrentFloorPlan {
        let scanned = try floorPlanStore.loadFloorPlan(inScanFolder: folder)
        let planEditStore = self.planEditStore
        let edit: Result<PlanEditDocument?, any Error> = Result {
            try planEditStore.loadPlanEdit(inScanFolder: folder)
        }
        return CurrentPlanResolver.resolve(scanned: scanned, edit: edit)
    }
}
