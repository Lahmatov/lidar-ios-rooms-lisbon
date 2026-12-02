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
///   placement's `roomID` and saves the layout. Gesture updates in between only change
///   the in-memory layout.
/// - All writes go through one serial chain (`enqueueWrite`), so an older save can never
///   overwrite a newer one, and a rename or delete never overtakes a pending save.
/// - A failed save shows `errorMessage` and keeps the in-memory layout.
///
/// Layout management (create, select, rename, duplicate, delete) is in
/// `LayoutEditorViewModel+Layouts.swift`.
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
    public internal(set) var plan: FloorPlan
    /// Sorted like the Files app.
    public internal(set) var layoutNames: [String] = []
    /// The open layout; `nil` until the scan has one.
    public internal(set) var layout: FurnitureLayout?
    public internal(set) var catalog: FurnitureCatalog = .empty
    /// The open layout split into placements with a catalog item and missing ones.
    public internal(set) var resolution = LayoutMath.Resolution()
    public internal(set) var priceSummary = LayoutPriceSummary()
    public internal(set) var selectedPlacementID: UUID?
    public var snap: RotationSnap = .fine
    /// Unit of the sizes in the lists (from Settings).
    public var lengthUnit: LengthUnit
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
    @ObservationIgnored private var gestureStart: GestureStart?

    /// Pose of the placement when a drag or rotation began, so the gesture works from
    /// its start (no drift) and can be cancelled.
    private struct GestureStart {
        enum Kind { case drag, rotation }
        var kind: Kind
        var placementID: UUID
        var position: PlanPoint
        var rotationDegrees: Double
    }

    public init(
        scan: ScanMeta,
        plan: FloorPlan,
        store: any ScanStoring,
        furniture: FurnitureServices,
        locale: Locale = .current,
        lengthUnit: LengthUnit = .cm,
        onScanChanged: @escaping @MainActor (ScanMeta) -> Void = { _ in }
    ) {
        self.scan = scan
        self.plan = plan
        self.store = store
        self.furniture = furniture
        self.locale = locale
        self.lengthUnit = lengthUnit
        self.onScanChanged = onScanChanged
    }

    // MARK: Derived

    public var isSaving: Bool { pendingSaveCount > 0 }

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

    /// Input of the 3D view.
    public var solids: [PlacedFurnitureSolid] { LayoutSolidBuilder.solids(for: resolution.placements) }

    var scanFolder: URL { store.folderURL(id: scan.id, kind: scan.kind) }

    // MARK: Loading

    /// Reads the catalog and the layout names, and opens the first layout if none is open.
    /// Never writes. Safe to call again; the newest call wins.
    public func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        // A layout created or renamed a moment ago must be on disk before it is listed.
        await waitForPendingWrites()
        guard generation == loadGeneration else { return }

        let furniture = self.furniture
        let folder = scanFolder
        let snapshot = await Self.run { () -> LoadSnapshot in
            LoadSnapshot(
                catalog: Result { try furniture.loadCatalog() },
                names: Result { try furniture.layoutStore.layoutNames(inScanFolder: folder) }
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

        if let current = layout, Self.contains(layoutNames, current.name) {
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

    /// Call after the floor plan was re-read.
    public func planDidChange(_ plan: FloorPlan) {
        guard plan != self.plan else { return }
        self.plan = plan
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

    /// Places `item` in the middle of `roomID` (or the first room), creating the first
    /// layout when the scan has none, selects it and saves.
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
        let position = LayoutMath.defaultPosition(in: plan, roomID: roomID)
        let placement = FurniturePlacement(
            itemID: item.id,
            position: position,
            rotationDegrees: 0,
            roomID: LayoutMath.roomID(containing: position, in: plan)
        )
        let updated = current.adding(placement)
        setLayout(updated)
        selectedPlacementID = placement.id
        persist(updated)
        return true
    }

    // MARK: Dragging

    /// Starts dragging the topmost item under `point`; does nothing (returns `false`)
    /// when the drag starts on empty floor, so the gesture can be ignored.
    @discardableResult
    public func beginDrag(atPlanPoint point: PlanPoint, tolerance: Double = 0) -> Bool {
        guard canEdit,
              let id = LayoutMath.hitTest(point, in: resolution.placements, tolerance: tolerance),
              let placement = layout?.placement(id: id)
        else { return false }
        selectedPlacementID = id
        gestureStart = GestureStart(
            kind: .drag, placementID: id, position: placement.position, rotationDegrees: placement.rotationDegrees
        )
        return true
    }

    /// `beginDrag(atPlanPoint:)` for a touch in the 2D plan.
    @discardableResult
    public func beginDrag(atViewPoint point: CGPoint, transform: PlanLayout.ViewTransform) -> Bool {
        beginDrag(atPlanPoint: transform.planPoint(point), tolerance: Self.toleranceMeters(for: transform))
    }

    public var isDragging: Bool { gestureStart?.kind == .drag }

    /// Moves the dragged item to its start position plus the drag's total translation,
    /// kept within the plan plus `dragMarginMeters`. Not saved until `endDrag()`.
    public func drag(byViewTranslation translation: CGSize, transform: PlanLayout.ViewTransform) {
        guard let start = gestureStart, start.kind == .drag,
              var placement = layout?.placement(id: start.placementID)
        else { return }
        let moved = LayoutMath.moved(start.position, byViewTranslation: translation, transform: transform)
        placement.position = clampedToPlan(moved)
        replaceInMemory(placement)
    }

    /// Finishes the drag and saves when the item moved.
    public func endDrag() {
        guard let start = gestureStart, start.kind == .drag else { return }
        gestureStart = nil
        guard let placement = layout?.placement(id: start.placementID), placement.position != start.position else {
            return
        }
        commit(placement)
    }

    /// Puts the dragged or rotated item back where the gesture started.
    public func cancelGesture() {
        guard let start = gestureStart else { return }
        gestureStart = nil
        guard var placement = layout?.placement(id: start.placementID) else { return }
        placement.position = start.position
        placement.rotationDegrees = start.rotationDegrees
        replaceInMemory(placement)
    }

    // MARK: Rotating

    /// Starts a rotation gesture on the selected item.
    @discardableResult
    public func beginRotation() -> Bool {
        guard canEdit, let placement = selectedPlacement else { return false }
        gestureStart = GestureStart(
            kind: .rotation,
            placementID: placement.id,
            position: placement.position,
            rotationDegrees: placement.rotationDegrees
        )
        return true
    }

    /// Turns the item to its start rotation plus `degrees` (plan convention: positive is
    /// counter-clockwise seen from above), snapped. Not saved until `endRotation()`.
    public func rotation(byDegrees degrees: Double) {
        guard let start = gestureStart, start.kind == .rotation,
              var placement = layout?.placement(id: start.placementID)
        else { return }
        let target = start.rotationDegrees + degrees
        placement.rotationDegrees = LayoutMath.snappedDegrees(target, snap: snap)
        replaceInMemory(placement)
    }

    /// Finishes the rotation gesture and saves when the item turned.
    public func endRotation() {
        guard let start = gestureStart, start.kind == .rotation else { return }
        gestureStart = nil
        guard let placement = layout?.placement(id: start.placementID),
              placement.rotationDegrees != start.rotationDegrees
        else { return }
        commit(placement)
    }

    /// Turns the selected item by `degrees` (positive is counter-clockwise seen from
    /// above), snapped with the current `snap`, and saves.
    public func rotateSelected(byDegrees degrees: Double) {
        guard let placement = selectedPlacement else { return }
        let target = placement.rotationDegrees + degrees
        setRotation(degrees: target)
    }

    /// Sets the selected item's rotation, snapped with the current `snap`, and saves.
    public func setRotation(degrees: Double) {
        guard canEdit, var placement = selectedPlacement else { return }
        let snapped = LayoutMath.snappedDegrees(degrees, snap: snap)
        guard snapped != placement.rotationDegrees else { return }
        placement.rotationDegrees = snapped
        commit(placement)
    }

    // MARK: Nudging and deleting

    /// Moves the selected item by `dx` / `dz` metres (the non-gesture alternative to
    /// dragging), within the plan plus `dragMarginMeters`, and saves.
    public func nudgeSelected(dx: Double, dz: Double) {
        guard canEdit, dx.isFinite, dz.isFinite, var placement = selectedPlacement else { return }
        let offset = PlanPoint(x: dx, z: dz)
        let target = placement.position + offset
        let clamped = clampedToPlan(target)
        guard clamped != placement.position else { return }
        placement.position = clamped
        commit(placement)
    }

    public func deleteSelected() {
        guard let id = selectedPlacementID else { return }
        removePlacement(id: id)
    }

    /// Removes one placement (also a missing one) and saves.
    public func removePlacement(id: UUID) {
        guard canEdit, let current = layout, current.placement(id: id) != nil else { return }
        let updated = current.removing(id: id)
        if selectedPlacementID == id { selectedPlacementID = nil }
        setLayout(updated)
        persist(updated)
    }

    /// Removes every placement whose item is no longer in the catalog and saves.
    public func removeMissingPlacements() {
        guard canEdit, let current = layout, !resolution.missing.isEmpty else { return }
        let missingIDs = Set(resolution.missing.map(\.id))
        var updated = current
        updated.placements.removeAll { missingIDs.contains($0.id) }
        if let selected = selectedPlacementID, missingIDs.contains(selected) { selectedPlacementID = nil }
        setLayout(updated)
        persist(updated)
    }

    // MARK: Editing helpers

    func clampedToPlan(_ point: PlanPoint) -> PlanPoint {
        guard let bounds = plan.bounds else { return point }
        return LayoutMath.clamped(point, to: bounds, margin: Self.dragMarginMeters)
    }

    /// Replaces the placement in the open layout without saving (gesture updates).
    private func replaceInMemory(_ placement: FurniturePlacement) {
        guard let current = layout else { return }
        setLayout(current.replacing(placement))
    }

    /// A finished edit: updates the room and saves.
    private func commit(_ placement: FurniturePlacement) {
        guard let current = layout else { return }
        var updatedPlacement = placement
        updatedPlacement.roomID = LayoutMath.roomID(containing: placement.position, in: plan)
        let updated = current.replacing(updatedPlacement)
        setLayout(updated)
        persist(updated)
    }

    /// Makes `layout` the open one and recomputes everything derived from it.
    func setLayout(_ layout: FurnitureLayout?) {
        self.layout = layout
        guard let layout else {
            resolution = LayoutMath.Resolution()
            priceSummary = LayoutPriceSummary()
            selectedPlacementID = nil
            gestureStart = nil
            return
        }
        resolution = LayoutMath.resolve(layout, catalog: catalog)
        priceSummary = LayoutPricing.summary(for: resolution.placements)
        if let selected = selectedPlacementID, layout.placement(id: selected) == nil {
            selectedPlacementID = nil
        }
        if let start = gestureStart, layout.placement(id: start.placementID) == nil {
            gestureStart = nil
        }
    }

    static func toleranceMeters(for transform: PlanLayout.ViewTransform) -> Double {
        guard transform.scale.isFinite, transform.scale > 0 else { return 0 }
        return touchTolerancePoints / transform.scale
    }

    // MARK: Saving

    /// Saves `layout` after every earlier write.
    func persist(_ layout: FurnitureLayout) {
        pendingSaveCount += 1
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        enqueueWrite { [weak self] in
            let result = await LayoutEditorViewModel.run {
                try layoutStore.saveLayout(layout, inScanFolder: folder)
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

    /// Runs `operation` after every write enqueued before it.
    @discardableResult
    func enqueueWrite<T: Sendable>(_ operation: @escaping @MainActor @Sendable () async -> T) -> Task<T, Never> {
        let previous = writeChain
        let task = Task { @MainActor in
            await previous?.value
            return await operation()
        }
        writeChain = Task { @MainActor in _ = await task.value }
        return task
    }

    /// Suspends until every write enqueued so far (and any enqueued meanwhile) finished.
    public func waitForPendingWrites() async {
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

    // MARK: Opening

    /// Loads and opens the layout `name` (after pending writes). The newest open wins.
    func openLayout(named name: String) async {
        openGeneration += 1
        let generation = openGeneration
        let layoutStore = furniture.layoutStore
        let folder = scanFolder
        let result = await Self.run { try layoutStore.loadLayout(named: name, inScanFolder: folder) }
        guard generation == openGeneration else { return }
        switch result {
        case .success(let loaded):
            selectedPlacementID = nil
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

// MARK: - Lists and accessibility

extension LayoutEditorViewModel {
    /// The open layout's placements in drawing order (last on top), missing ones included.
    public var placedItemRows: [PlacedItemRow] {
        guard let layout else { return [] }
        return layout.placements.map(row(for:))
    }

    /// One VoiceOver sentence for a placement, e.g.
    /// "Sofa, 200.0 cm by 90.0 cm, turned 45 degrees, in Studio".
    public func accessibilityDescription(forPlacement id: UUID) -> String {
        guard let placement = layout?.placement(id: id) else { return "" }
        return row(for: placement).accessibilityLabel
    }

    /// One row per IKEA currency, formatted for the locale.
    public var priceRows: [PriceRow] {
        priceSummary.totals.map { total in
            PriceRow(
                id: total.currencyCode,
                amountText: total.formatted(locale: locale),
                itemCountText: Self.count(total.itemCount, "item", "items")
            )
        }
    }

    /// e.g. "2 items without a price"; `nil` when every IKEA item has one.
    public var unpricedText: String? {
        let count = priceSummary.unpricedCount
        guard count > 0 else { return nil }
        return "\(Self.count(count, "item", "items")) without a price"
    }

    /// RoomPlan's detected furniture, in plan order.
    public var detectedObjects: [DetectedObjectRow] {
        plan.objects.map { object in
            let name = PlanObjectCategory.displayName(for: object.category)
            let size = [object.width, object.depth, object.height].map(length).joined(separator: " × ")
            let room = roomName(for: object.roomID)
            let isInCatalog = catalog.item(id: object.id) != nil
            let canBeAdded = FurnitureItemMapper.item(from: object, id: object.id) != nil
            var spoken = "\(name), \(length(object.width)) by \(length(object.depth)), \(length(object.height)) high"
            if let room { spoken += ", in \(room)" }
            if isInCatalog { spoken += ", already in My furniture" }
            return DetectedObjectRow(
                id: object.id,
                name: name,
                sizeText: size,
                roomName: room,
                isInCatalog: isInCatalog,
                canBeAdded: canBeAdded,
                accessibilityLabel: spoken
            )
        }
    }

    /// Adds a detected object to "My furniture" (source `.roomplan`). The item gets the
    /// object's id, so adding the same object twice never makes a duplicate.
    /// - Returns: the stored item, or `nil` with `errorMessage` set.
    @discardableResult
    public func addDetectedObjectToCatalog(objectID: UUID) async -> FurnitureItem? {
        guard let object = plan.objects.first(where: { $0.id == objectID }) else {
            errorMessage = "This object is no longer in the floor plan."
            return nil
        }
        let name = PlanObjectCategory.displayName(for: object.category)
        if let existing = catalog.item(id: object.id) {
            statusMessage = "“\(existing.name)” is already in My furniture."
            return existing
        }
        guard let item = FurnitureItemMapper.item(from: object, id: object.id) else {
            let lower = Int(FurnitureItem.sizeRangeCm.lowerBound)
            let upper = Int(FurnitureItem.sizeRangeCm.upperBound)
            errorMessage = "“\(name)” can't be added: its measured size is not between \(lower) and \(upper) cm."
            return nil
        }
        guard !addingObjectIDs.contains(objectID) else { return nil }
        addingObjectIDs.insert(objectID)
        defer { addingObjectIDs.remove(objectID) }

        let catalogStore = furniture.catalogStore
        let result = await Self.run { try catalogStore.save(item) }
        switch result {
        case .success(let saved):
            await reloadCatalog()
            statusMessage = "Added “\(saved.name)” to My furniture."
            return saved
        case .failure(let error):
            errorMessage = "“\(name)” couldn't be added to My furniture. \(Self.userMessage(for: error))"
            return nil
        }
    }

    // MARK: Formatting

    private func row(for placement: FurniturePlacement) -> PlacedItemRow {
        guard let item = catalog.item(id: placement.itemID) else {
            return PlacedItemRow(
                id: placement.id,
                name: "Missing item",
                detail: "Deleted from the catalog",
                isMissing: true,
                accessibilityLabel: "Missing item. It was deleted from the catalog."
            )
        }
        let degrees = Int(LayoutMath.normalizedDegrees(placement.rotationDegrees).rounded()) % 360
        let width = length(item.widthMeters)
        let depth = length(item.depthMeters)
        let room = roomName(for: placement.roomID)
        let detail = ["\(width) × \(depth)", "\(degrees)°", room].compactMap { $0 }.joined(separator: " · ")
        var spoken = "\(item.name), \(width) by \(depth), turned \(degrees) degrees"
        if let room { spoken += ", in \(room)" }
        return PlacedItemRow(id: placement.id, name: item.name, detail: detail, isMissing: false, accessibilityLabel: spoken)
    }

    private func roomName(for roomID: UUID?) -> String? {
        guard let roomID, let index = plan.rooms.firstIndex(where: { $0.id == roomID }) else { return nil }
        let trimmed = plan.rooms[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Room \(index + 1)" : trimmed
    }

    private func length(_ meters: Double) -> String {
        lengthUnit.format(meters: meters, locale: locale)
    }

    static func count(_ number: Int, _ singular: String, _ plural: String) -> String {
        "\(number) \(number == 1 ? singular : plural)"
    }
}
