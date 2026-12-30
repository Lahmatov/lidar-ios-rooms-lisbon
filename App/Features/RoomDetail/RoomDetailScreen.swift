import SwiftUI
import ScanSpaceKit

/// Detail page of a room scan: 2D plan or 3D view of the floor plan with the manual layout
/// editor (named layouts, catalog furniture placed, moved and turned on the plan, IKEA total),
/// room areas, RoomPlan's detected furniture (can be added to "My furniture"), a switch to
/// hide the scanned furniture and, when RoomPlan's own model exists, a viewer for it.
///
/// Phase 9: the plan can be corrected in the 2D tab ("Edit Plan", `App/Features/PlanEdit`).
/// A finished edit goes `PlanEditorViewModel` -> `RoomDetailViewModel.planEditDidCommit` ->
/// `handOverPlan()`, which gives the new plan to the furniture and the finishes.
///
/// Pushed inside the caller's `NavigationStack`; it has none of its own.
///
/// Phase 7: the screen is split into small views that each read only what they show (the
/// tab strip, the viewer, the list rows, the status bar, the feedback presenter). This
/// body reads the load state, the scan name and the length unit; a status message, a
/// validation report or a new selection never re-evaluates it, the plan or the lists.
/// The list is a `List` with stable ids. The 3D subtree exists only while the 3D tab is
/// selected.
struct RoomDetailScreen: View {
    private let onScanChanged: @MainActor (ScanMeta) -> Void
    private let store: any ScanStoring
    private let settingsStore: any SettingsStore
    private let furniture: FurnitureServices
    private let assistant: any LayoutAssistantServing
    private let finishesStore: any FinishesStoring
    private let planEditStore: any PlanEditStoring

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never loaded.
    @State private var viewModel: RoomDetailViewModel
    /// Made once the floor plan is loaded (it needs the plan).
    @State private var layoutEditor: LayoutEditorViewModel?
    /// Made together with `layoutEditor` (it works on the editor's layout).
    @State private var assistantModel: LayoutAssistantViewModel?
    @State private var showingAssistant = false
    @State private var showingCatalogPicker = false
    @State private var showingLayoutManager = false
    @State private var showingScannedModel = false
    /// Goes up after every catalog re-read (see `FloorPlan3DView.catalogRevision`).
    @State private var catalogRevision = 0
    /// Made once the floor plan is loaded; the 3D view shows its finishes.
    @State private var finishes: FinishesEditorViewModel?
    /// Made once the floor plan is loaded; edits it.
    @State private var planEditor: PlanEditorViewModel?
    @State private var planEditLinks = RoomPlanEditLinks()
    @State private var showingFinishes = false
    @State private var showingEstimate = false
    @State private var showingARTryOn = false

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        settingsStore: any SettingsStore,
        furniture: FurnitureServices,
        assistant: any LayoutAssistantServing,
        finishesStore: any FinishesStoring,
        planEditStore: any PlanEditStoring,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.onScanChanged = onScanChanged
        self.store = store
        self.settingsStore = settingsStore
        self.furniture = furniture
        self.assistant = assistant
        self.finishesStore = finishesStore
        self.planEditStore = planEditStore
        _viewModel = State(initialValue: RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlanStore,
            planEditStore: planEditStore,
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        content
            .retroScreen()
            .navigationTitle(viewModel.scan.name)
            .modifier(UnsavedDraftLeaveGuard(editor: layoutEditor))
            .background {
                if let editor = layoutEditor {
                    // The editor's status announcements and error box, in a view of their own.
                    RoomEditorFeedback(editor: editor, isErrorSuppressed: isErrorSuppressed)
                    // The question about a draft that was autosaved before the app closed.
                    RoomDraftRestorePrompt(editor: editor, isSuppressed: isErrorSuppressed)
                }
                if let planEditor {
                    // The plan editor's announcements and questions.
                    PlanEditFeedback(model: planEditor)
                }
            }
            .task { await viewModel.load() }
            // The newest draft is written when the app leaves the foreground and when this
            // screen goes away. The flush only enqueues the write (it runs within
            // milliseconds, long before the system suspends the app); if the process is
            // killed before that, only the edits of the last autosave window are lost.
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { flushEdits() }
            }
            .onDisappear { flushEdits() }
            .onAppear {
                applyValidatorSettings()
                planEditor?.refreshSettings()
                // Items may have been changed in the Catalog tab meanwhile; the first
                // appearance has no editor yet and loads the catalog itself.
                if layoutEditor?.hasLoaded == true { reloadCatalog() }
            }
            .task(id: viewModel.current) { configurePlanEditor() }
            .task(id: viewModel.plan) {
                handOverPlan()
                await configureLayoutEditor()
            }
            .task(id: viewModel.plan) { await configureFinishes() }
            .modifier(RoomFinishesDestinations(
                model: finishes,
                scanName: viewModel.scan.name,
                plan: viewModel.plan,
                scannedPlan: viewModel.isPlanChangedFromScan ? viewModel.current?.scanned : nil,
                showsEditor: $showingFinishes,
                showsEstimate: $showingEstimate,
                furniture: { FinishEstimator.furnitureInputs(for: layoutEditor?.resolution.placements ?? []) },
                settingsStore: settingsStore
            ))
            .modifier(RoomARTryOnCover(
                isPresented: $showingARTryOn,
                plan: viewModel.plan,
                editor: layoutEditor,
                unit: viewModel.lengthUnit,
                furniture: furniture,
                settingsStore: settingsStore,
                onDismiss: { reloadCatalog() }
            ))
            .onChange(of: viewModel.lengthUnit) { _, unit in
                layoutEditor?.lengthUnit = unit
                planEditor?.refreshSettings()
            }
            .sheet(isPresented: $showingCatalogPicker, onDismiss: { reloadCatalog() }) {
                CatalogPickerSheet(furniture: furniture, settingsStore: settingsStore) { item in
                    guard let editor = layoutEditor else { return }
                    Task { await editor.add(item) }
                }
            }
            .sheet(isPresented: $showingAssistant, onDismiss: { assistantModel?.cancel() }) {
                if let model = assistantModel, let plan = viewModel.plan {
                    LayoutAssistantSheet(
                        model: model,
                        plan: plan,
                        unit: viewModel.lengthUnit,
                        catalogDirectory: furniture.catalogStore.catalogDirectory,
                        scanName: viewModel.scan.name
                    )
                }
            }
            .sheet(isPresented: $showingLayoutManager) {
                if let editor = layoutEditor {
                    LayoutManagerSheet(viewModel: editor)
                }
            }
            .navigationDestination(isPresented: $showingScannedModel) {
                if let url = viewModel.scannedModelURL {
                    ScannedRoomModelScreen(url: url, name: viewModel.scan.name)
                }
            }
    }

    /// A sheet shows its own errors (the manager) or none of the editor's (the picker, the
    /// assistant's chat reports them); the box waits until the sheet is closed, or the AR
    /// try-on, which covers the screen.
    private var isErrorSuppressed: Bool {
        showingLayoutManager || showingCatalogPicker || showingAssistant || showingARTryOn
    }

    /// The try-on covers the screen for minutes, so nothing unsaved waits behind it.
    private func openARTryOn() {
        flushEdits()
        showingARTryOn = true
    }

    /// Writes what is not saved yet: the app leaves the foreground or this screen goes away.
    private func flushEdits() {
        layoutEditor?.flushDraftAutosave()
        finishes?.flush()
        planEditor?.flush()
    }

    // MARK: Plan editor

    /// Creates the plan editor for the loaded plan, or hands it a re-read one. After an
    /// edit of its own both already hold the same plan and nothing happens. Viewing never
    /// writes `plan-edit.json`.
    private func configurePlanEditor() {
        guard let current = viewModel.current else { return }
        if let planEditor {
            guard planEditor.current != current else { return }
            planEditor.currentDidReload(current)
            // Unsaved edits win over what was read from disk; show them again.
            if planEditor.current != current { viewModel.planEditDidCommit(planEditor.current) }
            return
        }
        let roomViewModel = viewModel
        let links = planEditLinks
        let onScanChanged = self.onScanChanged
        planEditor = PlanEditorViewModel(
            scan: viewModel.scan,
            current: current,
            store: store,
            planEditStore: planEditStore,
            settingsStore: settingsStore,
            locale: locale,
            onPlanCommitted: { roomViewModel.planEditDidCommit($0) },
            // The finishes model is made later than this one, so it is looked up per call.
            onFinishChanges: { links.finishes?.applyPlanEdit($0) },
            onScanChanged: { meta in
                roomViewModel.scanDidChange(meta)
                onScanChanged(meta)
            }
        )
    }

    /// Gives a committed or re-read plan to the models that work on it. Both ignore the
    /// plan they already have. The 3D view and the list read it from `viewModel`.
    private func handOverPlan() {
        guard let plan = viewModel.plan, layoutEditor != nil || finishes != nil else { return }
        PerformanceMonitor.shared.measure(.planEditPropagate) {
            layoutEditor?.planDidChange(plan)
            finishes?.planDidChange(plan)
        }
    }

    // MARK: Layout editor

    /// Creates the editor for the loaded plan and loads its layouts. A later plan reaches it
    /// through `handOverPlan()`. Viewing never writes a layout file.
    private func configureLayoutEditor() async {
        guard let plan = viewModel.plan, layoutEditor == nil else { return }
        let roomViewModel = viewModel
        let onScanChanged = self.onScanChanged
        let editor = LayoutEditorViewModel(
            scan: viewModel.scan,
            plan: plan,
            store: store,
            furniture: furniture,
            locale: locale,
            lengthUnit: viewModel.lengthUnit,
            onScanChanged: { meta in
                roomViewModel.scanDidChange(meta)
                onScanChanged(meta)
            },
            // Phase 7.1: the snapping choices are remembered in the settings.
            settingsStore: settingsStore
        )
        editor.validatorSettings = settingsStore.load().layoutValidator
        layoutEditor = editor
        assistantModel = LayoutAssistantViewModel(
            editor: editor,
            assistant: assistant,
            settingsStore: settingsStore,
            locale: locale
        )
        await editor.load()
    }

    /// Creates the finishes model for the loaded plan; a later plan reaches it through
    /// `handOverPlan()`. Viewing never writes `finishes.json`.
    private func configureFinishes() async {
        guard let plan = viewModel.plan else { return }
        if let finishes {
            await finishes.load()
            return
        }
        let roomViewModel = viewModel
        let onScanChanged = self.onScanChanged
        let model = FinishesEditorViewModel(
            scan: viewModel.scan,
            plan: plan,
            store: store,
            finishesStore: finishesStore,
            settingsStore: settingsStore,
            locale: locale,
            onScanChanged: { meta in
                roomViewModel.scanDidChange(meta)
                onScanChanged(meta)
            }
        )
        finishes = model
        planEditLinks.finishes = model
        await model.load()
    }

    /// The Settings may have changed the validator's limits since the editor was made.
    private func applyValidatorSettings() {
        layoutEditor?.validatorSettings = settingsStore.load().layoutValidator
    }

    /// The picker or the Catalog tab may have added, edited or deleted catalog items, or
    /// replaced an item's attached model.
    private func reloadCatalog() {
        guard let editor = layoutEditor else { return }
        Task {
            await editor.reloadCatalog()
            catalogRevision += 1
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            RetroBusyView("Loading floor plan…")

        case .loaded(let plan):
            RoomLoadedContent(
                plan: plan,
                viewModel: viewModel,
                editor: layoutEditor,
                planEditor: planEditor,
                finishes: finishes,
                isAssistantAvailable: assistantModel != nil,
                catalogDirectory: furniture.catalogStore.catalogDirectory,
                catalogRevision: catalogRevision,
                actions: RoomDetailActions(
                    manageLayouts: { showingLayoutManager = true },
                    openAssistant: { showingAssistant = true },
                    addFurniture: { showingCatalogPicker = true },
                    viewScannedModel: { showingScannedModel = true },
                    openFinishes: { showingFinishes = true },
                    openEstimate: { showingEstimate = true },
                    openARTryOn: { openARTryOn() }
                )
            )

        case .missing(let hasScanFiles):
            RetroEmptyState(
                "No floor plan yet",
                message: hasScanFiles
                    ? "The scan's files are saved, but its floor plan is missing. Scan the room again to get a plan."
                    : "This scan has no floor plan. Start a new room scan to capture one."
            )

        case .failed(let message):
            RetroEmptyState("Can't open the floor plan", message: message, kind: .error) {
                Button("Try Again") { Task { await viewModel.load() } }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

/// Lets the plan editor's callbacks reach the finishes model, which is made after it. Weak:
/// the screen owns both models.
@MainActor
private final class RoomPlanEditLinks {
    weak var finishes: FinishesEditorViewModel?
}

/// Presents the AR try-on over the room screen (Phase 10). A full-screen cover, like the
/// two capture flows, so only one of them can use the camera. The picker inside it may have
/// changed the catalog, so `onDismiss` re-reads it.
private struct RoomARTryOnCover: ViewModifier {
    @Binding var isPresented: Bool
    let plan: FloorPlan?
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let furniture: FurnitureServices
    let settingsStore: any SettingsStore
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isPresented, onDismiss: onDismiss) {
            if let plan {
                ARTryOnScreen(
                    plan: plan, editor: editor, unit: unit, furniture: furniture, settingsStore: settingsStore
                )
            }
        }
    }
}

// MARK: - Previews

#Preview("Missing floor plan") {
    NavigationStack {
        RoomDetailScreen(
            scan: ScanMeta(id: UUID(), kind: .room, name: "Living room", createdAt: .now),
            store: AppDependencies.preview().scanStore,
            floorPlanStore: FloorPlanFileStore(),
            settingsStore: InMemorySettingsStore(),
            furniture: AppDependencies.preview().furniture,
            assistant: AppDependencies.preview().layoutAssistant,
            finishesStore: InMemoryFinishesStore(),
            planEditStore: InMemoryPlanEditStore()
        )
    }
    .retroNavigationContainer()
}

#Preview("Loaded") {
    let deps = AppDependencies.preview()
    let meta = try? deps.scanStore.create(kind: .room, name: "Studio")
    if let meta {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3),
        ]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(name: "Studio", polygon: corners)],
            walls: (0..<4).map { index in
                FloorPlan.Wall(
                    id: UUID(),
                    roomID: nil,
                    start: corners[index],
                    end: corners[(index + 1) % 4],
                    thickness: 0.1,
                    height: 2.5
                )
            }
        )
        _ = try? deps.floorPlanStore.saveFloorPlan(plan, inScanFolder: deps.scanStore.folderURL(id: meta.id, kind: .room))
    }
    return NavigationStack {
        if let meta {
            RoomDetailScreen(
                scan: meta,
                store: deps.scanStore,
                floorPlanStore: deps.floorPlanStore,
                settingsStore: deps.settingsStore,
                furniture: AppDependencies.preview().furniture,
                assistant: deps.layoutAssistant,
                finishesStore: deps.finishesStore,
                planEditStore: deps.planEditStore
            )
        }
    }
    .retroNavigationContainer()
}
