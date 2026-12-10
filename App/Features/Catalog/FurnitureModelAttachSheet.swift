import SwiftUI
import UniformTypeIdentifiers
import ScanSpaceKit

/// Attach the user's own 3D model (USDZ, OBJ, GLB, glTF from the Files app) to a catalog
/// item. The model is stretched to the item's stored dimensions.
struct FurnitureModelAttachSheet: View {
    private let onSaved: @MainActor (FurnitureItem) -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never used.
    @State private var viewModel: FurnitureModelAttachViewModel
    @State private var isImporterPresented = false
    @State private var staged: StagedImportedFile?
    @State private var isStaging = false
    @State private var stagingError: String?
    @State private var workTask: Task<Void, Never>?

    @Environment(\.dismiss) private var dismiss

    init(
        item: FurnitureItem,
        furniture: FurnitureServices,
        settingsStore: any SettingsStore,
        onSaved: @escaping @MainActor (FurnitureItem) -> Void
    ) {
        self.onSaved = onSaved
        _viewModel = State(initialValue: FurnitureModelAttachViewModel(
            item: item,
            furniture: furniture,
            settingsStore: settingsStore
        ))
    }

    /// The two message boxes of this sheet share one dialog slot.
    private enum Dialog: Identifiable {
        case failure(String)
        case stagingError(String)

        var id: String {
            switch self {
            case .failure: "failure"
            case .stagingError: "stagingError"
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                    fileGroup
                    if let url = viewModel.sourceURL {
                        previewGroup(url)
                        ModelOrientationControls(
                            orientation: viewModel.orientation,
                            sizeTitle: "Size in file (W × D × H)",
                            measurement: viewModel.measurement,
                            lengthUnit: viewModel.lengthUnit,
                            isMeasuring: viewModel.phase == .measuring,
                            isEnabled: !viewModel.isBusy && viewModel.phase != .saved,
                            onRotateUpright: { viewModel.rotateUpright() },
                            onSelectFront: { viewModel.setFront($0) }
                        )
                        notesGroup
                    }
                    if viewModel.phase == .building {
                        ProgressView("Building the model…")
                            .progressViewStyle(.retro)
                    }
                }
                .padding(RetroMetrics.windowPadding)
            }
            .background(RetroColor.face.ignoresSafeArea())
            .retroScreen()
            .navigationTitle("Attach 3D Model")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    RetroBarButton("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    RetroBarButton("Attach") { attach() }
                        .disabled(!viewModel.canAttach)
                }
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: contentTypes,
                allowsMultipleSelection: false,
                onCompletion: handlePick
            )
            .retroDialog(item: dialogBinding) { dialog in
                dialogBox(dialog)
            }
            .onChange(of: viewModel.phase) { _, phase in announce(phase) }
            .onDisappear {
                workTask?.cancel()
                ImportedFileStaging.remove(staged)
            }
        }
        .retroNavigationContainer()
        .retroSheet()
        .interactiveDismissDisabled(viewModel.phase == .building)
    }

    // MARK: Groups

    private var fileGroup: some View {
        RetroGroupBox("File") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                Button {
                    isImporterPresented = true
                } label: {
                    Label(viewModel.sourceURL == nil ? "Choose 3D File…" : "Choose Another File…", systemImage: "doc.badge.plus")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .disabled(viewModel.isBusy || isStaging || contentTypes.isEmpty)

                if isStaging {
                    ProgressView("Copying the file…")
                        .progressViewStyle(.retro)
                } else if let url = viewModel.sourceURL {
                    RetroValueRow("File", value: url.lastPathComponent)
                }
                Text(contentTypes.isEmpty
                    ? "3D import isn't available here."
                    : "USDZ, OBJ and GLB work best. A .gltf file only works when it is a single file; use GLB if it comes with extra .bin or image files.")
                    .font(.retroSmall)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func previewGroup(_ url: URL) -> some View {
        RetroGroupBox("Preview") {
            OrientedModelPreview(sourceURL: url, orientation: viewModel.orientation)
        }
    }

    @ViewBuilder
    private var notesGroup: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            Text(viewModel.stretchNote)
                .font(.retroBody)
                .foregroundStyle(RetroColor.text)
                .fixedSize(horizontal: false, vertical: true)
            if let note = viewModel.simplifyNote {
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.retroBody)
                    .foregroundStyle(RetroColor.text)
            }
        }
    }

    // MARK: File picking

    private var contentTypes: [UTType] {
        viewModel.supportedFileExtensions.compactMap { fileExtension in
            fileExtension == "usdz" ? UTType.usdz : UTType(filenameExtension: fileExtension)
        }
    }

    private func handlePick(_ result: Result<[URL], any Error>) {
        switch result {
        case .failure(let error):
            stagingError = error.localizedDescription
        case .success(let urls):
            guard let picked = urls.first else { return }
            workTask?.cancel()
            workTask = Task { await stageAndMeasure(picked) }
        }
    }

    private func stageAndMeasure(_ picked: URL) async {
        // Unsupported types are rejected by the view model without copying them.
        guard viewModel.supportedFileExtensions.contains(picked.pathExtension.lowercased()) else {
            await viewModel.setSource(picked)
            return
        }
        isStaging = true
        defer { isStaging = false }
        do {
            let copy = try await ImportedFileStaging.stage(picked)
            // The copy does not stop when the task is cancelled (the sheet went away, or
            // another file was picked). Drop a late copy here: `onDisappear` has already
            // run and would never see it, and it must not replace a newer staged file.
            if Task.isCancelled {
                ImportedFileStaging.remove(copy)
                return
            }
            ImportedFileStaging.remove(staged)
            staged = copy
            await viewModel.setSource(copy.fileURL)
        } catch is CancellationError {
            return
        } catch {
            stagingError = error.localizedDescription
        }
    }

    // MARK: Actions

    private func attach() {
        workTask?.cancel()
        workTask = Task {
            guard let saved = await viewModel.attach() else { return }
            onSaved(saved)
            dismiss()
        }
    }

    private func retry() {
        workTask?.cancel()
        workTask = Task {
            if viewModel.measurement == nil {
                await viewModel.retryMeasurement()
            } else if let saved = await viewModel.attach() {
                onSaved(saved)
                dismiss()
            }
        }
    }

    // MARK: Errors and announcements

    private var failureMessage: String? {
        if case .failed(let message) = viewModel.phase { return message }
        return nil
    }

    /// The dialog to show: a failed attach first, then a staging error.
    private var activeDialog: Dialog? {
        if let message = failureMessage { return .failure(message) }
        if let stagingError { return .stagingError(stagingError) }
        return nil
    }

    private var dialogBinding: Binding<Dialog?> {
        Binding(
            get: { activeDialog },
            set: { newValue in
                guard newValue == nil else { return }
                if failureMessage != nil {
                    viewModel.dismissError()
                } else {
                    stagingError = nil
                }
            }
        )
    }

    private func dialogBox(_ dialog: Dialog) -> some View {
        switch dialog {
        case .failure(let message):
            RetroMessageBox(
                title: "Can't attach the model",
                message: message,
                kind: .error,
                actions: failureActions,
                onDismiss: { dialogBinding.wrappedValue = nil }
            )
        case .stagingError(let message):
            RetroMessageBox(
                title: "Can't open the file",
                message: message,
                kind: .error,
                actions: [RetroMessageBoxAction("OK", role: .defaultAction)],
                onDismiss: { dialogBinding.wrappedValue = nil }
            )
        }
    }

    private var failureActions: [RetroMessageBoxAction] {
        var actions: [RetroMessageBoxAction] = []
        if viewModel.sourceURL != nil {
            actions.append(RetroMessageBoxAction("Try Again", role: .defaultAction) { retry() })
        }
        actions.append(RetroMessageBoxAction("OK", role: actions.isEmpty ? .defaultAction : .cancel))
        return actions
    }

    private func announce(_ phase: FurnitureModelAttachViewModel.Phase) {
        switch phase {
        case .measuring: AccessibilityNotification.Announcement("Measuring the model").post()
        case .building: AccessibilityNotification.Announcement("Building the model").post()
        case .saved: AccessibilityNotification.Announcement("3D model attached").post()
        case .idle, .ready, .failed: break
        }
    }
}
