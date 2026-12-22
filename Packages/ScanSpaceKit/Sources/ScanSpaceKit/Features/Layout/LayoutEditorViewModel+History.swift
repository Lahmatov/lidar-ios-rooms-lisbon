import Foundation

// Undo and redo bookkeeping of the layout editor (ADR 0002, decision 4). The commands
// (`undo()`, `redo()`) are in `+Editing.swift`.
//
// - Every finished edit calls `recordUndoStep(before:)` with the layout before it.
// - Opening another layout, loading or discarding a draft, and closing the layout call
//   `clearHistory()`.
// - `canUndo` / `canRedo` are written only when they change, so observers are not woken
//   for nothing.
extension LayoutEditorViewModel {
    /// Records the layout before a finished edit (and clears redo).
    func recordUndoStep(before layout: FurnitureLayout) {
        history.record(layout)
        refreshHistoryFlags()
    }

    /// Forgets every undo and redo step.
    func clearHistory() {
        history.clear()
        refreshHistoryFlags()
    }

    /// Replaces the open layout's placements with those of the snapshot `step` returns
    /// and saves (in draft mode the result stays in memory). The open layout keeps its
    /// name, so an undo after a rename never writes the old file again.
    func applyHistoryStep(_ step: (inout LayoutHistory<FurnitureLayout>, FurnitureLayout) -> FurnitureLayout?) {
        guard canEdit, gesture == nil, let current = layout, let snapshot = step(&history, current) else { return }
        var restored = current
        restored.placements = snapshot.placements
        setLayout(restored)
        persist(restored)
        refreshHistoryFlags()
    }

    func refreshHistoryFlags() {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
    }
}
