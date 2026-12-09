import SwiftUI

/// The "Save as new layout" dialog of the draft banner and the proposal preview: a
/// `RetroWindow` with a message, a name field and Save / Cancel. Shown with
/// `retroDialog(isPresented:)` in place of an alert with a text field.
struct LayoutNameEntryWindow: View {
    let title: String
    let message: String
    @Binding var name: String
    let onSave: () -> Void
    /// Hides the dialog; called after Save, Cancel and the close button.
    let onDismiss: () -> Void

    @FocusState private var isNameFocused: Bool

    var body: some View {
        RetroWindow(title, onClose: onDismiss) {
            VStack(alignment: .leading, spacing: 12) {
                Text(message)
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Name", text: $name)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .focused($isNameFocused)
                    .onSubmit(save)
                    .retroTextField()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: RetroMetrics.spacing) {
                        Spacer(minLength: 0)
                        buttons(fillsWidth: false)
                    }
                    VStack(spacing: RetroMetrics.spacing) {
                        buttons(fillsWidth: true)
                    }
                }
            }
        }
        .frame(maxWidth: 420)
        .padding(16)
        .onAppear { isNameFocused = true }
    }

    @ViewBuilder
    private func buttons(fillsWidth: Bool) -> some View {
        Button("Save", action: save)
            .buttonStyle(.retro(.defaultAction, fillsWidth: fillsWidth))
        Button("Cancel", action: onDismiss)
            .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))
    }

    private func save() {
        onSave()
        onDismiss()
    }
}
