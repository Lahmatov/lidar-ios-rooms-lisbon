import Foundation

// Undo, redo, reset to the scan, and the questions asked before something is lost.
//
// A step is a whole `PlanEditState` (plan and locks). Undo and redo do not replay finish
// changes: finishes are only ever added by an edit (docs/adr/0006), so a room that comes
// back finds its own again.
extension PlanEditorViewModel {
    public func undo() {
        applyHistoryStep(status: "Undone.") { history, current in history.undo(current: current) }
    }

    public func redo() {
        applyHistoryStep(status: "Redone.") { history, current in history.redo(current: current) }
    }

    private func applyHistoryStep(
        status: String,
        _ step: (inout LayoutHistory<PlanEditState>, PlanEditState) -> PlanEditState?
    ) {
        guard acceptsEdits else { return }
        let span = performance.begin(.planEditCommit)
        let before = state
        guard let restored = step(&history, before) else { return }
        commit(restored, status: status, recordsUndoStep: false, span: span)
    }

    // MARK: Questions

    /// Asks before resetting (`pendingConfirmation = .resetToScan`).
    public func requestReset() {
        guard acceptsEdits else { return }
        // Without a stored edit the plan is the scan already.
        guard current.edit != nil else {
            statusMessage = "The plan is the same as the scan."
            return
        }
        pendingConfirmation = .resetToScan
    }

    /// Asks before setting an unreadable edit file aside.
    public func requestSetAside() {
        guard case .blocked(let notice) = phase, notice.canSetAside else { return }
        pendingConfirmation = .setAsideUnreadableEdit
    }

    /// Goes ahead with `pendingConfirmation`.
    public func confirmPending() {
        guard let confirmation = pendingConfirmation else { return }
        pendingConfirmation = nil
        switch confirmation {
        case .deleteOuterWall(let wallID, _):
            deleteWall(wallID, confirmsOuterWall: true)
        case .resetToScan:
            resetToScan()
        case .setAsideUnreadableEdit:
            setUnreadableEditAside()
        }
    }

    public func cancelPending() {
        pendingConfirmation = nil
    }

    /// Undoable like any edit. The save that follows removes the edit file.
    private func resetToScan() {
        guard acceptsEdits else { return }
        let span = performance.begin(.planEditCommit)
        commit(PlanEditState(plan: current.scanned), status: "The plan is reset to the scan.", span: span)
    }
}
