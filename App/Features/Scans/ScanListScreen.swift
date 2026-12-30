import SwiftUI
import ScanSpaceKit

/// Shared list screen for the Objects and Rooms tabs.
///
/// Object rows push `ObjectDetailScreen` and room rows push `RoomDetailScreen` onto this screen's own
/// `NavigationStack`. "New scan" opens the full-screen object or room capture flow on a supported
/// device and the availability sheet on unsupported ones. Debug builds can add the sample apartment
/// to the Rooms tab, which makes the room screens usable in the Simulator.
///
/// Phase 7: the list is read off the main actor (`refresh()`), the first frame shows a busy box
/// until it arrived, rows are Equatable and take their thumbnails from `ThumbnailPipeline`.
struct ScanListScreen: View {
    @Bindable var viewModel: ScanListViewModel
    let dependencies: AppDependencies
    /// "Export this scan…" (Phase 10).
    let backup: BackupViewModel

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
                .retroScreen(.desktop)
                .navigationTitle(title)
                .toolbar { toolbar }
                .navigationDestination(for: ScanMeta.self) { scan in
                    detailScreen(for: scan)
                }
                // Reads the list off the main actor; also runs again when the screen comes back.
                .task { await viewModel.refresh() }
                // Files may have been changed in the Files app while we were in the background.
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { refreshInBackground() }
                }
                .refreshable { await viewModel.refresh(force: true) }
                .retroDialog(isPresented: renameBinding) {
                    RenameScanDialog(viewModel: viewModel)
                }
                .retroMessageBox(
                    "Delete this scan?",
                    isPresented: deleteBinding,
                    kind: .warning,
                    message: pendingDelete.map(deleteMessage(for:)),
                    actions: deleteActions
                )
                .retroMessageBox(
                    "Something went wrong",
                    isPresented: errorBinding,
                    kind: .error,
                    message: viewModel.errorMessage,
                    actions: [RetroMessageBoxAction("OK", role: .defaultAction) { viewModel.dismissError() }]
                )
                .sheet(isPresented: $showingCaptureInfo) {
                    CaptureAvailabilityView(kind: viewModel.kind)
                        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium])
                }
                .fullScreenCover(isPresented: $showingObjectFlow, onDismiss: { pushPendingScan() }) {
                    NewObjectScanFlow(store: dependencies.scanStore) { meta in
                        pendingPush = meta
                        showingObjectFlow = false
                        refreshInBackground()
                    }
                }
                .fullScreenCover(isPresented: $showingRoomFlow, onDismiss: { pushPendingScan() }) {
                    RoomCaptureScreen(
                        store: dependencies.scanStore,
                        floorPlanStore: dependencies.floorPlanStore
                    ) { meta in
                        pendingPush = meta
                        showingRoomFlow = false
                        refreshInBackground()
                    }
                }
        }
        // White tint for the bar's own controls (Phase 7.1).
        .retroNavigationContainer()
        // Only the exports this list started; the other list and Settings present theirs.
        .backupExportPresenter(backup) { scope in
            if case .scan(_, let kind) = scope { return kind == viewModel.kind }
            return false
        }
    }

    /// Runs after a capture cover is gone, so the push lands on a stable stack.
    private func pushPendingScan() {
        if let scan = pendingPush {
            pendingPush = nil
            path.append(scan)
        }
    }

    private func refreshInBackground() {
        Task { await viewModel.refresh() }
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
                    refreshInBackground()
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
                finishesStore: dependencies.finishesStore,
                planEditStore: dependencies.planEditStore,
                onScanChanged: { _ in refreshInBackground() }
            )
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if !viewModel.hasLoaded {
            // First frame: nothing is read on the main actor, so the screen appears at once.
            RetroBusyView("Loading…")
        } else if viewModel.isEmpty {
            RetroEmptyState(emptyTitle, message: emptyMessage) {
                VStack(spacing: RetroMetrics.spacing) {
                    Button("New Scan") { startNewScan() }
                        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                    sampleApartmentButton
                }
            }
        } else {
            VStack(spacing: 0) {
                scanList
                RetroStatusBar {
                    RetroStatusCell(ScanListStatusText.text(count: viewModel.scans.count, kind: viewModel.kind))
                }
            }
        }
    }

    private var scanList: some View {
        List {
            ForEach(viewModel.scans) { scan in
                row(for: scan)
                    .retroListRow()
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                        Button("Export this scan…", systemImage: "square.and.arrow.up") {
                            backup.startExport(.scan(id: scan.id, kind: scan.kind))
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = scan }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = scan }
                        Button("Rename", systemImage: "pencil") { viewModel.beginRename(scan) }
                            .tint(RetroColor.accent)
                    }
            }
        }
        .retroListBox()
        .padding(RetroMetrics.insetPadding)
    }

    private func row(for scan: ScanMeta) -> some View {
        NavigationLink(value: scan) {
            ScanRow(scan: scan, thumbnailURL: viewModel.thumbnailURL(for: scan))
                .equatable()
        }
    }

    /// DEBUG only, Rooms tab only: the bundled sample apartment as a room scan.
    @ViewBuilder
    private var sampleApartmentButton: some View {
        #if DEBUG
        if viewModel.kind == .room {
            Button("Load Sample Apartment") { loadSampleApartment() }
                .buttonStyle(.retro(.normal, fillsWidth: true))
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
            RetroBarButton(systemImage: "plus", label: "New Scan") { startNewScan() }
        }
        // NOTE: the debug-only secondary actions collapse into the system overflow menu, whose
        // items are system menu rows (not drawn in the bar), so they stay plain Buttons.
        #if DEBUG
        ToolbarItem(placement: .secondaryAction) {
            Button("Add Sample Scan (Debug)", systemImage: "ladybug") { viewModel.addSampleScan() }
        }
        if viewModel.kind == .room {
            ToolbarItem(placement: .secondaryAction) {
                Button("Load Sample Apartment", systemImage: "building.2") { loadSampleApartment() }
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

    // MARK: Dialogs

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

    /// Built from the scan waiting for confirmation, so the buttons act on that scan even
    /// after `pendingDelete` was cleared by the dismissal.
    private var deleteActions: [RetroMessageBoxAction] {
        guard let scan = pendingDelete else { return [] }
        return [
            RetroMessageBoxAction("Delete", role: .destructive) {
                Task { await viewModel.remove(scan) }
            },
            RetroMessageBoxAction("Cancel", role: .cancel),
        ]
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

    // MARK: Texts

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

    private var emptyMessage: String {
        switch viewModel.kind {
        case .object: "Scan an object with Object Capture and export it as STL or OBJ for 3D printing."
        case .room: "Scan a room or a whole apartment with RoomPlan, then view it as a 2D plan or in 3D."
        }
    }
}

/// The "N objects" / "N rooms" text of the status bar.
enum ScanListStatusText {
    static func text(count: Int, kind: ScanKind) -> String {
        let noun = switch kind {
        case .object: count == 1 ? "object" : "objects"
        case .room: count == 1 ? "room" : "rooms"
        }
        return "\(count) \(noun)"
    }
}

/// The rename dialog: a window with a text field. Save stays disabled for an invalid name.
private struct RenameScanDialog: View {
    @Bindable var viewModel: ScanListViewModel

    var body: some View {
        // A scroll view keeps the field and the buttons reachable above the keyboard and at
        // large text sizes; dragging the content dismisses the keyboard.
        ScrollView {
            RetroWindow("Rename", onClose: { viewModel.cancelRename() }) {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    TextField("Name", text: $viewModel.renameDraft)
                        .retroTextField()
                        .submitLabel(.done)
                        .onSubmit {
                            if viewModel.canCommitRename { viewModel.commitRename() }
                        }
                    CaptureButtonRow {
                        Button("Save") { viewModel.commitRename() }
                            .buttonStyle(.retro(.defaultAction, fillsWidth: true))
                            .disabled(!viewModel.canCommitRename)
                        Button("Cancel") { viewModel.cancelRename() }
                            .buttonStyle(.retro(.normal, fillsWidth: true))
                    }
                }
            }
            .frame(maxWidth: RetroMetrics.dialogMaxWidth)
            .padding(RetroMetrics.screenMargin)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center)
        .scrollDismissesKeyboard(.interactively)
    }
}

#Preview("With scans") {
    let deps = AppDependencies.preview(scans: [.object: ["Mug", "Vase"]])
    return ScanListScreen(
        viewModel: ScanListViewModel(kind: .object, store: deps.scanStore),
        dependencies: deps,
        backup: BackupViewModel(exporter: deps.backupExporter, importer: deps.backupImporter)
    )
}

#Preview("Empty") {
    let deps = AppDependencies.preview()
    return ScanListScreen(
        viewModel: ScanListViewModel(kind: .room, store: deps.scanStore),
        dependencies: deps,
        backup: BackupViewModel(exporter: deps.backupExporter, importer: deps.backupImporter)
    )
}
