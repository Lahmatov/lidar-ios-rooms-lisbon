import SwiftUI
import ScanSpaceKit

/// "Add IKEA product by link": paste a link or enter an article number, wait while Claude
/// reads the page (with Cancel), then review the result in the editor before it is saved.
/// A manual-entry button is always available.
struct IKEAImportSheet: View {
    private let onSaved: @MainActor (FurnitureItem) -> Void

    @State private var viewModel: IKEAImportViewModel
    @Environment(\.dismiss) private var dismiss

    init(
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        onSaved: @escaping @MainActor (FurnitureItem) -> Void
    ) {
        self.onSaved = onSaved
        _viewModel = State(initialValue: IKEAImportViewModel(furniture: furniture, settingsStore: settingsStore))
    }

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.phase == .draft, let editor = viewModel.editor {
                    FurnitureItemEditorContent(viewModel: editor, onSaved: onSaved)
                } else {
                    inputForm
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if viewModel.phase == .draft {
                    ToolbarItem(placement: .secondaryAction) {
                        Button("Back to link", systemImage: "chevron.backward") { viewModel.reset() }
                    }
                }
            }
        }
        // A request that is still running must not outlive the sheet.
        .onDisappear { viewModel.cancel() }
    }

    // MARK: Input

    private var inputForm: some View {
        Form {
            Section {
                Picker("Look up by", selection: $viewModel.inputMode) {
                    ForEach(IKEAImportViewModel.InputMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(viewModel.isLoading)
                inputFields
            } footer: {
                Text("Claude reads the product page with your API key and fills in the details. "
                    + "Check the sizes before saving: pages sometimes list only some of them.")
            }

            if let error = viewModel.inputError {
                Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
            }

            statusSection

            Section {
                Button("Enter details by hand", systemImage: "square.and.pencil") { viewModel.enterManually() }
            } footer: {
                Text("Works without the internet and without an API key.")
            }
        }
        .navigationTitle("Add IKEA product")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: viewModel.linkText) { viewModel.clearInputError() }
        .onChange(of: viewModel.articleText) { viewModel.clearInputError() }
    }

    @ViewBuilder
    private var inputFields: some View {
        switch viewModel.inputMode {
        case .link:
            TextField("https://www.ikea.com/…", text: $viewModel.linkText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(viewModel.isLoading)
                .submitLabel(.go)
                .onSubmit { startFetch() }
        case .article:
            TextField("Article number, like 123.456.78", text: $viewModel.articleText)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .disabled(viewModel.isLoading)
                .submitLabel(.go)
                .onSubmit { startFetch() }
            TextField("Name (optional)", text: $viewModel.nameText)
                .disabled(viewModel.isLoading)
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch viewModel.phase {
        case .loading:
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Reading the product page…")
                }
                .accessibilityElement(children: .combine)
                Button("Cancel lookup", role: .cancel) { viewModel.cancel() }
            }
        case .failed(let failure):
            Section {
                Label(failure.message, systemImage: "exclamationmark.triangle")
                if let hint = failure.hint {
                    Text(hint).font(.footnote).foregroundStyle(.secondary)
                }
                lookUpButton("Try again")
            }
        case .idle, .draft:
            Section { lookUpButton("Look up product") }
        }
    }

    private func lookUpButton(_ title: LocalizedStringKey) -> some View {
        Button(title) { startFetch() }
            .disabled(!viewModel.canFetch)
    }

    private func startFetch() {
        guard viewModel.canFetch else { return }
        Task { await viewModel.fetch() }
    }
}

#Preview {
    let dependencies = AppDependencies.preview()
    IKEAImportSheet(
        furniture: dependencies.furniture,
        settingsStore: dependencies.settingsStore,
        onSaved: { _ in }
    )
}
