import SwiftUI
import ScanSpaceKit

/// Shown in the layout section while an AI layout is an unsaved draft: edits stay in
/// memory until the user saves, saves as a new layout or discards it. A saved layout is
/// only replaced after an explicit confirmation.
struct LayoutDraftBanner: View {
    @Bindable var editor: LayoutEditorViewModel

    @State private var confirmingSave = false
    @State private var confirmingDiscard = false
    @State private var showingSaveAsNew = false
    @State private var newLayoutName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Unsaved AI layout", systemImage: "sparkles")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text("Changes stay on this screen until you save them.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
        }
        .padding(.vertical, 4)
        .confirmationDialog(
            "Replace the saved layout?",
            isPresented: $confirmingSave,
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                Task { await editor.saveDraft(confirmedOverwrite: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(verbatim: replaceMessage)
        }
        .confirmationDialog(
            "Discard the AI layout?",
            isPresented: $confirmingDiscard,
            titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) { editor.discardDraft() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The draft and your changes to it are lost.")
        }
        .alert("Save as new layout", isPresented: $showingSaveAsNew) {
            TextField("Name", text: $newLayoutName)
            Button("Save") {
                let name = newLayoutName
                Task { await editor.saveDraftAsNewLayout(named: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current layout stays as it is.")
        }
    }

    private var replaceMessage: String {
        let count = editor.storedPlacementCount
        let items = count == 1 ? "The saved item" : "The \(count) saved items"
        return "\(items) of this layout will be replaced by the draft. Choose “Save as new…” to keep both."
    }

    @ViewBuilder
    private var buttons: some View {
        Button {
            if editor.storedPlacementCount > 0 {
                confirmingSave = true
            } else {
                Task { await editor.saveDraft(confirmedOverwrite: false) }
            }
        } label: {
            Text("Save").frame(minHeight: 44)
        }
        .buttonStyle(.borderedProminent)

        Button {
            newLayoutName = editor.suggestedNewLayoutName
            showingSaveAsNew = true
        } label: {
            Text("Save as new…").frame(minHeight: 44)
        }
        .buttonStyle(.bordered)

        Button(role: .destructive) {
            confirmingDiscard = true
        } label: {
            Text("Discard").frame(minHeight: 44)
        }
        .buttonStyle(.bordered)
    }
}
