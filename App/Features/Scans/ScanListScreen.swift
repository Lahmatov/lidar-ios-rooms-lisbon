import SwiftUI
import ScanSpaceKit

/// Shared list screen for the Objects and Rooms tabs.
///
/// Object rows push `ObjectDetailScreen` onto this screen's own `NavigationStack`; room rows are
/// not linked yet (Phase 3). "New scan" opens the full-screen object flow on a supported device and
/// the availability sheet everywhere else.
struct ScanListScreen: View {
    @Bindable var viewModel: ScanListViewModel
    let dependencies: AppDependencies

    /// Detail screens pushed for object scans. `ScanMeta` is `Hashable`, so it is the navigation value.
    @State private var path: [ScanMeta] = []
    @State private var showingCaptureInfo = false
    @State private var showingObjectFlow = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack(path: $path) {
            content
                .navigationTitle(title)
                .toolbar { toolbar }
                .navigationDestination(for: ScanMeta.self) { scan in
                    ObjectDetailScreen(
                        scan: scan,
                        store: dependencies.scanStore,
                        settingsStore: dependencies.settingsStore,
                        onScanChanged: { updated in
                            // Keep the pushed value in sync, then re-read the list for the row thumbnail.
                            if let index = path.firstIndex(where: { $0.id == updated.id }) {
                                path[index] = updated
                            }
                            viewModel.load()
                        }
                    )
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
                .alert("Something went wrong", isPresented: errorBinding) {
                    Button("OK", role: .cancel) { viewModel.dismissError() }
                } message: {
                    Text(viewModel.errorMessage ?? "")
                }
                .sheet(isPresented: $showingCaptureInfo) {
                    CaptureAvailabilityView(
                        kind: viewModel.kind,
                        isSupported: dependencies.captureCapabilities.isSupported(viewModel.kind)
                    )
                    .presentationDetents([.medium])
                }
                .fullScreenCover(isPresented: $showingObjectFlow) {
                    NewObjectScanFlow(store: dependencies.scanStore) { meta in
                        showingObjectFlow = false
                        viewModel.load()
                        if let meta {
                            path.append(meta)
                        }
                    }
                }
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
            }
        } else {
            List {
                ForEach(viewModel.scans) { scan in
                    row(for: scan)
                        .contextMenu {
                            Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                            Button("Delete", systemImage: "trash", role: .destructive) { viewModel.delete(scan) }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) { viewModel.delete(scan) }
                            Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                                .tint(.orange)
                        }
                }
            }
        }
    }

    /// Object rows navigate to the detail screen; room rows stay static until Phase 3.
    @ViewBuilder
    private func row(for scan: ScanMeta) -> some View {
        if scan.kind == .object {
            NavigationLink(value: scan) {
                ScanRow(scan: scan, thumbnailURL: viewModel.thumbnailURL(for: scan))
            }
        } else {
            ScanRow(scan: scan, thumbnailURL: viewModel.thumbnailURL(for: scan))
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("New scan", systemImage: "plus") { startNewScan() }
        }
        #if DEBUG
        ToolbarItem(placement: .secondaryAction) {
            Button("Add sample scan (debug)", systemImage: "ladybug") { viewModel.addSampleScan() }
        }
        #endif
    }

    /// Object scans on a LiDAR device run the capture flow; everything else explains why it can't.
    private func startNewScan() {
        if viewModel.kind == .object && dependencies.captureCapabilities.supportsObjectCapture {
            showingObjectFlow = true
        } else {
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
        case .room: "Scan your rooms with RoomPlan, then plan furniture layouts in 2D and 3D."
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
