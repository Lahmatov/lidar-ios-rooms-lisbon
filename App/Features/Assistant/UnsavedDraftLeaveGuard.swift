import SwiftUI
import ScanSpaceKit

/// Keeps an unsaved AI layout from being lost by leaving the screen. The draft lives only
/// in memory, so while the editor holds one the system back button (and with it the
/// swipe-back gesture) is replaced by a button that asks first: save as a new layout,
/// discard, or stay.
///
/// Phase 7: the question is a message box. The screen is left only after the box has
/// gone, so the pop never races the box's own dismissal.
struct UnsavedDraftLeaveGuard: ViewModifier {
    let editor: LayoutEditorViewModel?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingLeave = false
    /// Chosen in the box, carried out once the box is hidden.
    @State private var pendingLeave: LeaveChoice?

    private enum LeaveChoice {
        case saveAsNew
        case discard
    }

    private var hasDraft: Bool { editor?.hasUnsavedDraft == true }

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(hasDraft)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if hasDraft {
                        // Replaces the system back button only while a draft is unsaved. In
                        // that state the swipe-back gesture is off too (a hidden back button
                        // disables it); with no draft the system button and the gesture work.
                        RetroBarButton(systemImage: "chevron.left", label: "Back") {
                            confirmingLeave = true
                        }
                    }
                }
            }
            .retroMessageBox(
                "Leave without saving the AI layout?",
                isPresented: $confirmingLeave,
                kind: .warning,
                message: "The AI layout is an unsaved draft. It is lost when you leave this screen, unless you save it as a new layout.",
                actions: [
                    RetroMessageBoxAction("Save As and Leave") { pendingLeave = .saveAsNew },
                    RetroMessageBoxAction("Discard and Leave", role: .destructive) { pendingLeave = .discard },
                    RetroMessageBoxAction("Stay", role: .cancel),
                ]
            )
            .onChange(of: confirmingLeave) { _, isShowing in
                // NOTE: Runs right after the box was hidden (without animation). Verify on
                // device that the pop that follows is not refused while the cover goes away.
                guard !isShowing, let choice = pendingLeave else { return }
                pendingLeave = nil
                switch choice {
                case .saveAsNew: saveAndLeave()
                case .discard: discardAndLeave()
                }
            }
    }

    /// Never replaces a stored layout, so it needs no further confirmation. A failed save
    /// keeps the screen open; the editor's error box explains why.
    private func saveAndLeave() {
        guard let editor else { return }
        let dismiss = self.dismiss
        Task {
            if await editor.saveDraftAsNewLayout() { dismiss() }
        }
    }

    private func discardAndLeave() {
        editor?.discardDraft()
        dismiss()
    }
}
