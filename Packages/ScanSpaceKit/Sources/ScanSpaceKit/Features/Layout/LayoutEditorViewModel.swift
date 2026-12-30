import Foundation
import Observation

/// Drives the manual layout editor of a room scan: the named layouts of the scan, the
/// placed catalog items, selection, dragging, rotating with snapping, the IKEA price
/// total and adding RoomPlan's detected furniture to the catalog.
///
/// Rules:
/// - Just viewing a room never writes a file. The first layout file is written when the
///   user creates a layout or adds the first item.
/// - Every finished edit (end of a drag or rotation, a button, a delete) updates the
///   placement's `roomID`, saves the layout, records one undo step and starts a full
///   validation off the main actor. Gesture ticks in between only write `interaction`
///   (the live pose and its feedback); `layout` and everything derived from it stay
///   unchanged until the gesture ends.
/// - Repeated button edits (nudge, rotate step) within `saveCoalescingWindow` are
///   written once, with the newest layout; every other write and
///   `waitForPendingWrites()` writes a pending one first.
/// - All writes go through one serial chain (`enqueueWrite`), so an older save can never
///   overwrite a newer one, and a rename or delete never overtakes a pending save.
/// - A failed save shows `errorMessage` and keeps the in-memory layout.
/// - While an `unsavedDraft` exists (e.g. an AI proposal the user tweaks), edits stay in
///   memory: nothing is saved until `saveDraft` / `saveDraftAsNewLayout`, and layout
///   management is locked. The draft itself is autosaved to a separate hidden file
///   (`FurnitureServices.draftStore`) and offered again after a relaunch
///   (`pendingDraftRestore`, `+DraftRestore.swift`).
/// - The snapping choices (`snap`, `snapSettings`) are read from and written to the
///   `settingsStore` passed to the initialiser (Phase 7.1).
///
/// Layout management (create, select, rename, duplicate, delete) is in
/// `LayoutEditorViewModel+Layouts.swift`, draft mode and applying whole layouts in
/// `+Draft.swift`, the lists and VoiceOver texts in `+Lists.swift`, dragging, rotating
/// and nudging in `+Gestures.swift`, undo and redo in `+History.swift`, the full
/// validation in `+Validation.swift` and the Phase 6 commands in `+Editing.swift`.
@MainActor
@Observable
public final class LayoutEditorViewModel {
    // MARK: Row types

    /// One line of the "Placed furniture" list (and one VoiceOver element on the plan).
    public struct PlacedItemRow: Identifiable, Equatable, Sendable {
        /// The placement's id.
        public var id: UUID
        public var name: String
        /// e.g. "200.0 cm × 90.0 cm · 45° · Studio".
        public var detail: String
        /// `true` when the item was deleted from the catalog.
        public var isMissing: Bool
        public var accessibilityLabel: String
    }

    /// One piece of furniture RoomPlan found in the scan.
    public struct DetectedObjectRow: Identifiable, Equatable, Sendable {
        /// The `FloorPlan.ExistingObject` id (also the id of the catalog item made from it).
        public var id: UUID
        public var name: String
        /// e.g. "200.0 cm × 90.0 cm × 80.0 cm".
        public var sizeText: String
        public var roomName: String?
        /// Already in "My furniture".
        public var isInCatalog: Bool
        /// `false` when the measured size is outside `FurnitureItem.sizeRangeCm`.
        public var canBeAdded: Bool
        public var accessibilityLabel: String
    }

    /// Placements shown in the editor that are not stored yet.
    public struct UnsavedDraft: Equatable, Sendable {
        /// The stored version of the open layout when the draft began; `nil` when no
        /// layout was open (saving the draft then creates one).
        public var savedLayout: FurnitureLayout?

        public init(savedLayout: FurnitureLayout?) {
            self.savedLayout = savedLayout
        }
    }

    /// One currency of the IKEA total.
    public struct PriceRow: Identifiable, Equatable, Sendable {
        /// The currency code.
        public var id: String
        /// e.g. "€539.89".
        public var amountText: String
        /// e.g. "3 items".
        public var itemCountText: String
    }

    // MARK: Constants

    /// Extra touch area around an item for taps and drags, in view points.
    public static let touchTolerancePoints: Double = 12
    /// How far (metres) an item may be dragged beyond the plan's bounds.
    public static let dragMarginMeters: Double = 0.5
    /// One press of a nudge button, in metres.
    public static let nudgeStepMeters: Double = 0.1
    /// One press of a rotate button when snapping is off, in degrees.
    public static let freeRotationStepDegrees: Double = 5

    // MARK: State

    public internal(set) var scan: ScanMeta
    public internal(set) var plan: FloorPlan {
        didSet {
            planRotationDegrees = FloorPlanAxisAligner.mainRotationDegrees(of: plan)
            refreshListRows()
        }
    }
    /// Sorted like the Files app.
    public internal(set) var layoutNames: [String] = []
    /// The open layout; `nil` until the scan has one.
    public internal(set) var layout: FurnitureLayout?
    public internal(set) var catalog: FurnitureCatalog = .empty {
        didSet { refreshListRows() }
    }
    /// The open layout split into placements with a catalog item and missing ones.
    public internal(set) var resolution = LayoutMath.Resolution()
    public internal(set) var priceSummary = LayoutPriceSummary()
    public internal(set) var selectedPlacementID: UUID?
    /// The angle step of rotating; remembered in the settings (Phase 7.1).
    public var snap: RotationSnap = .fine {
        didSet {
            guard snap != oldValue else { return }
            persistEditorPreferences()
        }
    }
    /// Unit of the sizes in the lists (from Settings).
    public var lengthUnit: LengthUnit {
        didSet {
            guard lengthUnit != oldValue else { return }
            refreshListRows()
        }
    }

    // MARK: Stored derived data (Phase 7)
    //
    // Made when their inputs change (`setLayout`, `catalog`, `plan`, `lengthUnit`,
    // `validationReport`), not on every access: the list sections, the 2D plan and the 3D
    // view read them in every `body`. A recomputation that gives the same value does not
    // assign it, so the views that read it are not invalidated.

    /// The open layout's placements in drawing order (last on top), missing ones included.
    public internal(set) var placedItemRows: [PlacedItemRow] = []
    /// RoomPlan's detected furniture, in plan order.
    public internal(set) var detectedObjects: [DetectedObjectRow] = []
    /// One row per IKEA currency, formatted for the locale.
    public internal(set) var priceRows: [PriceRow] = []
    /// Input of the 3D view.
    public internal(set) var solids: [PlacedFurnitureSolid] = []
    /// Placements with a problem in the last full validation (empty before the first one).
    public internal(set) var violatingPlacementIDs: Set<UUID> = []
    /// `true` once the first `load()` finished (successfully or not).
    public internal(set) var hasLoaded = false
    public internal(set) var isLoading = false
    /// A create / rename / duplicate / delete is running; editing waits for it.
    public internal(set) var isManagingLayouts = false
    /// Objects being added to the catalog right now.
    public internal(set) var addingObjectIDs: Set<UUID> = []
    public internal(set) var pendingSaveCount = 0
    /// Confirmation for the user, e.g. after adding a detected object to the catalog.
    public internal(set) var statusMessage: String?
    /// User-facing error; the screen shows it until `dismissError()`.
    public internal(set) var errorMessage: String?
    /// Set while the open layout holds placements that are not stored (draft mode).
    public internal(set) var unsavedDraft: UnsavedDraft?
    /// A draft autosaved before the app was closed, found by `load()` (Phase 7.1). The
    /// screen asks "Restore unsaved AI proposal?" while this is set and answers with
    /// `restorePendingDraft()` or `discardPendingDraft()`.
    public internal(set) var pendingDraftRestore: StoredLayoutDraft?

    // MARK: Phase 6 editing state (API in `LayoutEditorViewModel+Editing.swift`)

    /// The pose of the item being dragged or rotated and what to draw around it. A
    /// separate observable object: gesture ticks write only to it, so they do not
    /// invalidate the views that show `layout`, `resolution` or the lists.
    @ObservationIgnored public let interaction = LayoutInteractionState()
    /// Snapping to walls and other items, and the dimension labels while dragging;
    /// remembered in the settings (Phase 7.1).
    public var snapSettings: LayoutSnapSettings = .default {
        didSet {
            guard snapSettings != oldValue else { return }
            persistEditorPreferences()
        }
    }
    /// The validator's numbers and switches (from Settings); used for the live overlap
    /// check while dragging and the full check after every finished edit.
    public var validatorSettings: LayoutValidatorSettings = .default {
        didSet {
            guard validatorSettings != oldValue else { return }
            scheduleValidation()
        }
    }
    public internal(set) var canUndo = false
    public internal(set) var canRedo = false
    /// The full validation of the open layout after the last finished edit; `nil` until
    /// the first one finished (or when no layout is open).
    public internal(set) var validationReport: LayoutValidationReport? {
        didSet {
            let ids = validationReport?.violatingPlacementIDs ?? []
            if ids != violatingPlacementIDs { violatingPlacementIDs = ids }
        }
    }

    /// Rotation of an item parallel to the plan's main walls: where rotation steps count
    /// from and how new items stand. 0 unless the plan was saved before scans were aligned.
    @ObservationIgnored var planRotationDegrees: Double = 0
    @ObservationIgnored let store: any ScanStoring
    @ObservationIgnored let furniture: FurnitureServices
    @ObservationIgnored let locale: Locale
    @ObservationIgnored let onScanChanged: @MainActor (ScanMeta) -> Void
    /// Incremented by every `load`; a stale load must not touch the state.
    @ObservationIgnored var loadGeneration = 0
    /// Incremented whenever another layout is opened; a stale open is dropped.
    @ObservationIgnored var openGeneration = 0
    /// Incremented by every catalog reload.
    @ObservationIgnored var catalogGeneration = 0
    /// The tail of the serial write chain.
    @ObservationIgnored var writeChain: Task<Void, Never>?
    /// The running drag or rotation (`+Gestures.swift`); `nil` between gestures.
    @ObservationIgnored var gesture: LayoutGestureSession?
    /// Undo and redo snapshots of the open layout (`+History.swift`).
    @ObservationIgnored var history = LayoutHistory<FurnitureLayout>(limit: LayoutEditorViewModel.undoLimit)
    @ObservationIgnored let validator: any LayoutValidating
    /// Incremented by every validation request; only the newest result is kept.
    @ObservationIgnored var validationGeneration = 0
    /// Validations still running, by generation (`waitForValidation()`).
    @ObservationIgnored var validationTasks: [Int: Task<Void, Never>] = [:]
    /// Writes repeated button edits once (`persistCoalesced`).
    @ObservationIgnored let saveCoalescer: LayoutSaveCoalescer
    /// Records `.layoutLoad`, `.layoutSave` and `.layoutValidation`.
    @ObservationIgnored let performance: any PerformanceRecording
    /// Index of each placement's row in `placedItemRows`.
    @ObservationIgnored var placedItemRowIndex: [UUID: Int] = [:]
    /// Where `snap` and `snapSettings` are remembered; `nil` until the stored values were
    /// read in the initialiser (and for an editor made without a settings store).
    @ObservationIgnored var preferencesStore: (any SettingsStore)?
    /// How long draft edits are collected before the draft file is written.
    @ObservationIgnored let draftAutosaveWindow: Duration
    /// The running draft autosave window (`+DraftRestore.swift`); `nil` between windows.
    @ObservationIgnored var draftAutosaveTimer: Task<Void, Never>?
    /// Bumped whenever a window starts, is flushed or the draft ends, so a timer of an
    /// earlier window never writes.
    @ObservationIgnored var draftAutosaveToken = 0
    /// The stored draft is looked for once per editor.
    @ObservationIgnored var hasCheckedStoredDraft = false

    /// - Parameters:
    ///   - validator: runs the full check after every finished edit.
    ///   - saveCoalescingWindow: repeated nudge and rotate-step presses within this time
    ///     are written once; `.zero` writes every press.
    ///   - performance: records loads, saves and validations (Phase 7).
    ///   - settingsStore: where the snapping choices are remembered; `nil` keeps them in
    ///     memory only (the defaults at every start).
    ///   - draftAutosaveWindow: edits of an unsaved draft within this time are written to
    ///     the draft file once; `.zero` writes every edit.
    public init(
        scan: ScanMeta,
        plan: FloorPlan,
        store: any ScanStoring,
        furniture: FurnitureServices,
        locale: Locale = .current,
        lengthUnit: LengthUnit = .cm,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in },
        validator: any LayoutValidating = LayoutValidator(),
        saveCoalescingWindow: Duration = .milliseconds(400),
        performance: any PerformanceRecording = PerformanceMonitor.shared,
        settingsStore: (any SettingsStore)? = nil,
        draftAutosaveWindow: Duration = .milliseconds(800)
    ) {
        self.scan = scan
        self.plan = plan
        self.store = store
        self.furniture = furniture
        self.locale = locale
        self.lengthUnit = lengthUnit
        self.onScanChanged = onScanChanged
        self.validator = validator
        self.saveCoalescer = LayoutSaveCoalescer(window: saveCoalescingWindow)
        self.performance = performance
        self.draftAutosaveWindow = draftAutosaveWindow > .zero ? draftAutosaveWindow : .zero
        // Every stored property has a value from here on, so the assignments below go
        // through the observed setters. `preferencesStore` is still `nil`, so taking over
        // the stored choices does not write them back.
        if let settingsStore {
            let preferences = settingsStore.loadLayoutEditorPreferences().normalized()
            snap = preferences.rotationSnap
            snapSettings = preferences.snapSettings
            preferencesStore = settingsStore
        }
        planRotationDegrees = FloorPlanAxisAligner.mainRotationDegrees(of: plan)
        refreshListRows()
    }

    // MARK: Derived

    public var isSaving: Bool { pendingSaveCount > 0 }

    /// The open layout differs from the stored one and is not auto-saved.
    public var hasUnsavedDraft: Bool { unsavedDraft != nil }

    /// Edits are possible once loaded and while no layout operation runs.
    public var canEdit: Bool { hasLoaded && !isManagingLayouts }

    public var selectedPlacement: FurniturePlacement? {
        guard let id = selectedPlacementID else { return nil }
        return layout?.placement(id: id)
    }

    public var selectedResolved: ResolvedPlacement? {
        guard let id = selectedPlacementID else { return nil }
        return resolution.placements.first { $0.id == id }
    }

    /// Degrees one press of a rotate button turns the selected item.
    public var rotationStepDegrees: Double { snap.stepDegrees ?? Self.freeRotationStepDegrees }

    /// Input of `LayoutPlanOverlay.shapes(for:transform:selectedID:)`: placements with a
    /// catalog item, in drawing order.
    public var overlayPlacements: [ResolvedPlacement] { resolution.placements }

    var scanFolder: URL { store.folderURL(id: scan.id, kind: scan.kind) }

    // MARK: Loading

    /// Reads the catalog and the layout names, and opens the first layout if none is open.
    /// Never writes. Safe to call again; the newest call wins. A draft is kept as it is
    /// (only re-resolved against the new catalog).
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        // A layout created or renamed a moment ago must be on disk before it is listed.
        await waitForPendingWrites()
        guard generation == loadGeneration else { return }

        let furniture = self.furniture
        let folder = scanFolder
        let performance = self.performance
        let snapshot = await Self.run { () -> LoadSnapshot in
            LoadSnapshot(
                catalog: Result { try furniture.loadCatalog() },
                names: Result {
                    try performance.measure(.layoutLoad) { try furniture.layoutStore.layoutNames(inScanFolder: folder) }
                }
            )
        }
        guard generation == loadGeneration else { return }

        var problems: [String] = []
        switch snapshot {
        case .success(let snapshot):
            switch snapshot.catalog {
            case .success(let loaded): catalog = loaded
            case .failure(let error): problems.append(Self.userMessage(for: error))
            }
            switch snapshot.names {
            case .success(let names): layoutNames = names
            case .failure(let error): problems.append(Self.userMessage(for: error))
            }
        case .failure(let error):
            problems.append(Self.userMessage(for: error))
        }
        if !problems.isEmpty { errorMessage = problems.joined(separator: "\n") }

        if unsavedDraft != nil {
            setLayout(layout)
        } else if let current = layout, Self.contains(layoutNames, current.name) {
            setLayout(current)
        } else if let first = layoutNames.first {
            await openLayout(named: first)
            guard generation == loadGeneration else { return }
        } else {
            openGeneration += 1
            setLayout(nil)
        }
        isLoading = false
        hasLoaded = true
        // Once per editor: a draft autosaved before the app was closed is offered again.
        await checkForStoredDraft()
    }

    /// Re-reads the catalog only (e.g. after the catalog picker added or edited items).
    public func reloadCatalog() async {
        catalogGeneration += 1
        let generation = catalogGeneration
        let furniture = self.furniture
        let result = await Self.run { try furniture.loadCatalog() }
        guard generation == catalogGeneration else { return }
        switch result {
        case .success(let loaded):
            catalog = loaded
            setLayout(layout)
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
        }
    }

    /// Call after the floor plan was re-read or edited. Never writes a layout and never
    /// moves furniture; the items are validated against the new plan. A running gesture
    /// was prepared for the old plan and is cancelled.
    public func planDidChange(_ plan: FloorPlan) {
        guard plan != self.plan else { return }
        cancelGesture()
        self.plan = plan
        scheduleValidation()
    }

    /// Call after the scan was renamed or its files changed elsewhere.
    public func scanDidChange(_ meta: ScanMeta) {
        scan = meta
    }

    public func dismissError() { errorMessage = nil }

    public func dismissStatus() { statusMessage = nil }

    // MARK: Selection

    /// Selects the topmost item under `point` (plan metres), or clears the selection.
    @discardableResult
    public func select(atPlanPoint point: PlanPoint, tolerance: Double = 0) -> UUID? {
        let hit = LayoutMath.hitTest(point, in: resolution.placements, tolerance: tolerance)
        selectedPlacementID = hit
        return hit
    }

    /// Selects the item under a tap in the 2D plan, with `touchTolerancePoints` of slack.
    @discardableResult
    public func select(atViewPoint point: CGPoint, transform: PlanLayout.ViewTransform) -> UUID? {
        select(atPlanPoint: transform.planPoint(point), tolerance: Self.toleranceMeters(for: transform))
    }

    /// Selects a placement (e.g. from the list); also works for a missing item.
    public func select(placementID: UUID?) {
        guard let placementID else {
            selectedPlacementID = nil
            return
        }
        guard layout?.placement(id: placementID) != nil else { return }
        selectedPlacementID = placementID
    }

    // MARK: Adding

    /// Places `item` in the middle of `roomID` (or the selected item's room, or the first
    /// one), parallel to the plan's main walls and beside an item already standing there.
    /// Creates the first layout when the scan has none, selects the item and saves.
    /// - Returns: `false` when nothing was added.
    @discardableResult
    public func add(_ item: FurnitureItem, roomID: UUID? = nil) async -> Bool {
        guard canEdit else { return false }
        if layout == nil {
            guard await createLayout() else { return false }
        }
        if catalog.item(id: item.id) == nil {
            // The picker may just have created it; re-read so it resolves.
            await reloadCatalog()
            if catalog.item(id: item.id) == nil {
                catalog = FurnitureCatalog(userItems: catalog.items + [item], builtInItems: [])
            }
        }
        guard canEdit, let current = layout else { return false }
        let selectedRoomID = selectedPlacement.flatMap { LayoutMath.roomID(containing: $0.position, in: plan) }
        let position = LayoutMath.defaultPosition(
            in: plan,
            roomID: roomID ?? selectedRoomID,
            avoiding: current.placements.map(\.position)
        )
        let placement = FurniturePlacement(
            itemID: item.id,
            position: position,
            rotationDegrees: LayoutMath.normalizedDegrees(planRotationDegrees),
            roomID: LayoutMath.roomID(containing: position, in: plan)
        )
        let updated = current.adding(placement)
        recordUndoStep(before: current)
        setLayout(updated)
        selectedPlacementID = placement.id
        persist(updated)
        return true
    }

    // MARK: Deleting

    public func deleteSelected() {
        guard let id = selectedPlacementID else { return }
        removePlacement(id: id)
    }

    /// Removes one placement (also a missing one) and saves. A locked placement stays.
    public func removePlacement(id: UUID) {
        guard canEdit, let current = layout, let placement = current.placement(id: id), !placement.isLocked else {
            return
        }
        let updated = current.removing(id: id)
        if selectedPlacementID == id { selectedPlacementID = nil }
        recordUndoStep(before: current)
        setLayout(updated)
        persist(updated)
    }

    /// Removes every placement whose item is no longer in the catalog (locked ones too)
    /// and saves.
    public func removeMissingPlacements() {
        guard canEdit, let current = layout, !resolution.missing.isEmpty else { return }
        let missingIDs = Set(resolution.missing.map(\.id))
        var updated = current
        updated.placements.removeAll { missingIDs.contains($0.id) }
        if let selected = selectedPlacementID, missingIDs.contains(selected) { selectedPlacementID = nil }
        recordUndoStep(before: current)
        setLayout(updated)
        persist(updated)
    }

    // MARK: Editing helpers

    func clampedToPlan(_ point: PlanPoint) -> PlanPoint {
        guard let bounds = plan.bounds else { return point }
        return LayoutMath.clamped(point, to: bounds, margin: Self.dragMarginMeters)
    }

    /// A finished edit of one placement: updates its room, records one undo step and
    /// saves (coalesced for repeated button presses).
    func commit(_ placement: FurniturePlacement, coalescingSave: Bool = false) {
        guard let current = layout else { return }
        var updatedPlacement = placement
        updatedPlacement.roomID = LayoutMath.roomID(containing: placement.position, in: plan)
        let updated = current.replacing(updatedPlacement)
        recordUndoStep(before: current)
        setLayout(updated)
        if coalescingSave {
            persistCoalesced(updated)
        } else {
            persist(updated)
        }
    }

    /// Makes `layout` the open one, recomputes everything derived from it and starts a
    /// full validation. Ends a running gesture whose placement is gone; closing the
    /// layout (`nil`) also forgets the undo history.
    func setLayout(_ layout: FurnitureLayout?) {
        self.layout = layout
        guard let layout else {
            resolution = LayoutMath.Resolution()
            priceSummary = LayoutPriceSummary()
            refreshLayoutDerivedData()
            selectedPlacementID = nil
            endGestureWithoutCommit()
            clearHistory()
            scheduleValidation()
            return
        }
        resolution = LayoutMath.resolve(layout, catalog: catalog)
        priceSummary = LayoutPricing.summary(for: resolution.placements)
        refreshLayoutDerivedData()
        if let selected = selectedPlacementID, layout.placement(id: selected) == nil {
            selectedPlacementID = nil
        }
        if let session = gesture, layout.placement(id: session.placementID) == nil {
            endGestureWithoutCommit()
        }
        scheduleValidation()
        // In draft mode nothing is saved to the layout file; the draft file follows.
        scheduleDraftAutosave()
    }

    static func toleranceMeters(for transform: PlanLayout.ViewTransform) -> Double {
        guard transform.scale.isFinite, transform.scale > 0 else { return 0 }
        return touchTolerancePoints / transform.scale
    }

    // MARK: Saving

    /// Saves `layout` after every earlier write. Does nothing in draft mode: the draft
    /// stays in memory until it is saved or discarded.
    func persist(_ layout: FurnitureLayout) {
        guard unsavedDraft == nil else { return }
        pendingSaveCount += 1
        enqueueSave(layout)
    }

    /// `persist` for repeated button edits: presses within the coalescing window are
    /// written once, with the newest layout. `pendingSaveCount` counts the pending write
    /// from the first press, so `isSaving` is `true` at once.
    func persistCoalesced(_ layout: FurnitureLayout) {
        guard unsavedDraft == nil else { return }
        guard !saveCoalescer.isImmediate else {
            persist(layout)
            return
        }
        if !saveCoalescer.hasPending { pendingSaveCount += 1 }
        saveCoalescer.submit(layout) { [weak self] pending in
            self?.enqueueSave(pending)
        }
    }

    /// Writes a coalesced save now (before any other write is enqueued).
    func flushCoalescedSave() {
        saveCoalescer.flush()
    }

    /// The write of `persist`; `pendingSaveCount` was already incremented for it.
    private func enqueueSave(_ layout: FurnitureLayout) {
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let performance = self.performance
        enqueueWrite { [weak self] in
            let result = await LayoutEditorViewModel.run {
                try performance.measure(.layoutSave, count: layout.placements.count) {
                    try layoutStore.saveLayout(layout, inScanFolder: folder)
                }
            }
            guard let self else { return }
            self.pendingSaveCount -= 1
            switch result {
            case .success:
                await self.syncFileListIfNeeded()
            case .failure(let error):
                self.errorMessage = LayoutEditorViewModel.userMessage(for: error)
            }
        }
    }

    /// Runs `operation` after every write enqueued before it (and after a pending
    /// coalesced save, which is written first).
    @discardableResult
    func enqueueWrite<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async -> T) -> Task<T, Never> {
        flushCoalescedSave()
        let previous = writeChain
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        writeChain = Task { @MainActor in _ = await task.value }
        return task
    }

    /// Suspends until every write enqueued so far (and any enqueued meanwhile) finished.
    /// A pending coalesced save is written first.
    public func waitForPendingWrites() async {
        flushCoalescedSave()
        flushDraftAutosave()
        while let chain = writeChain {
            await chain.value
            if chain == writeChain {
                writeChain = nil
                return
            }
        }
    }

    /// Adds `layouts` to `meta.files` after the scan's first layout file was written and
    /// reports the new meta. A failure is not shown: the next write tries again.
    func syncFileListIfNeeded() async {
        guard !scan.files.contains(RoomScanLayout.layoutsDirectoryName) else { return }
        let store = self.store
        let id = scan.id
        let kind = scan.kind
        // `nil` keeps the existing thumbnail.
        let result = await Self.run { try store.syncFileList(id: id, kind: kind, thumbnailFile: nil) }
        guard case .success(let meta) = result, meta.id == scan.id else { return }
        scan = meta
        onScanChanged(meta)
    }

    /// Remembers `snap` and `snapSettings`. Nothing is written when they already are the
    /// stored ones.
    private func persistEditorPreferences() {
        guard let preferencesStore else { return }
        let preferences = LayoutEditorPreferences(rotationSnap: snap, snapSettings: snapSettings).normalized()
        guard preferences != preferencesStore.loadLayoutEditorPreferences() else { return }
        preferencesStore.saveLayoutEditorPreferences(preferences)
    }

    // MARK: Opening

    /// Loads and opens the layout `name` (after pending writes). The newest open wins.
    func openLayout(named name: String) async {
        openGeneration += 1
        let generation = openGeneration
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let performance = self.performance
        let result = await Self.run { () throws -> FurnitureLayout in
            let token = performance.begin(.layoutLoad)
            let loaded = try layoutStore.loadLayout(named: name, inScanFolder: folder)
            performance.end(token, count: loaded.placements.count)
            return loaded
        }
        guard generation == openGeneration else { return }
        switch result {
        case .success(let loaded):
            selectedPlacementID = nil
            clearHistory()
            setLayout(loaded)
        case .failure(let error):
            errorMessage = Self.userMessage(for: error)
            if let current = layout, Self.same(current.name, name) { setLayout(nil) }
        }
    }

    // MARK: Helpers

    struct LoadSnapshot: Sendable {
        var catalog: Result<FurnitureCatalog, any Error>
        var names: Result<[String], any Error>
    }

    /// `BlockingWork.run` with the outcome as a value.
    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async -> Result<T, any Error> {
        do {
            return .success(try await BlockingWork.run(work))
        } catch {
            return .failure(error)
        }
    }

    static func userMessage(for error: any Error) -> String {
        if let localized = error as? any LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    /// Layout names are compared trimmed and without case, like the stores do.
    static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    static func contains(_ names: [String], _ name: String) -> Bool {
        names.contains { same($0, name) }
    }
}
