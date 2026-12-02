import Foundation

// Layout management: create, open, rename, duplicate and delete the named layouts of a
// room scan. Every operation runs in the serial write chain (after pending saves,
// including a pending coalesced one), sets `isManagingLayouts` while it runs and reports
// `LayoutError` texts in `errorMessage`. Opening another layout clears the undo history;
// a rename keeps it (undo restores placements, never the old name).
extension LayoutEditorViewModel {
    /// Base of generated names: "Layout 1", "Layout 2", …
    public static let layoutNamePrefix = "Layout"
    /// Appended to a duplicated layout's name: "Plan A copy", "Plan A copy 2", …
    public static let duplicateNameSuffix = "copy"

    /// Layout operations need a finished load, no other operation running and no
    /// unsaved draft (save or discard it first).
    public var canManageLayouts: Bool { hasLoaded && !isManagingLayouts && unsavedDraft == nil }

    // MARK: Names

    /// `LayoutLimits.defaultLayoutName` when free, else the next free "Layout N".
    public var suggestedNewLayoutName: String {
        Self.nextLayoutName(existing: layoutNames)
    }

    /// "<name> copy", or "<name> copy N" when taken; never longer than the name limit.
    public func suggestedDuplicateName(for name: String) -> String {
        Self.duplicateName(for: name, existing: layoutNames)
    }

    /// Why `name` can't be used for a new layout (or as the new name of `renaming`);
    /// `nil` when it can. The stores check again; this is for the sheet's inline hint.
    public func layoutNameProblem(_ name: String, renaming current: String? = nil) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return LayoutError.invalidName.errorDescription }
        if trimmed.count > LayoutLimits.maxNameLength {
            return LayoutError.nameTooLong(maxLength: LayoutLimits.maxNameLength).errorDescription
        }
        let taken = layoutNames.contains { existing in
            if let current, Self.same(existing, current) { return false }
            return Self.same(existing, trimmed)
        }
        return taken ? LayoutError.nameTaken(trimmed).errorDescription : nil
    }

    static func nextLayoutName(existing: [String]) -> String {
        let limit = Swift.max(LayoutLimits.maxLayoutsPerScan, existing.count) + 1
        for number in 1...limit {
            let candidate = number == 1 ? LayoutLimits.defaultLayoutName : "\(layoutNamePrefix) \(number)"
            if !contains(existing, candidate) { return candidate }
        }
        return "\(layoutNamePrefix) \(limit + 1)"
    }

    static func duplicateName(for name: String, existing: [String]) -> String {
        let base = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = Swift.max(LayoutLimits.maxLayoutsPerScan, existing.count) + 1
        for number in 1...limit {
            let suffix = number == 1 ? " \(duplicateNameSuffix)" : " \(duplicateNameSuffix) \(number)"
            let room = Swift.max(0, LayoutLimits.maxNameLength - suffix.count)
            let candidate = String(base.prefix(room)).trimmingCharacters(in: .whitespaces) + suffix
            if !contains(existing, candidate) { return candidate.trimmingCharacters(in: .whitespaces) }
        }
        return nextLayoutName(existing: existing)
    }

    static func sortedNames(_ names: [String]) -> [String] {
        names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: Operations

    /// Creates an empty layout (named `name`, or `suggestedNewLayoutName`) and opens it.
    @discardableResult
    public func createLayout(named name: String? = nil) async -> Bool {
        guard canManageLayouts else { return false }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newName = trimmed.isEmpty ? suggestedNewLayoutName : trimmed
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let result = await manage { try layoutStore.createLayout(named: newName, inScanFolder: folder) }
        switch result {
        case .success(let created):
            layoutNames = Self.sortedNames(layoutNames.filter { !Self.same($0, created.name) } + [created.name])
            openGeneration += 1
            selectedPlacementID = nil
            clearHistory()
            setLayout(created)
            await syncFileListIfNeeded()
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Opens another layout of the scan.
    @discardableResult
    public func selectLayout(named name: String) async -> Bool {
        guard canManageLayouts else { return false }
        if let current = layout, Self.same(current.name, name) { return true }
        // The current layout's last save must land before switching, so going back reads it.
        await waitForPendingWrites()
        await openLayout(named: name)
        guard let opened = layout else { return false }
        return Self.same(opened.name, name)
    }

    /// Renames the open layout. Renaming to a different letter case is allowed.
    @discardableResult
    public func renameCurrentLayout(to newName: String) async -> Bool {
        guard canManageLayouts, let current = layout else { return false }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != current.name else { return true }
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let oldName = current.name
        let result = await manage { try layoutStore.renameLayout(named: oldName, to: trimmed, inScanFolder: folder) }
        switch result {
        case .success(let renamed):
            layoutNames = Self.sortedNames(layoutNames.filter { !Self.same($0, oldName) } + [renamed.name])
            if var open = layout, Self.same(open.name, oldName) {
                // Keep the in-memory placements (they may hold an edit whose save failed).
                open.name = renamed.name
                setLayout(open)
            }
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Copies the open layout (placements get new ids) and opens the copy.
    @discardableResult
    public func duplicateCurrentLayout(as name: String? = nil) async -> Bool {
        guard canManageLayouts, let current = layout else { return false }
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newName = trimmed.isEmpty ? suggestedDuplicateName(for: current.name) : trimmed
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let sourceName = current.name
        let result = await manage {
            try layoutStore.duplicateLayout(named: sourceName, as: newName, inScanFolder: folder)
        }
        switch result {
        case .success(let copy):
            layoutNames = Self.sortedNames(layoutNames.filter { !Self.same($0, copy.name) } + [copy.name])
            openGeneration += 1
            selectedPlacementID = nil
            clearHistory()
            setLayout(copy)
            statusMessage = "Duplicated as “\(copy.name)”."
            await syncFileListIfNeeded()
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Deletes the open layout and opens the first remaining one, if any.
    @discardableResult
    public func deleteCurrentLayout() async -> Bool {
        guard canManageLayouts, let current = layout else { return false }
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let name = current.name
        let result = await manage { try layoutStore.deleteLayout(named: name, inScanFolder: folder) }
        switch result {
        case .success:
            layoutNames.removeAll { Self.same($0, name) }
            openGeneration += 1
            setLayout(nil)
            if let first = layoutNames.first {
                await openLayout(named: first)
            }
            return true
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            return false
        }
    }

    /// Runs a store operation in the write chain with `isManagingLayouts` set.
    func manage<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, any Error> {
        isManagingLayouts = true
        defer { isManagingLayouts = false }
        return await enqueueWrite { await LayoutEditorViewModel.run(work) }.value
    }
}
