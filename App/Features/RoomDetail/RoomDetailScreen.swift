import SwiftUI
import ScanSpaceKit

/// Detail page of a room scan: 2D plan or 3D view of the floor plan, room areas, a switch to
/// hide the scanned furniture and, when RoomPlan's own model exists, a viewer for it.
///
/// Pushed inside the caller's `NavigationStack`; it has none of its own.
struct RoomDetailScreen: View {
    private let onScanChanged: @MainActor (ScanMeta) -> Void

    // NOTE: `State(initialValue:)` keeps only the first instance, so re-created view
    // structs build throw-away view models that are never loaded.
    @State private var viewModel: RoomDetailViewModel
    @State private var viewerRequest: ViewerCommandRequest?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        scan: ScanMeta,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        settingsStore: any SettingsStore,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.onScanChanged = onScanChanged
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
            .task { await viewModel.load() }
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

            viewer(plan)
            if viewModel.viewMode == .model3D {
                ViewerControlBar { send($0) }
            }

            Form {
                furnitureSection
                roomsSection
                scannedModelSection
            }
        }
    }

    @ViewBuilder
    private func viewer(_ plan: FloorPlan) -> some View {
        switch viewModel.viewMode {
        case .plan2D:
            FloorPlan2DView(plan: plan, unit: viewModel.lengthUnit, showsObjects: viewModel.showsObjects)
                .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
                // Deliberately one VoiceOver element: the drawing's own per-wall and
                // per-object children are hidden here, because the Rooms list below reads
                // every room with its area and a flat list of walls is of little use.
                .accessibilityElement(children: .combine)
                .accessibilityLabel("2D plan of \(viewModel.scan.name)")
                .accessibilityValue(roomsDescription)

        case .model3D:
            FloorPlan3DView(plan: plan, showsObjects: viewModel.showsObjects, commandRequest: viewerRequest)
                .viewerFrame(compact: dynamicTypeSize.isAccessibilitySize)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("3D view of \(viewModel.scan.name)")
                .accessibilityValue(roomsDescription)
                .accessibilityHint("Swipe up or down to rotate the view. Use the buttons below to rotate or zoom.")
                .accessibilityAddTraits(.isImage)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: send(.rotateRight)
                    case .decrement: send(.rotateLeft)
                    @unknown default: break
                    }
                }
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
    private var roomsSection: some View {
        if !viewModel.roomSummaries.isEmpty {
            Section("Rooms") {
                ForEach(viewModel.roomSummaries) { room in
                    LabeledContent(room.name, value: room.areaText)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(room.name)
                        .accessibilityValue(room.areaText)
                }
                if viewModel.roomSummaries.count > 1, let total = viewModel.totalAreaText {
                    LabeledContent("Total", value: total)
                        .fontWeight(.semibold)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Total area")
                        .accessibilityValue(total)
                }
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
            settingsStore: InMemorySettingsStore()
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
                settingsStore: deps.settingsStore
            )
        }
    }
}
