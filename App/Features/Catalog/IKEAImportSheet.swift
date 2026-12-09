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
            .retroScreen()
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
        .retroSheet()
        // A request that is still running must not outlive the sheet.
        .onDisappear { viewModel.cancel() }
    }

    // MARK: Input

    private var inputForm: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                lookupGroup
                if let error = viewModel.inputError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.retroBody)
                        .foregroundStyle(RetroColor.errorText)
                }
                statusGroup
                RetroGroupBox("Manual entry") {
                    VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                        Button("Enter details by hand", systemImage: "square.and.pencil") { viewModel.enterManually() }
                            .buttonStyle(.retro(.normal, fillsWidth: true))
                        footnote("Works without the internet and without an API key.")
                    }
                }
            }
            .padding(RetroMetrics.windowPadding)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(RetroColor.face.ignoresSafeArea())
        .navigationTitle("Add IKEA product")
        .onChange(of: viewModel.linkText) { viewModel.clearInputError() }
        .onChange(of: viewModel.articleText) { viewModel.clearInputError() }
    }

    private var lookupGroup: some View {
        RetroGroupBox("Look up by") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                VStack(spacing: 0) {
                    RetroTabStrip(
                        "Look up by",
                        selection: $viewModel.inputMode,
                        tabs: IKEAImportViewModel.InputMode.allCases.map { RetroTabItem($0.title, value: $0) }
                    )
                    VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                        inputFields
                    }
                    .retroTabPage()
                }
                .disabled(viewModel.isLoading)
                footnote(
                    "Claude reads the product page with your API key and fills in the details. "
                        + "Check the sizes before saving: pages sometimes list only some of them."
                )
            }
        }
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
                .retroTextField()
        case .article:
            TextField("Article number, like 123.456.78", text: $viewModel.articleText)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
                .disabled(viewModel.isLoading)
                .submitLabel(.go)
                .onSubmit { startFetch() }
                .retroTextField()
            TextField("Name (optional)", text: $viewModel.nameText)
                .disabled(viewModel.isLoading)
                .retroTextField()
        }
    }

    @ViewBuilder
    private var statusGroup: some View {
        switch viewModel.phase {
        case .loading:
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ProgressView("Reading the product page…")
                    .progressViewStyle(.retro)
                Button("Cancel lookup") { viewModel.cancel() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Label(failure.message, systemImage: "exclamationmark.triangle")
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
                if let hint = failure.hint {
                    footnote(hint)
                }
                lookUpButton("Try again")
            }
        case .idle, .draft:
            lookUpButton("Look up product")
        }
    }

    private func lookUpButton(_ title: String) -> some View {
        Button(title) { startFetch() }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            .disabled(!viewModel.canFetch)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .fixedSize(horizontal: false, vertical: true)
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
