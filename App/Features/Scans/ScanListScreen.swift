import SwiftUI
import ScanSpaceKit

/// Shared list screen for the Objects and Rooms tabs.
struct ScanListScreen: View {
    @Bindable var viewModel: ScanListViewModel
    let capabilities: any CaptureCapabilityProviding

    @State private var showingCaptureInfo = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .toolbar { toolbar }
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
                        isSupported: capabilities.isSupported(viewModel.kind)
                    )
                    .presentationDetents([.medium])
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
                Button("New scan") { showingCaptureInfo = true }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                ForEach(viewModel.scans) { scan in
                    ScanRow(scan: scan, thumbnailURL: viewModel.thumbnailURL(for: scan))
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

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("New scan", systemImage: "plus") { showingCaptureInfo = true }
        }
        #if DEBUG
        ToolbarItem(placement: .secondaryAction) {
            Button("Add sample scan (debug)", systemImage: "ladybug") { viewModel.addSampleScan() }
        }
        #endif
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
        capabilities: deps.captureCapabilities
    )
}

#Preview("Empty") {
    let deps = AppDependencies.preview()
    return ScanListScreen(
        viewModel: ScanListViewModel(kind: .room, store: deps.scanStore),
        capabilities: deps.captureCapabilities
    )
}
