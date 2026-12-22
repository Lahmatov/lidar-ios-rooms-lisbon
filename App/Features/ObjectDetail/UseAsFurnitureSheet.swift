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
                title: "Use as Furniture",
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
                RetroMessageBoxAction("Try Again", role: .defaultAction) { retry() },
                RetroMessageBoxAction("OK", role: .cancel),
            ]
        )
        .onChange(of: viewModel.phase) { _, phase in announce(phase) }
        .onDisappear { workTask?.cancel() }
        .interactiveDismissDisabled(viewModel.phase == .saving)
    }

    /// Cancel and Save; Save is not offered when the scan has no model.
    private var buttonRow: some View {
        TrailingButtonRow {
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
            // A scroll view, not a system `Form`: the rows are retro groups. The focused
            // name field scrolls above the keyboard and dragging dismisses it.
            ScrollView {
                VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                    FurnitureItemFields(viewModel: viewModel)

                    RetroGroupBox("Preview") {
                        OrientedModelPreview(sourceURL: viewModel.sourceURL, orientation: viewModel.orientation)
                            .retroSunkenFrame(fill: RetroColor.desktop)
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
                        HStack(spacing: RetroMetrics.spacingLarge) {
                            ProgressView().progressViewStyle(.retro)
                            Text("Saving…").font(.retroBody)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(RetroMetrics.windowPadding)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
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
                RetroMenuPicker(
                    "Category",
                    selection: $viewModel.category,
                    options: FurnitureCategory.allCases.map { RetroRadioOption($0.displayName, value: $0) }
                )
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
