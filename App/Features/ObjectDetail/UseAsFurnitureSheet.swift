import SwiftUI
import ScanSpaceKit

/// Turns an object scan into a "My furniture" catalog item at its real-world size.
struct UseAsFurnitureSheet: View {
    private let onSaved: @MainActor (FurnitureItem) -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance.
    @State private var viewModel: ScannedFurnitureViewModel
    @State private var workTask: Task<Void, Never>?

    @Environment(\.dismiss) private var dismiss

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        onSaved: @escaping @MainActor (FurnitureItem) -> Void
    ) {
        self.onSaved = onSaved
        _viewModel = State(initialValue: ScannedFurnitureViewModel(
            scan: scan,
            store: store,
            furniture: furniture,
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Use as furniture")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        // Not offered when the scan has no model.
                        if viewModel.phase != .missingModel {
                            Button("Save") { save() }
                                .disabled(!viewModel.canSave)
                        }
                    }
                }
                .task { await viewModel.load() }
                .alert("Can't save the furniture", isPresented: failureBinding) {
                    Button("Try again") { retry() }
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(failureMessage ?? "")
                }
                .onChange(of: viewModel.phase) { _, phase in announce(phase) }
                .onDisappear { workTask?.cancel() }
        }
        .interactiveDismissDisabled(viewModel.phase == .saving)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.phase == .missingModel {
            ContentUnavailableView {
                Label("No 3D model yet", systemImage: "cube.transparent")
            } description: {
                Text("Create the 3D model of this scan first, then use it as furniture.")
            }
        } else {
            Form {
                Section("Item") {
                    TextField("Name", text: $viewModel.name)
                        .textInputAutocapitalization(.sentences)
                    Picker("Category", selection: $viewModel.category) {
                        ForEach(FurnitureCategory.allCases, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    if !viewModel.isNameValid && viewModel.phase != .idle {
                        Text("Enter a name of up to \(FurnitureItem.maxNameLength) characters.")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section("Preview") {
                    OrientedModelPreview(sourceURL: viewModel.sourceURL, orientation: viewModel.orientation)
                }

                ModelOrientationControls(
                    orientation: viewModel.orientation,
                    sizeTitle: "Real size (W × D × H)",
                    measurement: viewModel.measurement,
                    lengthUnit: viewModel.lengthUnit,
                    isMeasuring: viewModel.phase == .measuring,
                    isEnabled: !viewModel.isBusy && viewModel.phase != .saved,
                    onRotateUpright: { viewModel.rotateUpright() },
                    onSelectFront: { viewModel.setFront($0) }
                )

                if viewModel.phase == .saving {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Saving…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func save() {
        workTask?.cancel()
        workTask = Task {
            guard let saved = await viewModel.save() else { return }
            onSaved(saved)
            dismiss()
        }
    }

    private func retry() {
        if viewModel.measurement == nil {
            workTask?.cancel()
            workTask = Task { await viewModel.load() }
        } else {
            save()
        }
    }

    private var failureMessage: String? {
        if case .failed(let message) = viewModel.phase { return message }
        return nil
    }

    private var failureBinding: Binding<Bool> {
        Binding(
            get: { failureMessage != nil },
            set: { if !$0 { viewModel.dismissError() } }
        )
    }

    private func announce(_ phase: ScannedFurnitureViewModel.Phase) {
        switch phase {
        case .measuring: AccessibilityNotification.Announcement("Measuring the model").post()
        case .saving: AccessibilityNotification.Announcement("Saving the furniture").post()
        case .saved: AccessibilityNotification.Announcement("Saved to My furniture").post()
        case .idle, .missingModel, .ready, .failed: break
        }
    }
}
