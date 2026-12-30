import Foundation

// Writing `plan-edit.json` (docs/adr/0006), and taking over a plan that was read again.
//
// Saves are debounced and run one after the other. An automatic save never replaces a
// file this app version cannot read; only `setUnreadableEditAside`, after the user
// confirmed it, may move one away.
extension PlanEditorViewModel {
    func scheduleSave() {
        debouncer.schedule { self.enqueueSave() }
    }

    /// Writes pending edits now (app in the background, screen closed). Also tries a
    /// failed save again.
    public func flush() {
        if debouncer.hasPending {
            debouncer.flush()
        } else if hasUnsavedChanges {
            enqueueSave()
        }
    }

    /// Suspends until every started write has finished (tests).
    public func waitForPendingWrites() async {
        while let chain = writeChain {
            await chain.value
            if chain == writeChain {
                writeChain = nil
                return
            }
        }
    }

    private var scanFolder: URL { store.folderURL(id: scan.id, kind: scan.kind) }

    private func enqueueSave() {
        guard canEdit, hasUnsavedChanges else { return }
        enqueueWrite { await self.save() }
    }

    private func enqueueWrite(_ operation: @escaping @MainActor () async -> Void) {
        let previous = writeChain
        writeChain = Task {
            await previous?.value
            await operation()
        }
    }

    /// Writes the newest edit, or removes the file when the plan is the scan again.
    private func save() async {
        guard canEdit, hasUnsavedChanges else { return }
        let document = current.edit
        let writtenRevision = revision
        let planEditStore = self.planEditStore
        let folder = scanFolder
        do {
            // Never `.replacingUnreadable`: only the confirmed set-aside may replace a file.
            try await runFileWork {
                if let document {
                    try planEditStore.savePlanEdit(document, inScanFolder: folder, overwrite: .onlyReadable)
                } else {
                    try planEditStore.removePlanEdit(inScanFolder: folder, overwrite: .onlyReadable)
                }
            }
        } catch {
            saveError = Self.message(for: error)
            return
        }
        savedRevision = writtenRevision
        if saveError != nil { saveError = nil }
        let isListed = scan.files.contains(RoomScanLayout.planEditFileName)
        if isListed != (document != nil) { await syncFileList() }
    }

    /// Runs the file work off the main actor and measures it.
    private func runFileWork(_ work: @escaping @Sendable () throws -> Void) async throws {
        let performance = self.performance
        try await BlockingWork.run {
            try performance.measure(.planEditSave) { try work() }
        }
    }

    /// Updates `meta.files` after the file appeared or was removed. A failure is not
    /// shown: the next save tries again.
    private func syncFileList() async {
        let store = self.store
        let id = scan.id
        let kind = scan.kind
        let meta = try? await BlockingWork.run { try store.syncFileList(id: id, kind: kind, thumbnailFile: nil) }
        guard let meta, meta.id == scan.id else { return }
        scan = meta
        onScanChanged(meta)
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    // MARK: Setting an unreadable file aside

    /// Moves the unreadable file to its backup name and starts again from the scan.
    func setUnreadableEditAside() {
        enqueueWrite { await self.performSetAside() }
    }

    private func performSetAside() async {
        guard case .blocked(let notice) = phase, notice.canSetAside else { return }
        let planEditStore = self.planEditStore
        let folder = scanFolder
        do {
            try await runFileWork {
                try planEditStore.removePlanEdit(inScanFolder: folder, overwrite: .replacingUnreadable)
            }
        } catch {
            saveError = Self.message(for: error)
            return
        }
        saveError = nil
        adopt(CurrentFloorPlan(scanned: current.scanned))
        statusMessage = "The file is set aside. You can edit the plan now."
        onPlanCommitted(current)
        await syncFileList()
    }

    // MARK: Reloading

    /// The room screen re-read the plan from disk. Unsaved edits win over what was read.
    public func currentDidReload(_ current: CurrentFloorPlan) {
        guard gesture == nil, !hasUnsavedChanges, current != self.current else { return }
        adopt(current)
    }

    /// Starts again from a plan that is on disk. The undo steps belong to the old one.
    private func adopt(_ loaded: CurrentFloorPlan) {
        clearWallDraft()
        history.clear()
        pendingConfirmation = nil
        errorMessage = nil
        current = loaded
        state = loaded.editState
        phase = Self.phase(for: loaded.notice)
        if !canEdit {
            isEditing = false
            tool = .select
            setSelection(nil)
        }
        refreshDerived()
    }
}
