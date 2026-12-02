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
    @State private var viewerRequest: ViewerCommandRequest?
    @State private var viewerError: String?
    @State private var isUseAsFurniturePresented = false
    @State private var addedFurnitureName: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
            .onChange(of: viewModel.state) { _, _ in viewerError = nil }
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
            .alert(
                "Added to My furniture",
                isPresented: Binding(
                    get: { addedFurnitureName != nil },
                    set: { if !$0 { addedFurnitureName = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("“\(addedFurnitureName ?? "")” is now in Catalog > My furniture.")
            }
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
            viewer(source)
            viewerControls

            Form {
                if let dimensions = viewModel.formattedDimensions {
                    Section {
                        LabeledContent("Size (W × D × H)") {
                            Text("\(dimensions.width) × \(dimensions.depth) × \(dimensions.height)")
                                .monospacedDigit()
                                .fixedSize(horizontal: false, vertical: true)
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
                    if canUseAsFurniture(source) {
                        Button {
                            isUseAsFurniturePresented = true
                        } label: {
                            Label("Use as furniture", systemImage: "chair.lounge")
                        }
                        .accessibilityHint("Adds this scan to the catalog under My furniture.")
                    }
                }
            }
        }
    }

    /// Needs the real `model.usdz`; the debug sample cube has no file to build from.
    private func canUseAsFurniture(_ source: ObjectDetailViewModel.ModelSource) -> Bool {
        switch source {
        case .usdz: true
        case .sampleCube: false
        }
    }

    private var dimensionsDescription: String {
        guard let dimensions = viewModel.formattedDimensions else { return "" }
        return "Width \(dimensions.width), depth \(dimensions.depth), height \(dimensions.height)"
    }

    private func viewer(_ source: ObjectDetailViewModel.ModelSource) -> some View {
        ZStack {
            ModelViewer(
                source: viewerSource(for: source),
                commandRequest: viewerRequest,
                onLoadFailed: { viewerError = $0 }
            )
            if let viewerError {
                ContentUnavailableView {
                    Label("Can't show the model", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(viewerError)
                }
                .background(.background)
            }
        }
        .containerRelativeFrame(.vertical) { length, _ in
            length * (dynamicTypeSize.isAccessibilitySize ? 0.35 : 0.55)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("3D model of \(viewModel.scan.name)")
        // Children are ignored, so the load error must be part of the value to be heard.
        .accessibilityValue(viewerError ?? dimensionsDescription)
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

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }

    /// Button alternatives to the drag and pinch gestures.
    private var viewerControls: some View {
        ViewThatFits(in: .horizontal) {
            controlButtons
            ScrollView(.horizontal, showsIndicators: false) { controlButtons }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var controlButtons: some View {
        HStack(spacing: 8) {
            controlButton("Rotate left", "arrow.left", .rotateLeft)
            controlButton("Rotate right", "arrow.right", .rotateRight)
            controlButton("Rotate up", "arrow.up", .rotateUp)
            controlButton("Rotate down", "arrow.down", .rotateDown)
            controlButton("Zoom in", "plus.magnifyingglass", .zoomIn)
            controlButton("Zoom out", "minus.magnifyingglass", .zoomOut)
            controlButton("Reset view", "arrow.counterclockwise", .reset)
        }
    }

    private func controlButton(_ title: LocalizedStringKey, _ symbol: String, _ command: ViewerCommand) -> some View {
        Button {
            send(command)
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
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
            settingsStore: InMemorySettingsStore(),
            furniture: AppDependencies.preview().furniture
        )
    }
}
