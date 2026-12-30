import SwiftUI
import ScanSpaceKit

/// Detail page of a room scan: 2D plan or 3D view of the floor plan with the manual layout
/// editor (named layouts, catalog furniture placed, moved and turned on the plan, IKEA total),
/// room areas, RoomPlan's detected furniture (can be added to "My furniture"), a switch to
/// hide the scanned furniture and, when RoomPlan's own model exists, a viewer for it.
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
    @State private var showingFinishes = false
    @State private var showingEstimate = false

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
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.onScanChanged = onScanChanged
        self.store = store
        self.settingsStore = settingsStore
        self.furniture = furniture
        self.assistant = assistant
        self.finishesStore = finishesStore
        _viewModel = State(initialValue: RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlanStore,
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
            }
            .task { await viewModel.load() }
            // The newest draft is written when the app leaves the foreground and when this
            // screen goes away. The flush only enqueues the write (it runs within
            // milliseconds, long before the system suspends the app); if the process is
            // killed before that, only the edits of the last autosave window are lost.
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    layoutEditor?.flushDraftAutosave()
                    finishes?.flush()
                }
            }
            .onDisappear {
                layoutEditor?.flushDraftAutosave()
                finishes?.flush()
            }
            .onAppear {
                applyValidatorSettings()
                // Items may have been changed in the Catalog tab meanwhile; the first
                // appearance has no editor yet and loads the catalog itself.
                if layoutEditor?.hasLoaded == true { reloadCatalog() }
            }
            .task(id: viewModel.plan) { await configureLayoutEditor() }
            .task(id: viewModel.plan) { await configureFinishes() }
            .modifier(RoomFinishesDestinations(
                model: finishes,
                scanName: viewModel.scan.name,
                plan: viewModel.plan,
                showsEditor: $showingFinishes,
                showsEstimate: $showingEstimate,
                furniture: { FinishEstimator.furnitureInputs(for: layoutEditor?.resolution.placements ?? []) },
                settingsStore: settingsStore
            ))
            .onChange(of: viewModel.lengthUnit) { _, unit in layoutEditor?.lengthUnit = unit }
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
    /// assistant's chat reports them); the box waits until the sheet is closed.
    private var isErrorSuppressed: Bool {
        showingLayoutManager || showingCatalogPicker || showingAssistant
    }

    // MARK: Layout editor

    /// Creates the editor for the loaded plan (and loads its layouts), or hands it a
    /// re-read plan. Viewing never writes a layout file.
    private func configureLayoutEditor() async {
        guard let plan = viewModel.plan else { return }
        if let editor = layoutEditor {
            editor.planDidChange(plan)
            return
        }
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

    /// Creates the finishes model for the loaded plan, or hands it a re-read plan. Viewing
    /// never writes `finishes.json`.
    private func configureFinishes() async {
        guard let plan = viewModel.plan else { return }
        if let finishes {
            finishes.planDidChange(plan)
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
                    openEstimate: { showingEstimate = true }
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

/// What the list's buttons open; set by the screen, which owns the sheets.
struct RoomDetailActions {
    let manageLayouts: () -> Void
    let openAssistant: () -> Void
    let addFurniture: () -> Void
    let viewScannedModel: () -> Void
    let openFinishes: () -> Void
    let openEstimate: () -> Void
}

// MARK: - Loaded

/// The tab strip, the viewer page, the list and the status bar of a loaded plan.
private struct RoomLoadedContent: View {
    let plan: FloorPlan
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let finishes: FinishesEditorViewModel?
    let isAssistantAvailable: Bool
    let catalogDirectory: URL?
    let catalogRevision: Int
    let actions: RoomDetailActions

    var body: some View {
        let mode = viewModel.viewMode
        VStack(spacing: 0) {
            RoomViewTabs(viewModel: viewModel)
                .padding(.horizontal, RetroMetrics.windowPadding)
                .padding(.top, RetroMetrics.windowPadding)
            RoomViewerPage(
                mode: mode,
                plan: plan,
                viewModel: viewModel,
                editor: editor,
                finishes: finishes,
                catalogDirectory: catalogDirectory,
                catalogRevision: catalogRevision
            )
            .padding(.horizontal, RetroMetrics.windowPadding)
            RoomDetailList(
                viewModel: viewModel,
                editor: editor,
                finishes: finishes,
                isAssistantAvailable: isAssistantAvailable,
                actions: actions
            )
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let editor {
                RoomStatusBar(editor: editor, showsProblems: mode == .plan2D)
            }
        }
    }
}

/// The 2D / 3D tabs. Reads only the view mode.
private struct RoomViewTabs: View {
    @Bindable var viewModel: RoomDetailViewModel

    var body: some View {
        RetroTabStrip(
            "View",
            selection: $viewModel.viewMode,
            tabs: RoomDetailViewModel.ViewMode.allCases.map { RetroTabItem($0.title, value: $0) }
        )
    }
}

/// The page under the tabs: the 2D plan with its toolbar, or the 3D view with its
/// control bar. Only the selected one exists.
private struct RoomViewerPage: View {
    let mode: RoomDetailViewModel.ViewMode
    let plan: FloorPlan
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let finishes: FinishesEditorViewModel?
    let catalogDirectory: URL?
    let catalogRevision: Int

    var body: some View {
        let scanName = viewModel.scan.name
        let roomsDescription = RoomDetailText.roomsDescription(viewModel.roomSummaries)
        let showsObjects = viewModel.showsObjects
        Group {
            switch mode {
            case .plan2D:
                RoomPlan2DPane(
                    plan: plan,
                    unit: viewModel.lengthUnit,
                    showsObjects: showsObjects,
                    scanName: scanName,
                    roomsDescription: roomsDescription,
                    editor: editor
                )
            case .model3D:
                // `.scene3DOpen` is recorded by `FloorPlanSceneView`, from creating the
                // view to the end of its first update.
                RoomScene3DPane(
                    plan: plan,
                    showsObjects: showsObjects,
                    scanName: scanName,
                    roomsDescription: roomsDescription,
                    catalogDirectory: catalogDirectory,
                    catalogRevision: catalogRevision,
                    editor: editor,
                    finishes: finishes
                )
            }
        }
        .padding(RetroMetrics.windowPadding + retroBorderWidth(.raised))
        .frame(maxWidth: .infinity)
        .retroBevel(.raised, fill: RetroColor.face)
    }
}

/// The plan drawing (white, in a sunken frame) with the editor's toolbar above it.
private struct RoomPlan2DPane: View {
    let plan: FloorPlan
    let unit: LengthUnit
    let showsObjects: Bool
    let scanName: String
    let roomsDescription: String
    let editor: LayoutEditorViewModel?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if let editor {
                LayoutPlanToolbarSlot(editor: editor)
            }
            // The drawing is one VoiceOver element (its per-wall children are hidden, the
            // Rooms list below reads every room with its area); the placed furniture on top
            // is one element per item with rotate, move and delete actions.
            FloorPlan2DView(
                plan: plan,
                unit: unit,
                showsObjects: showsObjects,
                planAccessibilityLabel: "2D plan of \(scanName)",
                planAccessibilityValue: roomsDescription
            )
            .planOverlay { transform in
                if let editor {
                    LayoutPlanEditorView(viewModel: editor, transform: transform)
                }
            }
            .retroSunkenFrame(fill: RetroColor.window)
            .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
            .accessibilityElement(children: .contain)
        }
    }
}

/// The plan toolbar, only while something is placed. Reads only that.
private struct LayoutPlanToolbarSlot: View {
    let editor: LayoutEditorViewModel

    var body: some View {
        if !editor.overlayPlacements.isEmpty {
            LayoutPlanToolbar(viewModel: editor)
        }
    }
}

/// The 3D view (desktop teal, in a sunken frame) with its control bar. Built when the 3D
/// tab is selected and dropped when it is left (the scene view then releases its scene).
private struct RoomScene3DPane: View {
    let plan: FloorPlan
    let showsObjects: Bool
    let scanName: String
    let roomsDescription: String
    let catalogDirectory: URL?
    let catalogRevision: Int
    let editor: LayoutEditorViewModel?
    let finishes: FinishesEditorViewModel?

    @State private var viewerRequest: ViewerCommandRequest?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let editor = self.editor
        VStack(spacing: RetroMetrics.spacing) {
            FloorPlan3DView(
                plan: plan,
                showsObjects: showsObjects,
                commandRequest: viewerRequest,
                placedFurniture: editor?.solids ?? [],
                catalogDirectory: catalogDirectory,
                catalogRevision: catalogRevision,
                interaction: editor?.interaction,
                selectedPlacementID: editor?.selectedPlacementID,
                onSelectPlacement: { id in editor?.select(placementID: id) },
                // The scene is one VoiceOver element; the camera and wall buttons drawn on
                // top of it stay separate elements.
                sceneAccessibility: FloorPlanSceneAccessibility(
                    label: "3D view of \(scanName)",
                    value: roomsDescription,
                    hint: "Swipe up or down to rotate the view. Use the buttons below to rotate or zoom.",
                    onAdjust: { direction in
                        switch direction {
                        case .increment: send(.rotateRight)
                        case .decrement: send(.rotateLeft)
                        @unknown default: break
                        }
                    }
                ),
                finishes: finishes?.sceneFinishes ?? .none
            )
            .retroSunkenFrame(fill: RetroColor.desktop)
            .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
            .accessibilityElement(children: .contain)
            ViewerControlBar { send($0) }
        }
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }
}

/// Everything under the viewer, as list rows with stable ids. Each row reads only what
/// it shows.
private struct RoomDetailList: View {
    let viewModel: RoomDetailViewModel
    let editor: LayoutEditorViewModel?
    let finishes: FinishesEditorViewModel?
    let isAssistantAvailable: Bool
    let actions: RoomDetailActions

    var body: some View {
        List {
            if let editor {
                RoomLayoutGroup(
                    editor: editor,
                    isAssistantAvailable: isAssistantAvailable,
                    onManageLayouts: actions.manageLayouts,
                    onOpenAssistant: actions.openAssistant
                )
                RoomArrangeGroup(editor: editor)
                RoomAddFurnitureGroup(editor: editor, onAddFurniture: actions.addFurniture)
                RoomPlacedItemsRows(editor: editor)
                RoomPriceGroup(editor: editor)
            }
            RoomHideFurnitureRow(viewModel: viewModel)
            if let editor {
                RoomDetectedFurnitureRows(editor: editor)
            }
            RoomAreasGroup(viewModel: viewModel)
            RoomFinishesGroup(model: finishes, onOpenFinishes: actions.openFinishes, onOpenEstimate: actions.openEstimate)
            RoomScannedModelRow(viewModel: viewModel, onOpen: actions.viewScannedModel)
            LayoutARPreviewPlaceholder()
                .roomDetailListRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(RetroColor.face)
        .environment(\.defaultMinListRowHeight, RetroMetrics.minimumHitTarget)
    }
}

/// VoiceOver announcements of the editor's status messages and the editor's error box.
/// The only views that read `statusMessage` and `errorMessage`.
private struct RoomEditorFeedback: View {
    let editor: LayoutEditorViewModel
    /// While a sheet is open the box waits (its presenter is under the sheet).
    let isErrorSuppressed: Bool

    var body: some View {
        let editor = self.editor
        let isErrorSuppressed = self.isErrorSuppressed
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: editor.statusMessage) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
            .retroMessageBox(
                "Layout",
                isPresented: Binding(
                    get: { editor.errorMessage != nil && !isErrorSuppressed },
                    set: { if !$0 { editor.dismissError() } }
                ),
                kind: .error,
                message: editor.errorMessage,
                actions: [RetroMessageBoxAction("OK", role: .defaultAction) { editor.dismissError() }]
            )
    }
}

/// "Restore unsaved AI proposal?": asked once after `load()` found a draft that was
/// autosaved before the app was closed. The only view that reads `pendingDraftRestore`.
/// Waits while a sheet or the editor's error box is up. Restore and Discard both answer
/// the question; the result is announced to VoiceOver.
private struct RoomDraftRestorePrompt: View {
    let editor: LayoutEditorViewModel
    /// A sheet is open (the box would be presented under it).
    let isSuppressed: Bool

    @State private var isShowing = false
    /// The count shown in the message, kept while the box goes away (the editor clears
    /// its draft as soon as the user answers).
    @State private var itemCount = 0

    var body: some View {
        let pending = editor.pendingDraftRestore
        let canShow = pending != nil && !isSuppressed && editor.errorMessage == nil
        let count = pending?.layout.placements.count ?? 0
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: canShow, initial: true) { _, show in
                if show { itemCount = count }
                if show != isShowing {
                    retroPerformInstantly { isShowing = show }
                }
            }
            .retroMessageBox(
                RoomDetailText.restoreDraftTitle,
                isPresented: $isShowing,
                kind: .question,
                message: RoomDetailText.restoreDraftMessage(itemCount: itemCount),
                actions: [
                    RetroMessageBoxAction(RoomDetailText.restoreDraftRestoreTitle, role: .defaultAction) { restore() },
                    RetroMessageBoxAction(RoomDetailText.restoreDraftDiscardTitle) { discard() },
                ]
            )
    }

    private func restore() {
        let editor = self.editor
        let count = itemCount
        Task { @MainActor in
            let restored = await editor.restorePendingDraft()
            let text = RoomDetailText.restoreDraftAnnouncement(restored: restored, itemCount: count)
            AccessibilityNotification.Announcement(text).post()
        }
    }

    private func discard() {
        let editor = self.editor
        Task { @MainActor in await editor.discardPendingDraft() }
    }
}

private extension View {
    /// Same sizing as the object viewer: a share of the container height, smaller for large text.
    func viewerFrame(compact: Bool) -> some View {
        containerRelativeFrame(.vertical) { length, _ in
            length * (compact ? 0.35 : 0.5)
        }
    }
}

/// RoomPlan's own `room.usdz`, shown with the shared 3D viewer.
private struct ScannedRoomModelScreen: View {
    let url: URL
    let name: String

    @State private var viewerRequest: ViewerCommandRequest?
    @State private var viewerError: String?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ModelViewer(
                    source: .usdz(url),
                    commandRequest: viewerRequest,
                    onLoadFailed: { viewerError = $0 }
                )
                if let viewerError {
                    RetroEmptyState("Can't show the model", message: viewerError, kind: .error)
                        .background(RetroColor.desktop)
                }
            }
            .retroSunkenFrame(fill: RetroColor.desktop)
            .padding(RetroMetrics.windowPadding)
            .frame(maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Scanned 3D model of \(name)")
            .accessibilityValue(viewerError ?? "")
            .accessibilityHint("Swipe up or down to rotate the model. Use the buttons below to rotate or zoom.")
            .accessibilityAddTraits(.isImage)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: send(.rotateRight)
                case .decrement: send(.rotateLeft)
                @unknown default: break
                }
            }

            ViewerControlBar { send($0) }
        }
        .retroScreen()
        .navigationTitle("Scanned model")
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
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
            finishesStore: InMemoryFinishesStore()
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
                finishesStore: deps.finishesStore
            )
        }
    }
    .retroNavigationContainer()
}
