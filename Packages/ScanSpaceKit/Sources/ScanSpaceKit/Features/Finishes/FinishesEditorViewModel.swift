import Foundation
import Observation

/// Drives the finishes of one room scan (Phase 8, docs/adr/0005): loads `finishes.json`,
/// keeps the measured surfaces and the 3D finishes up to date and saves edits, debounced.
/// The editing commands are in `+Editing.swift`.
///
/// The room screen owns it, so the 3D view shows finishes without the editor being open.
///
/// - A scan without the file has an empty document; nothing is written before the first edit.
/// - A file this app version cannot read (damaged or newer) blocks editing and saving. It
///   is only replaced by `startOver(confirmed:)`, which keeps a backup.
/// - A failed save keeps the edits in memory, shows `saveError` and is tried again by the
///   next edit or `flush()`.
@MainActor
@Observable
public final class FinishesEditorViewModel {
    public enum Phase: Equatable, Sendable {
        case loading
        case ready
        /// The file cannot be read by this app version. User-facing message.
        case blocked(String)
        /// The file could not be read just now; `load()` tries again. User-facing message.
        case failed(String)
    }

    /// Most undo steps kept.
    public static let undoLimit = 50
    public static let defaultSaveDelay: Duration = .milliseconds(600)

    public internal(set) var phase: Phase = .loading
    /// The finishes as edited (unsaved edits included).
    public internal(set) var document: FinishesDocument = .empty
    public internal(set) var report: PlanSurfaceReport = .empty
    public internal(set) var sceneFinishes: Scene3DFinishes = .none
    public internal(set) var selectedRoomID: UUID?
    public internal(set) var selectedSurface: RoomSurface = .wallDefault
    public internal(set) var canUndo = false
    public internal(set) var canRedo = false
    public private(set) var isSaving = false
    public private(set) var saveError: String?
    public private(set) var lengthUnit: LengthUnit
    public private(set) var scan: ScanMeta

    @ObservationIgnored let locale: Locale
    @ObservationIgnored var history = LayoutHistory<FinishesDocument>(limit: FinishesEditorViewModel.undoLimit)
    /// Consecutive edits with the same key (typing in one field) are one undo step.
    @ObservationIgnored var coalescingKey: String?
    /// Room splits and merges of plan edits that came before the finishes were read.
    /// `show` applies them, so a new room does not lose the finishes it should copy.
    @ObservationIgnored var pendingPlanEdits: [PlanEditFinishChange] = []
    /// The field name of a colour that is being dragged in the picker. Nothing tells the
    /// model that the picker was closed, so a pause of the save delay ends its undo step.
    static let continuousColorField = "color"
    @ObservationIgnored private var plan: FloorPlan
    @ObservationIgnored private let store: any ScanStoring
    @ObservationIgnored private let finishesStore: any FinishesStoring
    @ObservationIgnored private let settingsStore: any SettingsStore
    @ObservationIgnored private let performance: any PerformanceRecording
    @ObservationIgnored private let measure: @MainActor (FloorPlan, SurfaceMeasureOptions) -> PlanSurfaceReport
    @ObservationIgnored private let makeSceneFinishes: @MainActor (FinishesDocument, PlanSurfaceReport) -> Scene3DFinishes
    @ObservationIgnored private let onScanChanged: @MainActor (ScanMeta) -> Void
    @ObservationIgnored private let debouncer: Debouncer
    @ObservationIgnored private var writeChain: Task<Void, Never>?
    /// Goes up with every change of `document`; unsaved while it differs from `savedRevision`.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var savedRevision = 0
    @ObservationIgnored private var isReading = false

    public init(
        scan: ScanMeta,
        plan: FloorPlan,
        store: any ScanStoring,
        finishesStore: any FinishesStoring,
        settingsStore: any SettingsStore,
        locale: Locale = .current,
        saveDelay: Duration = FinishesEditorViewModel.defaultSaveDelay,
        debounceSleep: @escaping Debouncer.Sleep = { duration in _ = try? await Task.sleep(for: duration) },
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        measure: @escaping @MainActor (FloorPlan, SurfaceMeasureOptions) -> PlanSurfaceReport = { plan, options in
            SurfaceAreaEngine.measure(plan, options: options)
        },
        makeSceneFinishes: @escaping @MainActor (FinishesDocument, PlanSurfaceReport) -> Scene3DFinishes = { document, report in
            Scene3DFinishes.make(document: document, report: report)
        },
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.scan = scan
        self.plan = plan
        self.store = store
        self.finishesStore = finishesStore
        self.settingsStore = settingsStore
        self.locale = locale
        self.performance = performance
        self.measure = measure
        self.makeSceneFinishes = makeSceneFinishes
        self.onScanChanged = onScanChanged
        self.debouncer = Debouncer(delay: saveDelay, sleep: debounceSleep)
        self.lengthUnit = settingsStore.load().lengthUnit
    }

    public var canEdit: Bool { phase == .ready }

    /// There are edits that are not on disk yet.
    public var hasUnsavedChanges: Bool { revision != savedRevision }

    private var scanFolder: URL { store.folderURL(id: scan.id, kind: scan.kind) }

    // MARK: Loading

    /// Reads the finishes off the main actor. Does nothing once loaded (so edits are never
    /// replaced by what is on disk), when blocked, or while a read is running.
    public func load() async {
        refreshSettings()
        switch phase {
        case .ready, .blocked: return
        case .loading, .failed: break
        }
        guard !isReading else { return }
        isReading = true
        defer { isReading = false }
        phase = .loading
        let finishesStore = self.finishesStore
        let performance = self.performance
        let folder = scanFolder
        do {
            let stored = try await BlockingWork.run {
                try performance.measure(.finishesLoad) { try finishesStore.loadFinishes(inScanFolder: folder) }
            }
            show(stored ?? .empty)
        } catch let error as FinishesError {
            switch error {
            case .unreadable, .unsupportedSchemaVersion:
                phase = .blocked(Self.message(for: error))
            case .writeFailed, .existingFileNotReadable:
                phase = .failed(Self.message(for: error))
            }
        } catch {
            phase = .failed(Self.message(for: error))
        }
    }

    /// Replaces an unreadable file with an empty one; the store keeps the old file as a
    /// backup. Does nothing unless blocked and `confirmed` by the user.
    @discardableResult
    public func startOver(confirmed: Bool) async -> Bool {
        guard confirmed, !isSaving, case .blocked = phase else { return false }
        isSaving = true
        defer { isSaving = false }
        let finishesStore = self.finishesStore
        let folder = scanFolder
        do {
            try await BlockingWork.run {
                try finishesStore.saveFinishes(.empty, inScanFolder: folder, overwrite: .replacingUnreadable)
            }
        } catch {
            saveError = Self.message(for: error)
            return false
        }
        saveError = nil
        show(.empty)
        await syncFileListIfNeeded()
        return true
    }

    private func show(_ loaded: FinishesDocument) {
        history.clear()
        coalescingKey = nil
        refreshHistoryFlags()
        document = loaded
        savedRevision = revision
        phase = .ready
        remeasure()
        refreshSceneFinishes()
        applyPendingPlanEdits()
    }

    /// The room screen re-read the floor plan.
    public func planDidChange(_ newPlan: FloorPlan) {
        guard newPlan != plan else { return }
        plan = newPlan
        guard phase == .ready else { return }
        remeasure()
        refreshSceneFinishes()
    }

    /// The length unit may have been changed in Settings.
    public func refreshSettings() {
        let unit = settingsStore.load().lengthUnit
        if unit != lengthUnit { lengthUnit = unit }
    }

    // MARK: Derived state

    private func remeasure() {
        let options = SurfaceMeasureOptions(assumedWallHeight: document.assumedWallHeight)
        let measured = measure(plan, options)
        if measured != report { report = measured }
        keepSelectionValid()
    }

    private func refreshSceneFinishes() {
        let made = makeSceneFinishes(document, report)
        if made != sceneFinishes { sceneFinishes = made }
    }

    private func keepSelectionValid() {
        let roomIDs = report.rooms.compactMap { $0.roomID }
        if let current = selectedRoomID, roomIDs.contains(current) {
            if case .wallFace(let face) = selectedSurface {
                let faces = report.room(id: current)?.faces.map { $0.face } ?? []
                if !faces.contains(face) { selectedSurface = .wallDefault }
            }
        } else {
            selectedRoomID = roomIDs.first
            selectedSurface = .wallDefault
        }
    }

    func refreshHistoryFlags() {
        if canUndo != history.canUndo { canUndo = history.canUndo }
        if canRedo != history.canRedo { canRedo = history.canRedo }
    }

    /// Shows an edited document and schedules its save.
    func apply(_ edited: FinishesDocument) {
        let heightChanged = edited.assumedWallHeight != document.assumedWallHeight
        document = edited
        revision += 1
        if heightChanged { remeasure() }
        refreshSceneFinishes()
        refreshHistoryFlags()
        debouncer.schedule {
            self.endContinuousColorStep()
            self.enqueueSave()
        }
    }

    /// The next colour from the picker is a new undo step.
    private func endContinuousColorStep() {
        if coalescingKey?.hasSuffix("|" + Self.continuousColorField) == true { coalescingKey = nil }
    }

    // MARK: Saving

    /// Writes pending edits now (app in the background, screen closed). Also tries a
    /// failed save again.
    public func flush() {
        if debouncer.hasPending {
            debouncer.flush()
        } else if hasUnsavedChanges {
            enqueueSave()
        }
    }

    /// Suspends until every started write has finished (tests).
    public func waitForPendingWrites() async {
        while let chain = writeChain {
            await chain.value
            if chain == writeChain {
                writeChain = nil
                return
            }
        }
    }

    public func dismissSaveError() {
        saveError = nil
    }

    /// Appends a save to the serial write chain, so an older document never lands last.
    private func enqueueSave() {
        guard phase == .ready, hasUnsavedChanges else { return }
        let previous = writeChain
        writeChain = Task {
            await previous?.value
            await self.save()
        }
    }

    private func save() async {
        guard hasUnsavedChanges else { return }
        let snapshot = document
        let snapshotRevision = revision
        let finishesStore = self.finishesStore
        let performance = self.performance
        let folder = scanFolder
        isSaving = true
        defer { isSaving = false }
        do {
            // Never `.replacingUnreadable`: only the confirmed reset may replace a file.
            try await BlockingWork.run {
                try performance.measure(.finishesSave) {
                    try finishesStore.saveFinishes(snapshot, inScanFolder: folder, overwrite: .onlyReadable)
                }
            }
        } catch {
            saveError = Self.message(for: error)
            return
        }
        savedRevision = snapshotRevision
        saveError = nil
        await syncFileListIfNeeded()
    }

    /// Adds `finishes.json` to `meta.files` after the first save. A failure is not shown:
    /// the next save tries again.
    private func syncFileListIfNeeded() async {
        guard !scan.files.contains(RoomScanLayout.finishesFileName) else { return }
        let store = self.store
        let id = scan.id
        let kind = scan.kind
        let meta = try? await BlockingWork.run { try store.syncFileList(id: id, kind: kind, thumbnailFile: nil) }
        guard let meta, meta.id == scan.id else { return }
        scan = meta
        onScanChanged(meta)
    }

    private static func message(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
