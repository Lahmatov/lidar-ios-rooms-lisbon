import Foundation

// The user's decision about a previewed proposal: Accept (replace the open layout), Save
// as new, Reject or Tweak manually (open it as an unsaved editor draft). Replacing stored
// placements or throwing away a draft always goes through `confirmation` first; only
// `confirm()` passes `confirmedOverwrite: true` to the editor.
extension LayoutAssistantViewModel {
    static let rejectedText = "Proposal discarded. Nothing was changed."
    static let draftOpenedText = "The proposal is open in the editor. It is not saved yet: save or discard it there."
    static let applyFailedText = "The layout couldn't be saved. Please try again."

    /// Decisions wait for a running request or editor call.
    var canDecide: Bool { !isWorking && !isApplying }

    /// Replaces the open layout with the proposal, after a confirmation when that would
    /// lose stored placements or unsaved draft edits.
    public func accept() async {
        guard canDecide, let preview else { return }
        guard editor.replacingNeedsConfirmation else {
            await apply(preview, confirmedOverwrite: false)
            return
        }
        let count = editor.storedPlacementCount
        if count > 0 {
            confirmation = .replaceLayout(name: storedLayoutName, placementCount: count)
        } else {
            confirmation = .discardUnsavedChanges(name: openLayoutName)
        }
        pendingDecision = .accept
    }

    /// Carries out the decision `confirmation` asked about.
    public func confirm() async {
        guard confirmation != nil, let decision = pendingDecision else { return }
        confirmation = nil
        pendingDecision = nil
        guard canDecide, let preview else { return }
        switch decision {
        case .accept:
            await apply(preview, confirmedOverwrite: true)
        case .tweak:
            openAsDraft(preview)
        }
    }

    public func cancelConfirmation() {
        confirmation = nil
        pendingDecision = nil
    }

    /// Stores the proposal as a new layout (named `name`, or `suggestedNewLayoutName`)
    /// and opens it. The open layout's file is not touched.
    @discardableResult
    public func acceptAsNewLayout(named name: String? = nil) async -> Bool {
        guard canDecide, let preview else { return false }
        cancelConfirmation()
        isApplying = true
        let isSaved = await editor.savePlacementsAsNewLayout(preview.proposal.placements, named: name)
        isApplying = false
        finishDecision(isSaved, for: preview)
        return isSaved
    }

    /// Drops the proposal; nothing is stored.
    public func reject() {
        guard canDecide, preview != nil else { return }
        cancelConfirmation()
        markPreviewRejected()
        preview = nil
        appendNotice(Self.rejectedText)
    }

    /// Opens the proposal in the editor as an unsaved draft, after a confirmation when
    /// the editor already holds one.
    public func tweakManually() async {
        guard canDecide, let preview else { return }
        guard !editor.hasUnsavedDraft else {
            confirmation = .discardUnsavedChanges(name: openLayoutName)
            pendingDecision = .tweak
            return
        }
        openAsDraft(preview)
    }

    // MARK: Helpers

    private var openLayoutName: String { editor.layout?.name ?? editor.suggestedNewLayoutName }

    private var storedLayoutName: String {
        if let draft = editor.unsavedDraft, let saved = draft.savedLayout { return saved.name }
        return openLayoutName
    }

    private func apply(_ preview: LayoutAssistantPreview, confirmedOverwrite: Bool) async {
        isApplying = true
        let isApplied = await editor.applyPlacements(preview.proposal.placements, confirmedOverwrite: confirmedOverwrite)
        isApplying = false
        finishDecision(isApplied, for: preview)
    }

    private func openAsDraft(_ preview: LayoutAssistantPreview) {
        editor.loadDraft(preview.proposal.placements)
        guard editor.hasUnsavedDraft else {
            append(LayoutAssistantMessage(
                role: .assistant, kind: .failure(pointsToSettings: false), text: Self.applyFailedText
            ))
            return
        }
        if self.preview == preview { self.preview = nil }
        appendNotice(Self.draftOpenedText)
    }

    /// After an editor call: success clears the preview and confirms; failure keeps the
    /// preview and shows the editor's error.
    private func finishDecision(_ isSuccess: Bool, for preview: LayoutAssistantPreview) {
        if isSuccess {
            if self.preview == preview { self.preview = nil }
            appendNotice(editor.statusMessage ?? "Saved.")
        } else {
            append(LayoutAssistantMessage(
                role: .assistant,
                kind: .failure(pointsToSettings: false),
                text: editor.errorMessage ?? Self.applyFailedText
            ))
        }
    }
}
