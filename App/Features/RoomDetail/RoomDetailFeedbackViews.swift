import SwiftUI
import ScanSpaceKit

/// VoiceOver announcements of the editor's status messages and the editor's error box.
/// The only views that read `statusMessage` and `errorMessage`.
struct RoomEditorFeedback: View {
    let editor: LayoutEditorViewModel
    /// While a sheet is open the box waits (its presenter is under the sheet).
    let isErrorSuppressed: Bool

    var body: some View {
        let editor = self.editor
        let isErrorSuppressed = self.isErrorSuppressed
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: editor.statusMessage) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
            .retroMessageBox(
                "Layout",
                isPresented: Binding(
                    get: { editor.errorMessage != nil && !isErrorSuppressed },
                    set: { if !$0 { editor.dismissError() } }
                ),
                kind: .error,
                message: editor.errorMessage,
                actions: [RetroMessageBoxAction("OK", role: .defaultAction) { editor.dismissError() }]
            )
    }
}

/// "Restore unsaved AI proposal?": asked once after `load()` found a draft that was
/// autosaved before the app was closed. The only view that reads `pendingDraftRestore`.
/// Waits while a sheet or the editor's error box is up. Restore and Discard both answer
/// the question; the result is announced to VoiceOver.
struct RoomDraftRestorePrompt: View {
    let editor: LayoutEditorViewModel
    /// A sheet is open (the box would be presented under it).
    let isSuppressed: Bool

    @State private var isShowing = false
    /// The count shown in the message, kept while the box goes away (the editor clears
    /// its draft as soon as the user answers).
    @State private var itemCount = 0

    var body: some View {
        let pending = editor.pendingDraftRestore
        let canShow = pending != nil && !isSuppressed && editor.errorMessage == nil
        let count = pending?.layout.placements.count ?? 0
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: canShow, initial: true) { _, show in
                if show { itemCount = count }
                if show != isShowing {
                    retroPerformInstantly { isShowing = show }
                }
            }
            .retroMessageBox(
                RoomDetailText.restoreDraftTitle,
                isPresented: $isShowing,
                kind: .question,
                message: RoomDetailText.restoreDraftMessage(itemCount: itemCount),
                actions: [
                    RetroMessageBoxAction(RoomDetailText.restoreDraftRestoreTitle, role: .defaultAction) { restore() },
                    RetroMessageBoxAction(RoomDetailText.restoreDraftDiscardTitle) { discard() },
                ]
            )
    }

    private func restore() {
        let editor = self.editor
        let count = itemCount
        Task { @MainActor in
            let restored = await editor.restorePendingDraft()
            let text = RoomDetailText.restoreDraftAnnouncement(restored: restored, itemCount: count)
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private func discard() {
        let editor = self.editor
        Task { @MainActor in await editor.discardPendingDraft() }
    }
}
