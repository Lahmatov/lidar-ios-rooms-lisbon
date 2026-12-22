import Foundation

// Autosave and restore of an unsaved draft (Phase 7.1).
//
// - While a draft exists, every change of the open layout (`setLayout`) starts a window
//   of `draftAutosaveWindow`; when it ends, the newest draft is written once to
//   `FurnitureServices.draftStore` (one hidden file per room scan). `flushDraftAutosave()`
//   and `waitForPendingWrites()` write a pending one at once.
// - The file holds placements, the base layout's name and a date
//   (`StoredLayoutDraft`). Never the API key, the chat or a request body.
// - When the draft ends (saved, saved as a new layout, applied or discarded) the file is
//   deleted. Writes and the delete go through the serial write chain, so a delete never
//   overtakes an earlier autosave.
// - `load()` looks for a stored draft once per editor and publishes it as
//   `pendingDraftRestore`; the screen asks and answers with `restorePendingDraft()` or
//   `discardPendingDraft()`.
// - A failed autosave is not shown: it is a safety net, the draft is still in memory and
//   the next edit tries again.
// - A stored draft that was read and is not a draft (damaged, `LayoutError.unreadable`)
//   is removed. One written by a newer app version, or one that could not be read just
//   now, is neither offered nor removed: it may hold the user's work, and the app version
//   that wrote it (or a later launch) can still read it. The next autosaved draft of this
//   room replaces it.
// - `flushDraftAutosave()` only enqueues the write. When the app goes to the background
//   the write normally finishes within milliseconds; if the process is killed before it
//   does, the edits of the last window (`draftAutosaveWindow`) are lost and the file
//   holds the autosave before them. Writes are atomic, so the file is never half-written.
// - With `DisabledLayoutDraftStore` (the default of `FurnitureServices`) nothing here
//   runs.
extension LayoutEditorViewModel {
    /// `false` when drafts live only in memory (`DisabledLayoutDraftStore`).
    var isDraftAutosaveEnabled: Bool { !(furniture.draftStore is DisabledLayoutDraftStore) }

    // MARK: Restore

    /// Looks for a draft stored before the app was closed and publishes it as
    /// `pendingDraftRestore`. Runs once per editor (`load()` calls it); does nothing while
    /// a draft is open. A stored draft without placements, or a damaged one, is removed
    /// instead of offered; one from a newer app version, or one that could not be read
    /// just now, is kept and not offered.
    public func checkForStoredDraft() async {
        guard isDraftAutosaveEnabled, !hasCheckedStoredDraft, unsavedDraft == nil else { return }
        hasCheckedStoredDraft = true
        let draftStore = furniture.draftStore
        let folder = scanFolder
        let result = await Self.run { try draftStore.loadDraft(inScanFolder: folder) }
        // A draft loaded meanwhile is newer than the stored one and replaces its file.
        guard unsavedDraft == nil else { return }
        switch result {
        case .success(let found):
            guard let found else { return }
            if found.layout.placements.isEmpty {
                enqueueDraftDeletion()
            } else {
                pendingDraftRestore = found
            }
        case .failure(let error):
            // Only a file that was read and is not a draft is removed. Deleting on every
            // failure would throw away a draft a newer app version wrote, or one a
            // passing read error hid.
            if let layoutError = error as? LayoutError, case .unreadable = layoutError {
                enqueueDraftDeletion()
            }
        }
    }

    /// Shows the stored draft again, as a draft: over the layout it began from when that
    /// still exists, else over the open layout (or as a new one when the room has none).
    /// When the base layout cannot be read, the draft opens as a new layout, so saving it
    /// never replaces another one.
    /// Nothing is written to a layout file; the user saves or discards it as usual.
    /// - Returns: `false` when there was nothing to restore or the editor is busy.
    @discardableResult
    public func restorePendingDraft() async -> Bool {
        guard let stored = pendingDraftRestore, canChangeDraft, unsavedDraft == nil else { return false }
        pendingDraftRestore = nil
        if let base = stored.baseLayoutName, Self.contains(layoutNames, base) {
            let isOpen = layout.map { Self.same($0.name, base) } ?? false
            if !isOpen {
                await waitForPendingWrites()
                await openLayout(named: base)
            }
        }
        guard canChangeDraft, unsavedDraft == nil else { return false }
        if let base = stored.baseLayoutName, Self.contains(layoutNames, base),
           let open = layout, !Self.same(open.name, base) {
            // The base layout failed to open and another one still is.
            setLayout(nil)
        }
        loadDraft(stored.layout.placements)
        return unsavedDraft != nil
    }

    /// Forgets the stored draft and removes its file.
    public func discardPendingDraft() async {
        guard pendingDraftRestore != nil else { return }
        pendingDraftRestore = nil
        await enqueueDraftDeletion().value
    }

    // MARK: Autosave

    /// Starts an autosave window for the open draft (or writes at once with a zero
    /// window). Called by `setLayout`; does nothing outside draft mode.
    func scheduleDraftAutosave() {
        guard isDraftAutosaveEnabled, unsavedDraft != nil, layout != nil else { return }
        // A new draft replaces a stored one that was not answered yet.
        if pendingDraftRestore != nil { pendingDraftRestore = nil }
        guard draftAutosaveWindow > .zero else {
            writeDraftAutosave()
            return
        }
        // A running window writes the newest draft when it ends.
        guard draftAutosaveTimer == nil else { return }
        draftAutosaveToken += 1
        let token = draftAutosaveToken
        let window = draftAutosaveWindow
        draftAutosaveTimer = Task { [weak self] in
            _ = try? await Task.sleep(for: window)
            self?.draftAutosaveWindowEnded(token: token)
        }
    }

    /// Writes a pending draft autosave now (e.g. when the app goes to the background).
    public func flushDraftAutosave() {
        guard draftAutosaveTimer != nil else { return }
        cancelDraftAutosaveWindow()
        writeDraftAutosave()
    }

    /// The draft was saved, applied or discarded: no pending autosave, no file.
    func draftDidEnd() {
        cancelDraftAutosaveWindow()
        guard isDraftAutosaveEnabled else { return }
        enqueueDraftDeletion()
    }

    private func draftAutosaveWindowEnded(token: Int) {
        guard token == draftAutosaveToken else { return }
        draftAutosaveTimer = nil
        writeDraftAutosave()
    }

    private func cancelDraftAutosaveWindow() {
        draftAutosaveToken += 1
        draftAutosaveTimer?.cancel()
        draftAutosaveTimer = nil
    }

    /// Enqueues the write of the open draft. Only placements, names and a date leave the
    /// editor here.
    private func writeDraftAutosave() {
        guard let draft = unsavedDraft, let current = layout else { return }
        let stored = StoredLayoutDraft(baseLayoutName: draft.savedLayout?.name, layout: current)
        let draftStore = furniture.draftStore
        let folder = scanFolder
        enqueueWrite {
            // Best effort (see the notes at the top of this file).
            _ = await LayoutEditorViewModel.run { try draftStore.saveDraft(stored, inScanFolder: folder) }
        }
    }

    /// Enqueues the removal of the draft file after every earlier write.
    @discardableResult
    private func enqueueDraftDeletion() -> Task<Void, Never> {
        let draftStore = furniture.draftStore
        let folder = scanFolder
        return enqueueWrite {
            // Best effort: a file that could not be removed is offered again next time.
            _ = await LayoutEditorViewModel.run { try draftStore.deleteDraft(inScanFolder: folder) }
        }
    }
}
