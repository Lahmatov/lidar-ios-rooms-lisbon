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

    var body: some View {
        NavigationStack {
            Form {
                fileSection
                if let url = viewModel.sourceURL {
                    previewSection(url)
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
                    notesSection
                }
                if viewModel.phase == .building {
                    Section {
                        HStack {
                            ProgressView()
                            Text("Building the model…")
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .navigationTitle("Attach 3D model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Attach") { attach() }
                        .disabled(!viewModel.canAttach)
                }
            }
            .fileImporter(
                isPresented: $isImporterPresented,
                allowedContentTypes: contentTypes,
                allowsMultipleSelection: false,
                onCompletion: handlePick
            )
            .alert("Can't attach the model", isPresented: failureBinding) {
                if viewModel.sourceURL != nil {
                    Button("Try again") { retry() }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(failureMessage ?? "")
            }
            .alert("Can't open the file", isPresented: stagingErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(stagingError ?? "")
            }
            .onChange(of: viewModel.phase) { _, phase in announce(phase) }
            .onDisappear {
                workTask?.cancel()
                ImportedFileStaging.remove(staged)
            }
        }
        .interactiveDismissDisabled(viewModel.phase == .building)
    }

    // MARK: Sections

    private var fileSection: some View {
        Section {
            Button {
                isImporterPresented = true
            } label: {
                Label(viewModel.sourceURL == nil ? "Choose 3D file…" : "Choose another file…", systemImage: "doc.badge.plus")
            }
            .disabled(viewModel.isBusy || isStaging || contentTypes.isEmpty)

            if isStaging {
                HStack {
                    ProgressView()
                    Text("Copying the file…")
                }
                .accessibilityElement(children: .combine)
            } else if let url = viewModel.sourceURL {
                LabeledContent("File", value: url.lastPathComponent)
            }
        } footer: {
            if contentTypes.isEmpty {
                Text("3D import isn't available here.")
            } else {
                Text("USDZ, OBJ and GLB work best. A .gltf file only works when it is a single file; use GLB if it comes with extra .bin or image files.")
            }
        }
    }

    private func previewSection(_ url: URL) -> some View {
        Section("Preview") {
            OrientedModelPreview(sourceURL: url, orientation: viewModel.orientation)
        }
    }

    @ViewBuilder
    private var notesSection: some View {
        Section {
            Text(viewModel.stretchNote)
            if let note = viewModel.simplifyNote {
                Label(note, systemImage: "exclamationmark.triangle")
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

    private var failureBinding: Binding<Bool> {
        Binding(
            get: { failureMessage != nil },
            set: { if !$0 { viewModel.dismissError() } }
        )
    }

    private var stagingErrorBinding: Binding<Bool> {
        Binding(get: { stagingError != nil }, set: { if !$0 { stagingError = nil } })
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
