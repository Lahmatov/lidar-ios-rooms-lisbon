import Foundation
import Observation

/// Drives the room detail screen: loads `floorplan.json` and tells the UI what to show
/// (2D plan, 3D view, room list) or why there is nothing to show yet.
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
    public private(set) var state: State = .loading
    public private(set) var lengthUnit: LengthUnit
    /// `room.usdz` when the file exists (read at load time, not on every access).
    public private(set) var scannedModelURL: URL?
    public var viewMode: ViewMode = .plan2D
    public var hidesScannedFurniture = false

    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let floorPlanStore: any FloorPlanStoring
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let fileExists: @Sendable (URL) -> Bool
    /// Incremented by every `load`; a load whose number is stale must not touch the state.
    @ObservationIgnored private var loadGeneration = 0

    public init(
        scan: ScanMeta,
        store: any ScanStoring,
        floorPlanStore: any FloorPlanStoring,
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        fileExists: @escaping @Sendable (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    ) {
        self.scan = scan
        self.store = store
        self.floorPlanStore = floorPlanStore
        self.settingsStore = settingsStore
        self.locale = locale
        self.fileExists = fileExists
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    // MARK: Loading

    /// Re-reads the length unit and the floor plan. Safe to call again; the newest call wins.
    /// A plan that is already shown stays on screen while it is re-read.
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        lengthUnit = settingsStore.load().lengthUnit

        if case .loaded = state {
            // Keep showing the current plan while it is re-read.
        } else {
            state = .loading
        }

        let folder = store.folderURL(id: scan.id, kind: scan.kind)
        let floorPlanStore = self.floorPlanStore
        do {
            let plan = try await BlockingWork.run { try floorPlanStore.loadFloorPlan(inScanFolder: folder) }
            guard generation == loadGeneration else { return }
            let modelURL = RoomScanLayout.modelURL(in: folder)
            scannedModelURL = fileExists(modelURL) ? modelURL : nil
            state = .loaded(plan)
        } catch {
            guard generation == loadGeneration else { return }
            scannedModelURL = nil
            if let planError = error as? FloorPlanError, planError == .missing {
                let hasFiles = fileExists(RoomScanLayout.modelURL(in: folder))
                    || fileExists(RoomScanLayout.capturedDataURL(in: folder))
                state = .missing(hasScanFiles: hasFiles)
            } else {
                state = .failed(Self.message(for: error))
            }
        }
    }

    /// Call after the scan was renamed or its files changed.
    public func scanDidChange(_ meta: ScanMeta) {
        scan = meta
    }

    // MARK: Derived data

    public var plan: FloorPlan? {
        if case .loaded(let plan) = state { plan } else { nil }
    }

    public var showsObjects: Bool { !hidesScannedFurniture }

    public var objectCount: Int { plan?.objects.count ?? 0 }

    public var hasObjects: Bool { objectCount > 0 }

    public var roomSummaries: [RoomSummary] {
        guard let plan else { return [] }
        return plan.rooms.enumerated().map { index, room in
            let trimmed = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return RoomSummary(
                id: room.id,
                name: trimmed.isEmpty ? "Room \(index + 1)" : trimmed,
                areaText: PlanAreaFormat.string(squareMeters: room.area, locale: locale)
            )
        }
    }

    /// Sum of all room areas; `nil` when there are no rooms.
    public var totalAreaText: String? {
        guard let plan, !plan.rooms.isEmpty else { return nil }
        let total = plan.rooms.reduce(0) { $0 + $1.area }
        return PlanAreaFormat.string(squareMeters: total, locale: locale)
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
