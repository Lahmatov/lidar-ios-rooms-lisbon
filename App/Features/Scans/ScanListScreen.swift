import SwiftUI
import ScanSpaceKit

/// Shared list screen for the Objects and Rooms tabs.
///
/// Object rows push `ObjectDetailScreen` onto this screen's own `NavigationStack`; room rows are
/// not linked yet (Phase 3). "New scan" opens the full-screen object flow on a supported device and
/// the availability sheet on unsupported ones. The Rooms tab offers no "New scan" until room
/// capture exists, so its main action never leads to a dead end.
struct ScanListScreen: View {
    @Bindable var viewModel: ScanListViewModel
    let dependencies: AppDependencies

    /// Detail screens pushed for object scans. `ScanMeta` is `Hashable`, so it is the navigation value.
    @State private var path: [ScanMeta] = []
    @State private var showingCaptureInfo = false
    @State private var showingObjectFlow = false
    /// Scan finished in the object flow, to push once the full-screen cover has fully dismissed.
    /// Pushing in the same update as the dismissal can be dropped by UIKit.
    @State private var pendingPush: ScanMeta?
    /// Scan waiting for the user to confirm deletion.
    @State private var pendingDelete: ScanMeta?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
                        onScanChanged: { _ in
                            // Don't touch `path`: replacing the pushed value would rebuild the detail
                            // screen and dismiss its export sheet. The detail view model keeps its own
                            // copy up to date; only the list rows (thumbnail, files) need a re-read.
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
                    CaptureAvailabilityView(
                        kind: viewModel.kind,
                        isSupported: dependencies.captureCapabilities.isSupported(viewModel.kind)
                    )
                    .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium])
                }
                .fullScreenCover(isPresented: $showingObjectFlow, onDismiss: {
                    // Runs after the cover is gone, so the push lands on a stable stack.
                    if let scan = pendingPush {
                        pendingPush = nil
                        path.append(scan)
                    }
                }) {
                    NewObjectScanFlow(store: dependencies.scanStore) { meta in
                        pendingPush = meta
                        showingObjectFlow = false
                        viewModel.load()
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
                if canStartNewScan {
                    Button("New scan") { startNewScan() }
                        .buttonStyle(.borderedProminent)
                }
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
        if canStartNewScan {
            ToolbarItem(placement: .primaryAction) {
                Button("New scan", systemImage: "plus") { startNewScan() }
            }
        }
        #if DEBUG
        ToolbarItem(placement: .secondaryAction) {
            Button("Add sample scan (debug)", systemImage: "ladybug") { viewModel.addSampleScan() }
        }
        #endif
    }

    /// Room capture isn't built yet, so the Rooms tab has nothing to start.
    private var canStartNewScan: Bool { viewModel.kind == .object }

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

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )
    }

    private func deleteMessage(for scan: ScanMeta) -> String {
        switch scan.kind {
        case .object: "\"\(scan.name)\" will be deleted, including its photos and 3D model. This can't be undone."
        case .room: "\"\(scan.name)\" will be deleted. This can't be undone."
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
        case .room: "Room scanning with RoomPlan is coming in a future update. You'll be able to plan furniture layouts in 2D and 3D."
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
