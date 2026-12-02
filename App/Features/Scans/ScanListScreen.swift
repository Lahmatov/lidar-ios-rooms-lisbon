import SwiftUI
import ScanSpaceKit

/// Shared list screen for the Objects and Rooms tabs.
///
/// Object rows push `ObjectDetailScreen` and room rows push `RoomDetailScreen` onto this screen's own
/// `NavigationStack`. "New scan" opens the full-screen object or room capture flow on a supported
/// device and the availability sheet on unsupported ones. Debug builds can add the sample apartment
/// to the Rooms tab, which makes the room screens usable in the Simulator.
struct ScanListScreen: View {
    @Bindable var viewModel: ScanListViewModel
    let dependencies: AppDependencies

    /// Detail screens pushed for scans. `ScanMeta` is `Hashable`, so it is the navigation value.
    @State private var path: [ScanMeta] = []
    @State private var showingCaptureInfo = false
    @State private var showingObjectFlow = false
    @State private var showingRoomFlow = false
    /// Scan finished in the object or room flow, to push once the full-screen cover has fully dismissed.
    /// Pushing in the same update as the dismissal can be dropped by UIKit.
    @State private var pendingPush: ScanMeta?
    /// Scan waiting for the user to confirm deletion.
    @State private var pendingDelete: ScanMeta?
    #if DEBUG
    /// `true` while the sample apartment is being added (see `loadSampleApartment()`).
    @State private var isLoadingSample = false
    #endif
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle(title)
                .toolbar { toolbar }
                .navigationDestination(for: ScanMeta.self) { scan in
                    detailScreen(for: scan)
                }
                .onAppear { viewModel.load() }
                // Files may have been changed in the Files app while we were in the background.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { viewModel.load() }
                }
                .refreshable { viewModel.load() }
                .alert("Rename", isPresented: renameBinding) {
                    TextField("Name", text: $viewModel.renameDraft)
                    Button("Cancel", role: .cancel) { viewModel.cancelRename() }
                    Button("Save") { viewModel.commitRename() }
                        .disabled(!viewModel.canCommitRename)
                }
                .confirmationDialog(
                    "Delete this scan?",
                    isPresented: deleteBinding,
                    titleVisibility: .visible,
                    presenting: pendingDelete
                ) { scan in
                    Button("Delete", role: .destructive) {
                        pendingDelete = nil
                        viewModel.delete(scan)
                    }
                    Button("Cancel", role: .cancel) { pendingDelete = nil }
                } message: { scan in
                    Text(deleteMessage(for: scan))
                }
                .alert("Something went wrong", isPresented: errorBinding) {
                    Button("OK", role: .cancel) { viewModel.dismissError() }
                } message: {
                    Text(viewModel.errorMessage ?? "")
                }
                .sheet(isPresented: $showingCaptureInfo) {
                    CaptureAvailabilityView(kind: viewModel.kind)
                    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium])
                }
                .fullScreenCover(isPresented: $showingObjectFlow, onDismiss: { pushPendingScan() }) {
                    NewObjectScanFlow(store: dependencies.scanStore) { meta in
                        pendingPush = meta
                        showingObjectFlow = false
                        viewModel.load()
                    }
                }
                .fullScreenCover(isPresented: $showingRoomFlow, onDismiss: { pushPendingScan() }) {
                    RoomCaptureScreen(
                        store: dependencies.scanStore,
                        floorPlanStore: dependencies.floorPlanStore
                    ) { meta in
                        pendingPush = meta
                        showingRoomFlow = false
                        viewModel.load()
                    }
                }
        }
    }

    /// Runs after a capture cover is gone, so the push lands on a stable stack.
    private func pushPendingScan() {
        if let scan = pendingPush {
            pendingPush = nil
            path.append(scan)
        }
    }

    @ViewBuilder
    private func detailScreen(for scan: ScanMeta) -> some View {
        switch scan.kind {
        case .object:
            ObjectDetailScreen(
                scan: scan,
                store: dependencies.scanStore,
                settingsStore: dependencies.settingsStore,
                furniture: dependencies.furniture,
                onScanChanged: { _ in
                    // Don't touch `path`: replacing the pushed value would rebuild the detail
                    // screen and dismiss its export sheet. The detail view model keeps its own
                    // copy up to date; only the list rows (thumbnail, files) need a re-read.
                    viewModel.load()
                }
            )
        case .room:
            RoomDetailScreen(
                scan: scan,
                store: dependencies.scanStore,
                floorPlanStore: dependencies.floorPlanStore,
                settingsStore: dependencies.settingsStore,
                furniture: dependencies.furniture,
                assistant: dependencies.layoutAssistant,
                onScanChanged: { _ in viewModel.load() }
            )
        }
    }

    @ViewBuilder
    private var content: some View {
        if viewModel.isEmpty {
            ContentUnavailableView {
                Label(emptyTitle, systemImage: emptyIcon)
            } description: {
                Text(emptyMessage)
            } actions: {
                Button("New scan") { startNewScan() }
                    .buttonStyle(.borderedProminent)
                sampleApartmentButton
            }
        } else {
            List {
                ForEach(viewModel.scans) { scan in
                    row(for: scan)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = scan }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = scan }
                            Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                                .tint(.orange)
                        }
                }
            }
        }
    }

    private func row(for scan: ScanMeta) -> some View {
        NavigationLink(value: scan) {
            ScanRow(scan: scan, thumbnailURL: viewModel.thumbnailURL(for: scan))
        }
    }

    /// DEBUG only, Rooms tab only: the bundled sample apartment as a room scan.
    @ViewBuilder
    private var sampleApartmentButton: some View {
        #if DEBUG
        if viewModel.kind == .room {
            Button("Load sample apartment") { loadSampleApartment() }
                .buttonStyle(.bordered)
        }
        #endif
    }

    #if DEBUG
    /// The sample is offered in the toolbar and in the empty state; a second tap while the
    /// first load is still running must not create a second scan.
    private func loadSampleApartment() {
        guard !isLoadingSample else { return }
        isLoadingSample = true
        Task {
            defer { isLoadingSample = false }
            if let meta = await viewModel.addSampleApartment(floorPlanStore: dependencies.floorPlanStore) {
                path.append(meta)
            }
        }
    }
    #endif

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("New scan", systemImage: "plus") { startNewScan() }
        }
        #if DEBUG
        ToolbarItem(placement: .secondaryAction) {
            Button("Add sample scan (debug)", systemImage: "ladybug") { viewModel.addSampleScan() }
        }
        if viewModel.kind == .room {
            ToolbarItem(placement: .secondaryAction) {
                Button("Load sample apartment", systemImage: "building.2") { loadSampleApartment() }
            }
        }
        #endif
    }

    /// Supported devices run the capture flow of their tab; everything else explains why it can't.
    private func startNewScan() {
        switch viewModel.kind {
        case .object where dependencies.captureCapabilities.supportsObjectCapture:
            showingObjectFlow = true
        case .room where dependencies.captureCapabilities.supportsRoomCapture:
            showingRoomFlow = true
        default:
            showingCaptureInfo = true
        }
    }

    /// The setter is deliberately a no-op: SwiftUI may reset `isPresented` *before*
    /// running the tapped button's action, which would clear the rename target and
    /// make "Save" silently do nothing. The Save/Cancel actions clear the state themselves.
    private var renameBinding: Binding<Bool> {
        Binding(
            get: { viewModel.renameTarget != nil },
            set: { _ in }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    private func deleteMessage(for scan: ScanMeta) -> String {
        switch scan.kind {
        case .object: "\"\(scan.name)\" will be deleted, including its photos and 3D model. This can't be undone."
        case .room: "\"\(scan.name)\" will be deleted, including its 3D model and floor plan. This can't be undone."
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.dismissError() } }
        )
    }

    private var title: String {
        switch viewModel.kind {
        case .object: "Objects"
        case .room: "Rooms"
        }
    }

    private var emptyTitle: String {
        switch viewModel.kind {
        case .object: "No object scans yet"
        case .room: "No room scans yet"
        }
    }

    private var emptyIcon: String {
        switch viewModel.kind {
        case .object: "cube.transparent"
        case .room: "square.split.bottomrightquarter"
        }
    }

    private var emptyMessage: String {
        switch viewModel.kind {
        case .object: "Scan an object with Object Capture and export it as STL or OBJ for 3D printing."
        case .room: "Scan a room or a whole apartment with RoomPlan, then view it as a 2D plan or in 3D."
        }
    }
}

#Preview("With scans") {
    let deps = AppDependencies.preview(scans: [.object: ["Mug", "Vase"]])
    return ScanListScreen(
        viewModel: ScanListViewModel(kind: .object, store: deps.scanStore),
        dependencies: deps
    )
}

#Preview("Empty") {
    let deps = AppDependencies.preview()
    return ScanListScreen(
        viewModel: ScanListViewModel(kind: .room, store: deps.scanStore),
        dependencies: deps
    )
}
