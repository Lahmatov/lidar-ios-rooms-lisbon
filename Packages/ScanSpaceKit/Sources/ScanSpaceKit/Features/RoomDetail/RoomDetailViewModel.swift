import Foundation
import Observation

/// Drives the room detail screen: loads the current plan of the scan (`floorplan.json`,
/// or the edited plan of `plan-edit.json`; `CurrentPlanResolver` decides) and tells the UI
/// what to show (2D plan, 3D view, room list) or why there is nothing to show yet.
@MainActor
@Observable
public final class RoomDetailViewModel {
    public enum State: Equatable, Sendable {
        case loading
        case loaded(FloorPlan)
        /// No `floorplan.json`. `hasScanFiles` tells whether `room.usdz` or `room.json` exist.
        case missing(hasScanFiles: Bool)
        /// User-facing message.
        case failed(String)

        var loadedPlan: FloorPlan? {
            if case .loaded(let plan) = self { plan } else { nil }
        }
    }

    public enum ViewMode: String, CaseIterable, Identifiable, Sendable {
        case plan2D
        case model3D

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .plan2D: "2D plan"
            case .model3D: "3D"
            }
        }
    }

    public struct RoomSummary: Identifiable, Equatable, Sendable {
        public var id: UUID
        public var name: String
        public var areaText: String

        public init(id: UUID, name: String, areaText: String) {
            self.id = id
            self.name = name
            self.areaText = areaText
        }
    }

    public private(set) var scan: ScanMeta
    public private(set) var state: State = .loading {
        didSet {
            guard plan != oldValue.loadedPlan else { return }
            refreshSummaries()
        }
    }
    /// One row per room. Stored (Phase 7): made once when a plan loads, not in every `body`.
    public private(set) var roomSummaries: [RoomSummary] = []
    /// Sum of all room areas; `nil` when there are no rooms. Stored like `roomSummaries`.
    public private(set) var totalAreaText: String?
    public private(set) var lengthUnit: LengthUnit
    /// Where the shown plan came from: the scan, the stored edit and what the user should
    /// know about it. `nil` unless a plan is loaded.
    public private(set) var current: CurrentFloorPlan?
    /// `room.usdz` when the file exists (read at load time, not on every access).
    public private(set) var scannedModelURL: URL?
    public var viewMode: ViewMode = .plan2D
    public var hidesScannedFurniture = false

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let floorPlanStore: any FloorPlanStoring
    @ObservationIgnored private let planEditStore: any PlanEditStoring
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    /// Incremented by every `load` and plan edit; a load whose number is stale must not
    /// touch the state.
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private let performance: any PerformanceRecording

    /// What one background read of the scan folder found.
    private struct FolderSnapshot: Sendable {
        var plan: Result<CurrentFloorPlan, any Error>
        var hasModel: Bool
        var hasCapturedData: Bool
    }

    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        planEditStore: any PlanEditStoring = PlanEditFileStore(),
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) },
        performance: any PerformanceRecording = PerformanceMonitor.shared
    ) {
        self.performance = performance
        self.scan = scan
        self.store = store
        self.floorPlanStore = floorPlanStore
        self.planEditStore = planEditStore
        self.settingsStore = settingsStore
        self.locale = locale
        self.fileExists = fileExists
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Loading

    /// Re-reads the length unit and the current plan. Safe to call again; the newest call wins.
    /// A plan that is already shown stays on screen while it is re-read.
    ///
    /// The plan files and the folder checks (`room.usdz`, `room.json`) are read off the main
    /// actor. Records `.roomOpen` around the whole load, `.floorPlanLoad` around the read of
    /// the scan and `.planEditLoad` around the read of the edit.
    public func load() async {
        let span = performance.begin(.roomOpen)
        defer { performance.end(span) }
        loadGeneration += 1
        let generation = loadGeneration
        let unit = settingsStore.load().lengthUnit
        if unit != lengthUnit { lengthUnit = unit }

        if case .loaded = state {
            // Keep showing the current plan while it is re-read.
        } else {
            state = .loading
        }

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let snapshot: FolderSnapshot
        do {
            snapshot = try await readFolder(folder)
        } catch {
            snapshot = FolderSnapshot(plan: .failure(error), hasModel: false, hasCapturedData: false)
        }
        guard generation == loadGeneration else { return }
        let modelURL = RoomScanLayout.modelURL(in: folder)
        switch snapshot.plan {
        case .success(let loaded):
            scannedModelURL = snapshot.hasModel ? modelURL : nil
            current = loaded
            state = .loaded(loaded.plan)
        case .failure(let error):
            scannedModelURL = nil
            current = nil
            if let planError = error as? FloorPlanError, planError == .missing {
                state = .missing(hasScanFiles: snapshot.hasModel || snapshot.hasCapturedData)
            } else {
                state = .failed(Self.message(for: error))
            }
        }
    }

    /// Reads `floorplan.json` and `plan-edit.json` and checks the scan files on a
    /// background queue. The two reads are measured separately; which plan is current is
    /// decided by `CurrentPlanResolver` alone.
    private func readFolder(_ folder: URL) async throws -> FolderSnapshot {
        let floorPlanStore = self.floorPlanStore
        let planEditStore = self.planEditStore
        let fileExists = self.fileExists
        let performance = self.performance
        return try await BlockingWork.run {
            let plan: Result<CurrentFloorPlan, any Error> = Result { () throws -> CurrentFloorPlan in
                let scanned = try performance.measure(.floorPlanLoad) {
                    try floorPlanStore.loadFloorPlan(inScanFolder: folder)
                }
                let edit: Result<PlanEditDocument?, any Error> = Result { () throws -> PlanEditDocument? in
                    try performance.measure(.planEditLoad) {
                        try planEditStore.loadPlanEdit(inScanFolder: folder)
                    }
                }
                return CurrentPlanResolver.resolve(scanned: scanned, edit: edit)
            }
            let hasModel = fileExists(RoomScanLayout.modelURL(in: folder))
            var hasCapturedData = false
            if case .failure = plan, !hasModel {
                hasCapturedData = fileExists(RoomScanLayout.capturedDataURL(in: folder))
            }
            return FolderSnapshot(plan: plan, hasModel: hasModel, hasCapturedData: hasCapturedData)
        }
    }

    /// Call after the scan was renamed or its files changed.
    public func scanDidChange(_ meta: ScanMeta) {
        scan = meta
    }

    // MARK: Plan editing

    /// The plan editor committed an edit: show it without reading any file. A load that is
    /// still running is older than the edit and is dropped.
    public func planEditDidCommit(_ current: CurrentFloorPlan) {
        loadGeneration += 1
        self.current = current
        state = .loaded(current.plan)
    }

    // MARK: Derived data

    /// The current plan: the edited plan when there is one, else the scan.
    public var plan: FloorPlan? { state.loadedPlan }

    /// The plan as scanned, whether or not it was edited.
    public var scannedPlan: FloorPlan? { current?.scanned }

    public var planEditNotice: PlanEditNotice? { current?.notice }

    /// The current plan differs from the scan, or has a locked length.
    public var isPlanChangedFromScan: Bool { current?.isChangedFromScan ?? false }

    public var showsObjects: Bool { !hidesScannedFurniture }

    public var objectCount: Int { plan?.objects.count ?? 0 }

    public var hasObjects: Bool { objectCount > 0 }

    /// Remakes `roomSummaries` and `totalAreaText` for the loaded plan (polygon areas and
    /// number formatting, once per plan).
    private func refreshSummaries() {
        guard let plan else {
            if !roomSummaries.isEmpty { roomSummaries = [] }
            if totalAreaText != nil { totalAreaText = nil }
            return
        }
        let areas = plan.rooms.map(\.area)
        roomSummaries = plan.rooms.enumerated().map { index, room in
            let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return RoomSummary(
                id: room.id,
                name: trimmed.isEmpty ? "Room \(index + 1)" : trimmed,
                areaText: PlanAreaFormat.string(squareMeters: areas[index], locale: locale)
            )
        }
        if plan.rooms.isEmpty {
            totalAreaText = nil
        } else {
            let total = areas.reduce(0, +)
            totalAreaText = PlanAreaFormat.string(squareMeters: total, locale: locale)
        }
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
