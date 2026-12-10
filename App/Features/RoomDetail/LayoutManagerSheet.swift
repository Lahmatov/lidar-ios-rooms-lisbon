import SwiftUI
import ScanSpaceKit

/// Lists the room's layouts and creates, renames, duplicates or deletes them. Presented as
/// a sheet from the room detail screen.
///
/// Phase 7: a `RetroWindow` titled "Layouts" (its close button and the Done button dismiss
/// it) with group boxes; the layouts are value rows (`LayoutManagerRow`) in a list box;
/// the error alert and the delete confirmation are message boxes.
struct LayoutManagerSheet: View {
    @Bindable var viewModel: LayoutEditorViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renameText = ""
    @State private var confirmingDelete = false

    var body: some View {
        RetroWindow("Layouts", onClose: { dismiss() }) {
            VStack(spacing: RetroMetrics.spacing) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                        layoutsGroup
                        newLayoutGroup
                        if let current = viewModel.layout {
                            currentLayoutGroup(current)
                        }
                    }
                    .padding(.vertical, RetroMetrics.spacingSmall)
                }
                .scrollDismissesKeyboard(.interactively)
                .disabled(viewModel.isManagingLayouts)
                .overlay {
                    if viewModel.isManagingLayouts {
                        RetroBusyView("Updating layouts")
                    }
                }
                HStack {
                    Spacer(minLength: 0)
                    Button("Done") { dismiss() }
                        .buttonStyle(.retroDefault)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RetroColor.face)
        .retroSheet()
        .onAppear { renameText = viewModel.layout?.name ?? "" }
        .onChange(of: viewModel.layout?.name) { _, name in renameText = name ?? "" }
        .retroMessageBox(
            "Layout",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.dismissError() } }
            ),
            kind: .error,
            message: viewModel.errorMessage,
            actions: [RetroMessageBoxAction("OK", role: .defaultAction) { viewModel.dismissError() }]
        )
        .retroMessageBox(
            "Delete “\(viewModel.layout?.name ?? "")”?",
            isPresented: $confirmingDelete,
            kind: .warning,
            message: "The furniture placed in this layout is removed from the room. The catalog is not changed.",
            actions: [
                RetroMessageBoxAction("Delete", role: .destructive) {
                    Task { await viewModel.deleteCurrentLayout() }
                },
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
    }

    // MARK: Groups

    private var layoutsGroup: some View {
        let rows = LayoutManagerRow.rows(names: viewModel.layoutNames, currentName: viewModel.layout?.name)
        return RetroGroupBox("Layouts of this room") {
            if rows.isEmpty {
                Text("No layouts yet.")
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        layoutRow(row)
                    }
                }
                .retroListBox()
            }
        }
    }

    private func layoutRow(_ row: LayoutManagerRow) -> some View {
        let name = row.name
        return Button {
            Task { await viewModel.selectLayout(named: name) }
        } label: {
            HStack(spacing: RetroMetrics.spacing) {
                Text(row.name)
                    .font(.retroBody)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: RetroMetrics.spacingSmall)
                if row.isCurrent {
                    Image(systemName: "checkmark")
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, RetroMetrics.windowPadding)
            .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget, alignment: .leading)
            .background(row.isCurrent ? RetroColor.selection : RetroColor.window)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .retroListRow(isSelected: row.isCurrent)
        .accessibilityHint(row.isCurrent ? "" : "Opens this layout.")
    }

    private var newLayoutGroup: some View {
        let problem = newName.isEmpty ? nil : viewModel.layoutNameProblem(newName)
        let suggested = viewModel.suggestedNewLayoutName
        return RetroGroupBox("New layout") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Name", text: $newName, prompt: Text(suggested))
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .retroTextField()
                Button("Create") {
                    let name = newName
                    Task {
                        if await viewModel.createLayout(named: name) { newName = "" }
                    }
                }
                .buttonStyle(.retro)
                .disabled(problem != nil)
                if let problem {
                    LayoutNameProblemText(text: problem)
                } else {
                    Text("Leave the name empty to use “\(suggested)”.")
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func currentLayoutGroup(_ current: FurnitureLayout) -> some View {
        let changed = renameText.trimmingCharacters(in: .whitespacesAndNewlines) != current.name
        let problem = changed ? viewModel.layoutNameProblem(renameText, renaming: current.name) : nil
        return RetroGroupBox("Current layout: \(current.name)") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Name", text: $renameText)
                    .submitLabel(.done)
                    .retroTextField()
                Button("Rename") {
                    let name = renameText
                    Task { await viewModel.renameCurrentLayout(to: name) }
                }
                .buttonStyle(.retro)
                .disabled(!changed || problem != nil)

                Button("Duplicate as “\(viewModel.suggestedDuplicateName(for: current.name))”") {
                    Task { await viewModel.duplicateCurrentLayout() }
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))

                Button("Delete…") {
                    confirmingDelete = true
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))

                if let problem {
                    LayoutNameProblemText(text: problem)
                }
            }
        }
    }
}

/// Why a layout name can't be used, in the error colour with a glyph (not by colour alone).
private struct LayoutNameProblemText: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.retroSmall)
            .foregroundStyle(RetroColor.errorText)
            .fixedSize(horizontal: false, vertical: true)
    }
}
