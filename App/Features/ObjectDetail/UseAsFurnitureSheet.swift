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
        VStack(spacing: 0) {
            RetroTitleBar(
                title: "Use as furniture",
                onClose: viewModel.phase == .saving ? nil : { dismiss() }
            )
            content
            buttonRow
        }
        .background(RetroColor.face)
        .retroSheet()
        .task { await viewModel.load() }
        .retroMessageBox(
            "Can't save the furniture",
            isPresented: failureBinding,
            kind: .error,
            message: failureMessage,
            actions: [
                RetroMessageBoxAction("Try again", role: .defaultAction) { retry() },
                RetroMessageBoxAction("OK", role: .cancel),
            ]
        )
        .onChange(of: viewModel.phase) { _, phase in announce(phase) }
        .onDisappear { workTask?.cancel() }
        .interactiveDismissDisabled(viewModel.phase == .saving)
    }

    /// Cancel and Save; Save is not offered when the scan has no model.
    private var buttonRow: some View {
        HStack(spacing: RetroMetrics.spacing) {
            Spacer(minLength: 0)
            if viewModel.phase != .missingModel {
                Button("Save") { save() }
                    .buttonStyle(.retroDefault)
                    .disabled(!viewModel.canSave)
            }
            Button("Cancel") { dismiss() }
                .buttonStyle(.retro)
        }
        .padding(RetroMetrics.windowPadding)
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.phase == .missingModel {
            RetroEmptyState(
                "No 3D model yet",
                message: "Create the 3D model of this scan first, then use it as furniture."
            )
        } else {
            // NOTE: A `Form` only because `ModelOrientationControls` (Catalog package) is
            // made of `Section`s that expect one. Its background is hidden and every row of
            // this sheet is clear, so the retro grey shows through.
            Form {
                FurnitureItemFields(viewModel: viewModel)
                    .clearFormRow()

                RetroGroupBox("Preview") {
                    OrientedModelPreview(sourceURL: viewModel.sourceURL, orientation: viewModel.orientation)
                        .retroSunkenFrame(fill: RetroColor.desktop)
                }
                .clearFormRow()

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
                    HStack(spacing: 12) {
                        ProgressView().progressViewStyle(.retro)
                        Text("Saving…").font(.retroBody)
                    }
                    .accessibilityElement(children: .combine)
                    .clearFormRow()
                }
            }
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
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

/// Name and category, with the validation hint.
private struct FurnitureItemFields: View {
    @Bindable var viewModel: ScannedFurnitureViewModel

    var body: some View {
        RetroGroupBox("Item") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Name", text: $viewModel.name)
                    .textInputAutocapitalization(.sentences)
                    .retroTextField()
                HStack {
                    Text("Category").font(.retroBody).accessibilityHidden(true)
                    Spacer(minLength: RetroMetrics.spacing)
                    Picker("Category", selection: $viewModel.category) {
                        ForEach(FurnitureCategory.allCases, id: \.self) { category in
                            Text(category.displayName).tag(category)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .tint(RetroColor.accent)
                    .frame(minHeight: RetroMetrics.minimumHitTarget)
                }
                .accessibilityElement(children: .contain)
                if !viewModel.isNameValid && viewModel.phase != .idle {
                    // The icon's shape and the sentence carry the error, not a red colour.
                    Label(
                        "Enter a name of up to \(FurnitureItem.maxNameLength) characters.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.retroSmall)
                }
            }
        }
    }
}

private extension View {
    /// A row of the sheet's `Form` that draws nothing of its own.
    func clearFormRow() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8))
    }
}
