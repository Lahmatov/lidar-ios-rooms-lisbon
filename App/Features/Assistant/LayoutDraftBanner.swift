import SwiftUI
import ScanSpaceKit

/// Shown in the layout section while an AI layout is an unsaved draft: edits stay in
/// memory until the user saves, saves as a new layout or discards it. A saved layout is
/// only replaced after an explicit confirmation.
///
/// Phase 7: a tooltip-yellow panel with a one-line border and retro buttons; the
/// confirmations are message boxes and "Save as new" is a name dialog.
struct LayoutDraftBanner: View {
    @Bindable var editor: LayoutEditorViewModel

    @State private var confirmingSave = false
    @State private var confirmingDiscard = false
    @State private var showingSaveAsNew = false
    @State private var newLayoutName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Label("Unsaved AI layout", systemImage: "sparkles")
                .font(.retroCaption)
                .accessibilityAddTraits(.isHeader)
            Text("Changes stay on this screen until you save them.")
                .font(.retroSmall)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RetroMetrics.spacing) { buttons(fillsWidth: false) }
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) { buttons(fillsWidth: true) }
            }
        }
        .foregroundStyle(RetroColor.text)
        .padding(RetroMetrics.windowPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RetroColor.tooltip)
        .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
        .retroMessageBox(
            "Replace the saved layout?",
            isPresented: $confirmingSave,
            kind: .warning,
            message: replaceMessage,
            actions: [
                RetroMessageBoxAction("Replace", role: .destructive) {
                    Task { await editor.saveDraft(confirmedOverwrite: true) }
                },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
        .retroMessageBox(
            "Discard the AI layout?",
            isPresented: $confirmingDiscard,
            kind: .warning,
            message: "The draft and your changes to it are lost.",
            actions: [
                RetroMessageBoxAction("Discard", role: .destructive) { editor.discardDraft() },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
        .retroDialog(isPresented: $showingSaveAsNew) {
            LayoutNameEntryWindow(
                title: "Save as new layout",
                message: "The current layout stays as it is.",
                name: $newLayoutName,
                onSave: {
                    let name = newLayoutName
                    Task { await editor.saveDraftAsNewLayout(named: name) }
                },
                onDismiss: { showingSaveAsNew = false }
            )
        }
    }

    private var replaceMessage: String {
        let count = editor.storedPlacementCount
        let items = count == 1 ? "The saved item" : "The \(count) saved items"
        return "\(items) of this layout will be replaced by the draft. Choose “Save as new…” to keep both."
    }

    @ViewBuilder
    private func buttons(fillsWidth: Bool) -> some View {
        Button("Save") {
            if editor.storedPlacementCount > 0 {
                confirmingSave = true
            } else {
                Task { await editor.saveDraft(confirmedOverwrite: false) }
            }
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: fillsWidth))

        Button("Save as new…") {
            newLayoutName = editor.suggestedNewLayoutName
            showingSaveAsNew = true
        }
        .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))

        Button("Discard") {
            confirmingDiscard = true
        }
        .buttonStyle(.retro(.normal, fillsWidth: fillsWidth))
    }
}
