import SwiftUI
import ScanSpaceKit

/// Detail page of an object scan: 3D viewer, dimensions, and export for 3D printing.
///
/// Pushed inside the caller's `NavigationStack`; it has none of its own.
struct ObjectDetailScreen: View {
    private let store: any ScanStoring
    private let onScanChanged: @MainActor (ScanMeta) -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never loaded.
    @State private var viewModel: ObjectDetailViewModel
    @State private var exportViewModel: ExportViewModel?
    @State private var isExportSheetPresented = false
    @State private var isReconstructionPresented = false

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        settingsStore: any SettingsStore,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.store = store
        self.onScanChanged = onScanChanged
        _viewModel = State(initialValue: ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: ModelIOMeshLoader(),
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        content
            .navigationTitle(viewModel.scan.name)
            .navigationBarTitleDisplayMode(.inline)
            .task { await viewModel.load() }
            .sheet(isPresented: $isExportSheetPresented) {
                if let exportViewModel {
                    ExportSheet(viewModel: exportViewModel) { meta in
                        viewModel.scanDidChange(meta)
                        onScanChanged(meta)
                    }
                }
            }
            .fullScreenCover(isPresented: $isReconstructionPresented) {
                ReconstructionScreen(
                    scan: viewModel.scan,
                    store: store,
                    onCompleted: { meta in
                        isReconstructionPresented = false
                        viewModel.scanDidChange(meta)
                        onScanChanged(meta)
                        Task { await viewModel.load() }
                    },
                    onCancelled: {
                        isReconstructionPresented = false
                    }
                )
            }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Loading model…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .loaded(let source):
            loadedContent(source)

        case .missing(let hasImages):
            if hasImages {
                missingWithPhotos
            } else {
                missingWithoutPhotos
            }

        case .failed(let message):
            ContentUnavailableView {
                Label("Can't open the model", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await viewModel.load() } }
                    .buttonStyle(.bordered)
            }
        }
    }

    // MARK: Loaded

    private func loadedContent(_ source: ObjectDetailViewModel.ModelSource) -> some View {
        VStack(spacing: 0) {
            ModelViewer(source: viewerSource(for: source))
                .containerRelativeFrame(.vertical) { length, _ in length * 0.55 }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("3D model of \(viewModel.scan.name)")
                .accessibilityHint("Drag to rotate. Pinch to zoom.")
                .accessibilityAddTraits(.isImage)

            Form {
                if let dimensions = viewModel.formattedDimensions {
                    Section {
                        LabeledContent("Size (W × D × H)") {
                            Text("\(dimensions.width) × \(dimensions.depth) × \(dimensions.height)")
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Size")
                        .accessibilityValue("Width \(dimensions.width), depth \(dimensions.depth), height \(dimensions.height)")
                    }
                }

                Section {
                    Button {
                        exportViewModel = viewModel.makeExportViewModel(exporter: MeshExporter())
                        isExportSheetPresented = exportViewModel != nil
                    } label: {
                        Label("Export for 3D printing", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private func viewerSource(for source: ObjectDetailViewModel.ModelSource) -> ModelViewer.Source {
        switch source {
        case .usdz(let url): .usdz(url)
        case .sampleCube: .mesh(viewModel.mesh ?? .empty)
        }
    }

    // MARK: Missing model

    private var missingWithPhotos: some View {
        ContentUnavailableView {
            Label("No 3D model yet", systemImage: "cube.transparent")
        } description: {
            Text("Your photos are saved. Create the 3D model on your iPhone. It takes a few minutes.")
        } actions: {
            Button {
                isReconstructionPresented = true
            } label: {
                Label("Create 3D model", systemImage: "cube")
            }
            .buttonStyle(.borderedProminent)
            sampleCubeButton
        }
    }

    private var missingWithoutPhotos: some View {
        ContentUnavailableView {
            Label("No model yet", systemImage: "cube.transparent")
        } description: {
            Text("This scan has no photos or 3D model. Start a new object scan to capture one.")
        } actions: {
            sampleCubeButton
        }
    }

    @ViewBuilder
    private var sampleCubeButton: some View {
        #if DEBUG
        Button("Preview sample cube (debug)") { viewModel.useSampleCube() }
            .buttonStyle(.bordered)
        #endif
    }
}

#Preview("Missing model, no photos") {
    NavigationStack {
        ObjectDetailScreen(
            scan: ScanMeta(id: UUID(), kind: .object, name: "Coffee mug", createdAt: .now),
            store: AppDependencies.preview().scanStore,
            settingsStore: InMemorySettingsStore()
        )
    }
}
