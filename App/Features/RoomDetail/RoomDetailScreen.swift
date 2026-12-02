import SwiftUI
import ScanSpaceKit

/// Detail page of a room scan: 2D plan or 3D view of the floor plan with the manual layout
/// editor (named layouts, catalog furniture placed, moved and turned on the plan, IKEA total),
/// room areas, RoomPlan's detected furniture (can be added to "My furniture"), a switch to
/// hide the scanned furniture and, when RoomPlan's own model exists, a viewer for it.
///
/// Pushed inside the caller's `NavigationStack`; it has none of its own.
struct RoomDetailScreen: View {
    private let onScanChanged: @MainActor (ScanMeta) -> Void
    private let store: any ScanStoring
    private let settingsStore: any SettingsStore
    private let furniture: FurnitureServices
    private let assistant: any LayoutAssistantServing

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never loaded.
    @State private var viewModel: RoomDetailViewModel
    /// Made once the floor plan is loaded (it needs the plan).
    @State private var layoutEditor: LayoutEditorViewModel?
    /// Made together with `layoutEditor` (it works on the editor's layout).
    @State private var assistantModel: LayoutAssistantViewModel?
    @State private var showingAssistant = false
    @State private var viewerRequest: ViewerCommandRequest?
    @State private var showingCatalogPicker = false
    @State private var showingLayoutManager = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        settingsStore: any SettingsStore,
        furniture: FurnitureServices,
        assistant: any LayoutAssistantServing,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.onScanChanged = onScanChanged
        self.store = store
        self.settingsStore = settingsStore
        self.furniture = furniture
        self.assistant = assistant
        _viewModel = State(initialValue: RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlanStore,
            settingsStore: settingsStore
        ))
    }

    var body: some View {
        content
            .navigationTitle(viewModel.scan.name)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(UnsavedDraftLeaveGuard(editor: layoutEditor))
            .task { await viewModel.load() }
            .onAppear { applyValidatorSettings() }
            .task(id: viewModel.plan) { await configureLayoutEditor() }
            .onChange(of: viewModel.lengthUnit) { _, unit in layoutEditor?.lengthUnit = unit }
            .onChange(of: layoutEditor?.statusMessage) { _, message in
                if let message { AccessibilityNotification.Announcement(message).post() }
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
            .alert(
                "Layout",
                isPresented: layoutErrorBinding,
                presenting: layoutEditor?.errorMessage
            ) { _ in
                Button("OK") { layoutEditor?.dismissError() }
            } message: { message in
                Text(message)
            }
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
            }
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

    /// The Settings may have changed the validator's limits since the editor was made.
    private func applyValidatorSettings() {
        layoutEditor?.validatorSettings = settingsStore.load().layoutValidator
    }

    /// The picker may have added or edited catalog items.
    private func reloadCatalog() {
        guard let editor = layoutEditor else { return }
        Task { await editor.reloadCatalog() }
    }

    /// The manager sheet shows its own alert while it is open.
    private var layoutErrorBinding: Binding<Bool> {
        Binding(
            get: { layoutEditor?.errorMessage != nil && !showingLayoutManager && !showingCatalogPicker },
            set: { if !$0 { layoutEditor?.dismissError() } }
        )
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .loading:
            ProgressView("Loading floor plan…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .loaded(let plan):
            loadedContent(plan)

        case .missing(let hasScanFiles):
            ContentUnavailableView {
                Label("No floor plan yet", systemImage: "square.split.bottomrightquarter")
            } description: {
                Text(hasScanFiles
                    ? "The scan's files are saved, but its floor plan is missing. Scan the room again to get a plan."
                    : "This scan has no floor plan. Start a new room scan to capture one.")
            }

        case .failed(let message):
            ContentUnavailableView {
                Label("Can't open the floor plan", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") { Task { await viewModel.load() } }
                    .buttonStyle(.bordered)
            }
        }
    }

    // MARK: Loaded

    private func loadedContent(_ plan: FloorPlan) -> some View {
        VStack(spacing: 0) {
            Picker("View", selection: $viewModel.viewMode) {
                ForEach(RoomDetailViewModel.ViewMode.allCases) { mode in
                    Text(LocalizedStringKey(mode.title)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if viewModel.viewMode == .plan2D, let editor = layoutEditor, !editor.resolution.placements.isEmpty {
                LayoutPlanToolbar(viewModel: editor)
            }
            viewer(plan)
            if viewModel.viewMode == .plan2D, let editor = layoutEditor {
                RoomLayoutProblemsLine(editor: editor)
            }
            if viewModel.viewMode == .model3D {
                ViewerControlBar { send($0) }
            }

            Form {
                if let editor = layoutEditor {
                    RoomLayoutPickerSection(
                        editor: editor,
                        isAssistantAvailable: assistantModel != nil,
                        onManageLayouts: { showingLayoutManager = true },
                        onOpenAssistant: { showingAssistant = true }
                    )
                    RoomArrangeSection(editor: editor)
                    RoomAddFurnitureSection(editor: editor, onAddFurniture: { showingCatalogPicker = true })
                    RoomPlacedItemsSection(editor: editor)
                    RoomPriceSection(editor: editor)
                }
                furnitureSection
                if let editor = layoutEditor {
                    RoomDetectedFurnitureSection(editor: editor)
                }
                RoomAreasSection(viewModel: viewModel)
                scannedModelSection
                Section {
                    LayoutARPreviewPlaceholder()
                }
            }
        }
    }

    @ViewBuilder
    private func viewer(_ plan: FloorPlan) -> some View {
        switch viewModel.viewMode {
        case .plan2D:
            // The drawing is one VoiceOver element (its per-wall children are hidden, the
            // Rooms list below reads every room with its area); the placed furniture on top
            // is one element per item with rotate, move and delete actions.
            FloorPlan2DView(
                plan: plan,
                unit: viewModel.lengthUnit,
                showsObjects: viewModel.showsObjects,
                planAccessibilityLabel: "2D plan of \(viewModel.scan.name)",
                planAccessibilityValue: roomsDescription
            )
            .planOverlay { transform in
                if let editor = layoutEditor {
                    LayoutPlanEditorView(viewModel: editor, transform: transform)
                }
            }
            .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
            .accessibilityElement(children: .contain)

        case .model3D:
            FloorPlan3DView(
                plan: plan,
                showsObjects: viewModel.showsObjects,
                commandRequest: viewerRequest,
                placedFurniture: layoutEditor?.solids ?? [],
                catalogDirectory: furniture.catalogStore.catalogDirectory,
                interaction: layoutEditor?.interaction,
                selectedPlacementID: layoutEditor?.selectedPlacementID,
                onSelectPlacement: { id in layoutEditor?.select(placementID: id) },
                // The scene is one VoiceOver element; the camera and wall buttons drawn on
                // top of it stay separate elements.
                sceneAccessibility: FloorPlanSceneAccessibility(
                    label: "3D view of \(viewModel.scan.name)",
                    value: roomsDescription,
                    hint: "Swipe up or down to rotate the view. Use the buttons below to rotate or zoom.",
                    onAdjust: { direction in
                        switch direction {
                        case .increment: send(.rotateRight)
                        case .decrement: send(.rotateLeft)
                        @unknown default: break
                        }
                    }
                )
            )
            .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
            .accessibilityElement(children: .contain)
        }
    }

    private var roomsDescription: String {
        let rooms = viewModel.roomSummaries.map { "\($0.name), \($0.areaText)" }
        return rooms.isEmpty ? "No rooms" : rooms.joined(separator: "; ")
    }

    private func send(_ command: ViewerCommand) {
        viewerRequest = ViewerCommandRequest(id: (viewerRequest?.id ?? 0) + 1, command: command)
    }

    // MARK: Sections

    private var furnitureSection: some View {
        Section {
            Toggle("Hide scanned furniture", isOn: $viewModel.hidesScannedFurniture)
                .disabled(!viewModel.hasObjects)
        } footer: {
            if !viewModel.hasObjects {
                Text("This scan found no furniture to hide.")
            }
        }
    }

    @ViewBuilder
    private var scannedModelSection: some View {
        if let url = viewModel.scannedModelURL {
            Section {
                NavigationLink {
                    ScannedRoomModelScreen(url: url, name: viewModel.scan.name)
                } label: {
                    Label("View scanned model (USDZ)", systemImage: "cube")
                }
            }
        }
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ModelViewer(
                    source: .usdz(url),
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
        .navigationTitle("Scanned model")
        .navigationBarTitleDisplayMode(.inline)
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
            assistant: AppDependencies.preview().layoutAssistant
        )
    }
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
                assistant: deps.layoutAssistant
            )
        }
    }
}
