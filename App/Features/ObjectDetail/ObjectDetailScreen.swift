import SwiftUI
import ScanSpaceKit

/// Detail page of an object scan: 3D viewer, dimensions, and export for 3D printing.
///
/// Pushed inside the caller's `NavigationStack`; it has none of its own.
struct ObjectDetailScreen: View {
    private let store: any ScanStoring
    private let furniture: FurnitureServices
    private let settingsStore: any SettingsStore
    private let onScanChanged: @MainActor (ScanMeta) -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never loaded.
    @State private var viewModel: ObjectDetailViewModel
    @State private var exportViewModel: ExportViewModel?
    @State private var isExportSheetPresented = false
    @State private var isReconstructionPresented = false
    @State private var isUseAsFurniturePresented = false
    @State private var addedFurnitureName: String?

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        settingsStore: any SettingsStore,
        furniture: FurnitureServices,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.store = store
        self.furniture = furniture
        self.settingsStore = settingsStore
        self.onScanChanged = onScanChanged
        // No IO here: the view model only stores its inputs; `load()` runs in `.task`.
        _viewModel = State(initialValue: ObjectDetailViewModel(
            scan: scan,
            store: store,
            loader: ModelIOMeshLoader(),
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        content
            .retroScreen(.face)
            .navigationTitle(viewModel.scan.name)
            .task { await viewModel.load() }
            .sheet(isPresented: $isExportSheetPresented) {
                if let exportViewModel {
                    ExportSheet(viewModel: exportViewModel) { meta in
                        viewModel.scanDidChange(meta)
                        onScanChanged(meta)
                    }
                }
            }
            .sheet(isPresented: $isUseAsFurniturePresented) {
                UseAsFurnitureSheet(
                    scan: viewModel.scan,
                    store: store,
                    furniture: furniture,
                    settingsStore: settingsStore,
                    onSaved: { item in addedFurnitureName = item.name }
                )
            }
            .retroMessageBox(
                "Added to My furniture",
                isPresented: Binding(
                    get: { addedFurnitureName != nil },
                    set: { if !$0 { addedFurnitureName = nil } }
                ),
                kind: .info,
                message: "\u{201C}\(addedFurnitureName ?? "")\u{201D} is now in Catalog > My furniture.",
                actions: [RetroMessageBoxAction("OK", role: .cancel)]
            )
            .fullScreenCover(isPresented: $isReconstructionPresented) {
                ReconstructionScreen(
                    scan: viewModel.scan,
                    store: store,
                    onCompleted: { meta in
                        isReconstructionPresented = false
                        viewModel.scanDidChange(meta)
                        onScanChanged(meta)
                        Task { await viewModel.load(force: true) }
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
            RetroBusyView("Loading model…")

        case .loaded(let source):
            loadedContent(source)

        case .missing(let hasImages):
            if hasImages {
                missingWithPhotos
            } else {
                missingWithoutPhotos
            }

        case .failed(let message):
            RetroEmptyState("Can't open the model", message: message, kind: .error) {
                VStack(spacing: RetroMetrics.spacing) {
                    Button("Try Again") { Task { await viewModel.load() } }
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                    if viewModel.canRebuildModel {
                        RebuildModelButton { isReconstructionPresented = true }
                    }
                }
            }
        }
    }

    // MARK: Loaded

    private func loadedContent(_ source: ObjectDetailViewModel.ModelSource) -> some View {
        VStack(spacing: 0) {
            // Own view with its own state (camera commands, load error): a button press or an
            // export option never re-evaluates the viewer, and vice versa.
            ObjectViewerPane(
                source: viewerSource(for: source),
                scanName: viewModel.scan.name,
                dimensions: viewModel.formattedDimensions
            )
            ScrollView {
                ObjectDetailActions(
                    dimensions: viewModel.formattedDimensions,
                    canUseAsFurniture: canUseAsFurniture(source),
                    onExport: {
                        exportViewModel = viewModel.makeExportViewModel(exporter: MeshExporter())
                        isExportSheetPresented = exportViewModel != nil
                    },
                    onUseAsFurniture: { isUseAsFurniturePresented = true },
                    onRebuild: viewModel.canRebuildModel ? { isReconstructionPresented = true } : nil
                )
                .padding(RetroMetrics.windowPadding)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    /// Needs the real `model.usdz`; the debug sample cube has no file to build from.
    private func canUseAsFurniture(_ source: ObjectDetailViewModel.ModelSource) -> Bool {
        switch source {
        case .usdz: true
        case .sampleCube: false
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
        RetroEmptyState(
            "No 3D model yet",
            message: "Your photos are saved. Create the 3D model on your iPhone. It takes a few minutes."
        ) {
            VStack(spacing: RetroMetrics.spacing) {
                Button {
                    isReconstructionPresented = true
                } label: {
                    Label("Create 3D Model", systemImage: "cube")
                }
                .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                sampleCubeButton
            }
        }
    }

    private var missingWithoutPhotos: some View {
        RetroEmptyState(
            "No model yet",
            message: "This scan has no photos or 3D model. Start a new object scan to capture one."
        ) {
            sampleCubeButton
        }
    }

    @ViewBuilder
    private var sampleCubeButton: some View {
        #if DEBUG
        Button("Preview sample cube (debug)") { viewModel.useSampleCube() }
            .buttonStyle(.retro(.normal, fillsWidth: true))
        #endif
    }
}

// MARK: Viewer

/// The 3D viewer with its control bar, in a sunken desktop-teal frame.
private struct ObjectViewerPane: View {
    let source: ModelViewer.Source
    let scanName: String
    let dimensions: (width: String, depth: String, height: String)?

    @State private var request: ViewerCommandRequest?
    @State private var loadError: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            viewer
            ViewerControlBar { send($0) }
        }
        .onChange(of: source) { _, _ in loadError = nil }
    }

    private var viewer: some View {
        ZStack {
            ModelViewer(
                source: source,
                commandRequest: request,
                onLoadFailed: { loadError = $0 }
            )
            if let loadError {
                RetroEmptyState("Can't show the model", message: loadError, kind: .error)
                    .background(RetroColor.desktop)
            }
        }
        .retroSunkenFrame(fill: RetroColor.desktop)
        .padding(RetroMetrics.windowPadding)
        .containerRelativeFrame(.vertical) { length, _ in
            length * (dynamicTypeSize.isAccessibilitySize ? 0.35 : 0.55)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3D model of \(scanName)")
        // Children are ignored, so the load error must be part of the value to be heard.
        .accessibilityValue(loadError ?? dimensionsDescription)
        .accessibilityHint("Swipe up or down to rotate the model. Use the buttons below to rotate or zoom.")
        .accessibilityAddTraits(.isImage)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: send(.rotateRight)
            case .decrement: send(.rotateLeft)
            @unknown default: break
            }
        }
    }

    private var dimensionsDescription: String {
        guard let dimensions else { return "" }
        return "Width \(dimensions.width), depth \(dimensions.depth), height \(dimensions.height)"
    }

    private func send(_ command: ViewerCommand) {
        request = ViewerCommandRequest(id: (request?.id ?? 0) + 1, command: command)
    }
}

// MARK: Actions

/// Size and the two actions below the viewer.
private struct ObjectDetailActions: View {
    let dimensions: (width: String, depth: String, height: String)?
    let canUseAsFurniture: Bool
    let onExport: () -> Void
    let onUseAsFurniture: () -> Void
    /// `nil` when there are no photos to build from.
    let onRebuild: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if let dimensions {
                RetroGroupBox("Size (W × D × H)") {
                    Text("\(dimensions.width) × \(dimensions.depth) × \(dimensions.height)")
                        .font(.retroMono)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Size")
                        .accessibilityValue("Width \(dimensions.width), depth \(dimensions.depth), height \(dimensions.height)")
                }
            }
            Button(action: onExport) {
                Label("Export for 3D Printing", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            if canUseAsFurniture {
                Button(action: onUseAsFurniture) {
                    Label("Use as Furniture", systemImage: "chair.lounge")
                }
                .buttonStyle(.retro(.normal, fillsWidth: true))
                .accessibilityHint("Adds this scan to the catalog under My furniture.")
            }
            if let onRebuild {
                RebuildModelButton(action: onRebuild)
            }
        }
    }
}

/// Opens the reconstruction screen again, e.g. to try the low-texture option.
private struct RebuildModelButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Rebuild 3D Model", systemImage: "arrow.clockwise")
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .accessibilityHint("Builds the model again from the saved photos. The current model stays until the new one is ready.")
    }
}

#Preview("Missing model, no photos") {
    NavigationStack {
        ObjectDetailScreen(
            scan: ScanMeta(id: UUID(), kind: .object, name: "Coffee mug", createdAt: .now),
            store: AppDependencies.preview().scanStore,
            settingsStore: InMemorySettingsStore(),
            furniture: AppDependencies.preview().furniture
        )
    }
    .retroNavigationContainer()
}
