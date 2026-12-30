import SwiftUI
import ScanSpaceKit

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
        // The keyboard shrinks the safe area, so the centred dialog moves up with it. When
        // it still does not fit (large text, small screen) it scrolls, with the buttons
        // reachable, and a drag dismisses the keyboard.
        ViewThatFits(in: .vertical) {
            window
            ScrollView { window }
                .scrollDismissesKeyboard(.interactively)
        }
        // NOTE: `window` is built twice for the fit test; only the chosen copy is shown, so
        // the one focus state belongs to it. Check on device that the field gets focus.
        .onAppear { isNameFocused = true }
    }

    private var window: some View {
        RetroWindow(title, onClose: onDismiss) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingLarge) {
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
        .frame(maxWidth: RetroMetrics.dialogMaxWidth)
        .padding(RetroMetrics.screenMargin)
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
