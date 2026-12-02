import SwiftUI
import ScanSpaceKit

/// Keeps an unsaved AI layout from being lost by leaving the screen. The draft lives only
/// in memory, so while the editor holds one the system back button (and with it the
/// swipe-back gesture) is replaced by a button that asks first: save as a new layout,
/// discard, or stay.
struct UnsavedDraftLeaveGuard: ViewModifier {
    let editor: LayoutEditorViewModel?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingLeave = false

    private var hasDraft: Bool { editor?.hasUnsavedDraft == true }

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(hasDraft)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if hasDraft {
                        Button {
                            confirmingLeave = true
                        } label: {
                            Label("Back", systemImage: "chevron.backward")
                        }
                    }
                }
            }
            .confirmationDialog(
                "Leave without saving the AI layout?",
                isPresented: $confirmingLeave,
                titleVisibility: .visible
            ) {
                Button("Save as new layout and leave") { saveAndLeave() }
                Button("Discard and leave", role: .destructive) { discardAndLeave() }
                Button("Stay", role: .cancel) {}
            } message: {
                Text("The AI layout is an unsaved draft. It is lost when you leave this screen.")
            }
    }

    /// Never replaces a stored layout, so it needs no further confirmation. A failed save
    /// keeps the screen open; the editor's error alert explains why.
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
