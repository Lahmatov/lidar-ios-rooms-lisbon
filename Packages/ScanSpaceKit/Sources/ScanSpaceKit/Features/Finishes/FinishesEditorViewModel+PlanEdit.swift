import Foundation

extension FinishesEditorViewModel {
    /// Moves the finishes along with rooms that a plan edit split or merged, and
    /// schedules the save. Records no undo step: the change belongs to the plan's
    /// history.
    ///
    /// While the finishes are not read yet (or could not be read just now), the changes
    /// are kept and applied as soon as `load()` succeeds. A file this app version cannot
    /// read is never changed.
    public func applyPlanEdit(_ changes: [PlanEditFinishChange]) {
        guard !changes.isEmpty else { return }
        switch phase {
        case .ready:
            break
        case .loading, .failed:
            pendingPlanEdits.append(contentsOf: changes)
            return
        case .blocked:
            return
        }
        // The older snapshots follow too, so a finishes undo cannot take the finishes of
        // a new room away again.
        history = Self.rebased(history, current: document, changes: changes)
        let edited = document.applying(changes)
        guard edited != document else { return }
        coalescingKey = nil
        apply(edited)
    }

    /// Applies the plan edits that came before the finishes were read, once.
    func applyPendingPlanEdits() {
        guard canEdit, !pendingPlanEdits.isEmpty else { return }
        let pending = pendingPlanEdits
        pendingPlanEdits = []
        applyPlanEdit(pending)
    }

    /// The same undo and redo steps with `changes` applied to every snapshot.
    private static func rebased(
        _ history: LayoutHistory<FinishesDocument>,
        current: FinishesDocument,
        changes: [PlanEditFinishChange]
    ) -> LayoutHistory<FinishesDocument> {
        // Oldest to newest: undo steps, the current document, redo steps.
        let timeline = (history.undoStack + [current] + history.redoStack.reversed())
            .map { $0.applying(changes) }
        var rebased = LayoutHistory<FinishesDocument>(limit: history.limit)
        for snapshot in timeline.dropLast() {
            rebased.record(snapshot)
        }
        var newest = timeline.last ?? current
        for _ in history.redoStack {
            newest = rebased.undo(current: newest) ?? newest
        }
        return rebased
    }
}
