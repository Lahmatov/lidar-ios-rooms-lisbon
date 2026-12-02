import SwiftUI
import ScanSpaceKit

/// Lists the room's layouts and creates, renames, duplicates or deletes them. Has its own
/// `NavigationStack`; presented as a sheet from the room detail screen.
struct LayoutManagerSheet: View {
    @Bindable var viewModel: LayoutEditorViewModel

    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""
    @State private var renameText = ""
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            Form {
                layoutsSection
                newLayoutSection
                if let current = viewModel.layout {
                    currentLayoutSection(current)
                }
            }
            .disabled(viewModel.isManagingLayouts)
            .navigationTitle("Layouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .overlay {
                if viewModel.isManagingLayouts {
                    ProgressView()
                        .accessibilityLabel("Updating layouts")
                }
            }
            .onAppear { renameText = viewModel.layout?.name ?? "" }
            .onChange(of: viewModel.layout?.name) { _, name in renameText = name ?? "" }
            .alert(
                "Layout",
                isPresented: Binding(
                    get: { viewModel.errorMessage != nil },
                    set: { if !$0 { viewModel.dismissError() } }
                ),
                presenting: viewModel.errorMessage
            ) { _ in
                Button("OK") { viewModel.dismissError() }
            } message: { message in
                Text(message)
            }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private var layoutsSection: some View {
        Section("Layouts of this room") {
            if viewModel.layoutNames.isEmpty {
                Text("No layouts yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.layoutNames, id: \.self) { name in
                let isCurrent = viewModel.layout?.name.caseInsensitiveCompare(name) == .orderedSame
                Button {
                    Task { await viewModel.selectLayout(named: name) }
                } label: {
                    HStack {
                        Text(name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if isCurrent {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                .accessibilityHint(isCurrent ? "" : "Opens this layout.")
            }
        }
    }

    private var newLayoutSection: some View {
        let problem = newName.isEmpty ? nil : viewModel.layoutNameProblem(newName)
        return Section {
            TextField("Name", text: $newName, prompt: Text(viewModel.suggestedNewLayoutName))
                .textInputAutocapitalization(.sentences)
                .submitLabel(.done)
            Button("Create layout") {
                let name = newName
                Task {
                    if await viewModel.createLayout(named: name) { newName = "" }
                }
            }
            .disabled(problem != nil)
        } header: {
            Text("New layout")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else {
                Text("Leave the name empty to use “\(viewModel.suggestedNewLayoutName)”.")
            }
        }
    }

    private func currentLayoutSection(_ current: FurnitureLayout) -> some View {
        let changed = renameText.trimmingCharacters(in: .whitespacesAndNewlines) != current.name
        let problem = changed ? viewModel.layoutNameProblem(renameText, renaming: current.name) : nil
        return Section {
            TextField("Name", text: $renameText)
                .submitLabel(.done)
            Button("Rename") {
                let name = renameText
                Task { await viewModel.renameCurrentLayout(to: name) }
            }
            .disabled(!changed || problem != nil)

            Button("Duplicate as “\(viewModel.suggestedDuplicateName(for: current.name))”") {
                Task { await viewModel.duplicateCurrentLayout() }
            }

            Button("Delete layout…", role: .destructive) {
                confirmingDelete = true
            }
            .confirmationDialog(
                "Delete “\(current.name)”?",
                isPresented: $confirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Delete layout", role: .destructive) {
                    Task { await viewModel.deleteCurrentLayout() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The furniture placed in this layout is removed from the room. The catalog is not changed.")
            }
        } header: {
            Text("Current layout: \(current.name)")
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            }
        }
    }
}
