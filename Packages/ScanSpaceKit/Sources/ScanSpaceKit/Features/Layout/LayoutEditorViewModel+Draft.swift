import Foundation

// Draft mode and whole-layout replacement, used by the AI layout assistant.
//
// - `loadDraft` shows placements without storing them; edits then stay in memory
//   (`persist` does nothing) until `saveDraft` / `saveDraftAsNewLayout` or `discardDraft`.
// - A stored layout that has placements is never replaced unless the caller passes
//   `confirmedOverwrite: true`, which only the confirmation UI does.
// - Writes go through `manage` (the serial write chain, after pending saves, with
//   `isManagingLayouts` set). The in-memory state changes only after a successful
//   write, so a failed save leaves everything as it was and shows `errorMessage`.
// - Loading, saving, applying or discarding a draft clears the undo history: undo never
//   crosses the line between stored placements and a draft.
// - A draft is autosaved to its own file while it exists and the file is removed when
//   the draft ends (`LayoutEditorViewModel+DraftRestore.swift`).
extension LayoutEditorViewModel {
    /// Placements of the stored version of the open layout: the layout the draft began
    /// from when there is a draft, else the open layout; 0 when there is none.
    public var storedPlacementCount: Int {
        if let draft = unsavedDraft { return draft.savedLayout?.placements.count ?? 0 }
        return layout?.placements.count ?? 0
    }

    /// Replacing the open layout would lose stored placements or unsaved draft edits, so
    /// the user must confirm it first.
    public var replacingNeedsConfirmation: Bool { storedPlacementCount > 0 || hasUnsavedDraft }

    /// Draft operations need a finished load and no layout operation running.
    var canChangeDraft: Bool { hasLoaded && !isManagingLayouts }

    // MARK: Applying a whole layout

    /// Replaces the placements of the open layout with `placements` and saves it, or
    /// creates `suggestedNewLayoutName` when no layout is stored. Placements of the stored
    /// layout whose item is no longer in the catalog are kept (the assistant can't see
    /// them). Clears a draft.
    /// - Returns: `false` without changing anything when the replacement needs
    ///   confirmation and `confirmedOverwrite` is `false`, or when the save failed.
    @discardableResult
    public func applyPlacements(_ placements: [FurniturePlacement], confirmedOverwrite: Bool) async -> Bool {
        guard canChangeDraft else { return false }
        guard confirmedOverwrite || !replacingNeedsConfirmation else { return false }
        guard let stored = storedLayout else {
            return await createLayout(with: placements, named: nil, status: Self.appliedStatus)
        }
        let missing = LayoutMath.resolve(stored, catalog: catalog).missing
        return await overwrite(stored, with: merged(placements, keeping: missing), status: Self.appliedStatus)
    }

    /// Creates a layout named `name` (or `suggestedNewLayoutName`) holding `placements`
    /// and opens it. The previously open stored layout is not touched; a draft is dropped.
    @discardableResult
    public func savePlacementsAsNewLayout(_ placements: [FurniturePlacement], named name: String? = nil) async -> Bool {
        guard canChangeDraft else { return false }
        return await createLayout(with: placements, named: name, status: Self.savedAsNewStatus)
    }

    // MARK: Draft

    /// Shows `placements` in the open layout (or under `suggestedNewLayoutName`) without
    /// storing them, and switches to draft mode. Placements of deleted catalog items in
    /// the stored layout are added, so saving the draft never drops them silently.
    /// Loading a draft over a draft keeps the original stored layout.
    public func loadDraft(_ placements: [FurniturePlacement]) {
        guard canChangeDraft else { return }
        let saved = storedLayout
        let missing = saved.map { LayoutMath.resolve($0, catalog: catalog).missing } ?? []
        var draftLayout = saved ?? FurnitureLayout(name: suggestedNewLayoutName)
        draftLayout.placements = merged(placements, keeping: missing)
        // A layout still being opened must not replace the draft.
        openGeneration += 1
        // A coalesced save of the stored layout lands before the draft takes over.
        flushCoalescedSave()
        endGestureWithoutCommit()
        unsavedDraft = UnsavedDraft(savedLayout: saved)
        selectedPlacementID = nil
        clearHistory()
        setLayout(draftLayout)
    }

    /// Stores the draft in the layout it began from (or a new one when none was open).
    /// - Returns: `false` without changing anything when the stored layout has placements
    ///   and `confirmedOverwrite` is `false`, or when the save failed.
    @discardableResult
    public func saveDraft(confirmedOverwrite: Bool) async -> Bool {
        guard canChangeDraft, let draft = unsavedDraft, let current = layout else { return false }
        guard confirmedOverwrite || storedPlacementCount == 0 else { return false }
        guard let saved = draft.savedLayout else {
            let name = layoutNameProblem(current.name) == nil ? current.name : nil
            return await createLayout(with: current.placements, named: name, status: Self.savedStatus)
        }
        return await overwrite(saved, with: merged(current.placements, keeping: []), status: Self.savedStatus)
    }

    /// Stores the draft as a new layout and opens it; the layout it began from is not
    /// touched.
    @discardableResult
    public func saveDraftAsNewLayout(named name: String? = nil) async -> Bool {
        guard canChangeDraft, unsavedDraft != nil, let current = layout else { return false }
        return await createLayout(with: current.placements, named: name, status: Self.savedAsNewStatus)
    }

    /// Throws the draft away and shows the stored layout again (or no layout).
    public func discardDraft() {
        guard canChangeDraft, let draft = unsavedDraft else { return }
        openGeneration += 1
        endGestureWithoutCommit()
        unsavedDraft = nil
        draftDidEnd()
        selectedPlacementID = nil
        clearHistory()
        setLayout(draft.savedLayout)
    }

    // MARK: Helpers

    nonisolated static func appliedStatus(_ name: String) -> String { "Applied to “\(name)”." }
    nonisolated static func savedStatus(_ name: String) -> String { "Saved “\(name)”." }
    nonisolated static func savedAsNewStatus(_ name: String) -> String { "Saved as “\(name)”." }

    /// The stored version of the open layout (see `storedPlacementCount`).
    private var storedLayout: FurnitureLayout? {
        if let draft = unsavedDraft { return draft.savedLayout }
        return layout
    }

    /// `placements` followed by the `kept` ones they don't already contain, each with the
    /// room that contains its centre, capped at `LayoutLimits.maxPlacements`.
    private func merged(_ placements: [FurniturePlacement], keeping kept: [FurniturePlacement]) -> [FurniturePlacement] {
        let ids = Set(placements.map(\.id))
        let all = placements + kept.filter { !ids.contains($0.id) }
        let plan = self.plan
        return all.prefix(LayoutLimits.maxPlacements).map { placement in
            var updated = placement
            updated.roomID = LayoutMath.roomID(containing: placement.position, in: plan)
            return updated
        }
    }

    /// Writes `placements` into the stored layout `stored` and opens the result.
    private func overwrite(
        _ stored: FurnitureLayout,
        with placements: [FurniturePlacement],
        status: (String) -> String
    ) async -> Bool {
        var updated = stored
        updated.placements = placements
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let toSave = updated
        let result = await manage { try layoutStore.saveLayout(toSave, inScanFolder: folder) }
        switch result {
        case .success:
            open(updated, status: status(updated.name))
            await syncFileListIfNeeded()
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Creates a layout holding `placements` (named `name`, or `suggestedNewLayoutName`),
    /// adds it to `layoutNames` and opens it.
    private func createLayout(
        with placements: [FurniturePlacement],
        named name: String?,
        status: (String) -> String
    ) async -> Bool {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newName = trimmed.isEmpty ? suggestedNewLayoutName : trimmed
        let prepared = merged(placements, keeping: [])
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let result = await manage { () throws -> FurnitureLayout in
            var created = try layoutStore.createLayout(named: newName, inScanFolder: folder)
            created.placements = prepared
            do {
                try layoutStore.saveLayout(created, inScanFolder: folder)
            } catch {
                // Don't leave an empty layout behind; if this fails too, the next load lists it.
                try? layoutStore.deleteLayout(named: created.name, inScanFolder: folder)
                throw error
            }
            return created
        }
        switch result {
        case .success(let created):
            layoutNames = Self.sortedNames(layoutNames.filter { !Self.same($0, created.name) } + [created.name])
            open(created, status: status(created.name))
            await syncFileListIfNeeded()
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Opens a layout that was just stored and leaves draft mode.
    private func open(_ stored: FurnitureLayout, status: String) {
        openGeneration += 1
        endGestureWithoutCommit()
        let hadDraft = unsavedDraft != nil
        unsavedDraft = nil
        if hadDraft { draftDidEnd() }
        selectedPlacementID = nil
        clearHistory()
        setLayout(stored)
        statusMessage = status
    }
}
