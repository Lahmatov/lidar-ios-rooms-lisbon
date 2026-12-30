import Foundation

// The one way an edit gets into `state`, and what follows from it.
//
// Order of a commit: undo step, `state` and `current`, derived values, then the callbacks
// (finish changes before the plan, so a new room has its finishes when the surfaces are
// measured again), then the save is scheduled.
extension PlanEditorViewModel {
    /// Applies the operation to the committed state and commits the result.
    ///
    /// - Parameters:
    ///   - selection: what to select afterwards, with the tool going back to Select; `nil`
    ///     keeps both.
    ///   - status: the finished edit in words.
    /// - Returns: `false` when the edit was refused; `errorMessage` (or
    ///   `pendingConfirmation`) says why, and nothing else changed.
    @discardableResult
    func perform(
        _ operation: PlanEditOperation,
        selecting selection: PlanEditSelection? = nil,
        status: (PlanEditOutcome) -> String
    ) -> Bool {
        guard acceptsEdits else { return false }
        let span = performance.begin(.planEditCommit)
        switch engine.apply(operation, to: state) {
        case .failure(let failure):
            show(failure)
            return false
        case .success(let outcome):
            guard outcome.state != state else {
                // Typing the value that is already there is not an edit.
                errorMessage = nil
                return true
            }
            commit(
                outcome.state,
                finishChanges: outcome.finishChanges,
                selecting: selection,
                status: status(outcome),
                span: span
            )
            return true
        }
    }

    /// Makes `edited` the committed state.
    /// - Parameter recordsUndoStep: `false` for undo and redo, which move along the history.
    func commit(
        _ edited: PlanEditState,
        finishChanges: [PlanEditFinishChange] = [],
        selecting newSelection: PlanEditSelection? = nil,
        status: String,
        recordsUndoStep: Bool = true,
        span: PerformanceSpanToken
    ) {
        if recordsUndoStep, edited != state { history.record(state) }
        clearWallDraft()
        let committed = current.replacingEdit(with: edited)
        state = edited
        current = committed
        // Before the callbacks: a reload they cause must see that there are unsaved edits.
        revision += 1
        if let newSelection {
            if tool != .select { tool = .select }
            setSelection(newSelection)
        }
        refreshDerived()
        errorMessage = nil
        statusMessage = status
        performance.end(span)

        if !finishChanges.isEmpty { onFinishChanges(finishChanges) }
        onPlanCommitted(committed)
        scheduleSave()
    }

    /// Says why an edit was refused. An outer wall is not refused, but asked about.
    func show(_ failure: PlanEditFailure) {
        if case .outerWallNeedsConfirmation(let wallID, let wallName) = failure {
            errorMessage = nil
            pendingConfirmation = .deleteOuterWall(wallID: wallID, wallName: wallName)
        } else {
            errorMessage = failure.message
        }
    }

    // MARK: Derived values

    /// Everything that follows from `state` and `current`.
    func refreshDerived() {
        if let selection, !PlanEditRows.contains(selection, in: state.plan) { self.selection = nil }
        let changed = PlanChangeSet.make(scanned: current.scanned, edited: state.plan)
        if changes != changed { changes = changed }
        let isChanged = current.isChangedFromScan
        if isChangedFromScan != isChanged { isChangedFromScan = isChanged }
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
        refreshTexts()
    }

    /// The values that also depend on the length unit.
    func refreshTexts() {
        let newElements = PlanEditRows.elements(of: state, style: style)
        if elements != newElements { elements = newElements }
        let newDimensions = PlanEditRows.dimensions(of: state, style: style)
        if dimensions != newDimensions { dimensions = newDimensions }
        refreshProperties()
    }

    func refreshProperties() {
        var updated: PlanEditProperties?
        if let selection {
            updated = PlanEditRows.properties(of: selection, in: state, movingEnd: movingEnd, style: style)
        }
        if properties != updated { properties = updated }
    }
}
