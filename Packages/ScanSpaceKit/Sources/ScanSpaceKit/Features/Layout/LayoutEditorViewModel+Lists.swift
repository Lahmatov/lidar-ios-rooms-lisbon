import Foundation

// The "Placed furniture" and "Detected furniture" lists, the price rows and the VoiceOver
// texts of the layout editor. A locked placement says so in its row ("Locked") and its
// VoiceOver text ("locked").

extension LayoutEditorViewModel {
    /// One VoiceOver sentence for a placement, e.g.
    /// "Sofa, 200.0 cm by 90.0 cm, turned 45 degrees, in Studio".
    public func accessibilityDescription(forPlacement id: UUID) -> String {
        guard let index = placedItemRowIndex[id], placedItemRows.indices.contains(index) else { return "" }
        return placedItemRows[index].accessibilityLabel
    }

    // MARK: Stored rows (Phase 7)

    /// Rebuilds the rows that depend on the layout, the catalog, the plan's rooms and the
    /// unit: the placed and the detected furniture.
    func refreshListRows() {
        refreshPlacedItemRows()
        let detected = makeDetectedObjectRows()
        if detected != detectedObjects { detectedObjects = detected }
    }

    /// Rebuilds everything derived from `resolution` and `priceSummary` (called by `setLayout`).
    func refreshLayoutDerivedData() {
        let prices = makePriceRows()
        if prices != priceRows { priceRows = prices }
        let madeSolids = LayoutSolidBuilder.solids(for: resolution.placements)
        if madeSolids != solids { solids = madeSolids }
        refreshPlacedItemRows()
    }

    private func refreshPlacedItemRows() {
        let rows = layout?.placements.map(row(for:)) ?? []
        guard rows != placedItemRows else { return }
        placedItemRows = rows
        var index: [UUID: Int] = [:]
        for (position, row) in rows.enumerated() where index[row.id] == nil {
            index[row.id] = position
        }
        placedItemRowIndex = index
    }

    private func makePriceRows() -> [PriceRow] {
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

    private func makeDetectedObjectRows() -> [DetectedObjectRow] {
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
        let lockedDetail: String? = placement.isLocked ? Self.lockedDetail : nil
        guard let item = catalog.item(id: placement.itemID) else {
            let detail = ["Deleted from the catalog", lockedDetail].compactMap { $0 }.joined(separator: " · ")
            var spoken = "Missing item. It was deleted from the catalog."
            if placement.isLocked { spoken += " Locked." }
            return PlacedItemRow(
                id: placement.id,
                name: "Missing item",
                detail: detail,
                isMissing: true,
                accessibilityLabel: spoken
            )
        }
        let degrees = Int(LayoutMath.normalizedDegrees(placement.rotationDegrees).rounded()) % 360
        let width = length(item.widthMeters)
        let depth = length(item.depthMeters)
        let room = roomName(for: displayedRoomID(for: placement))
        let parts: [String?] = ["\(width) × \(depth)", "\(degrees)°", room, lockedDetail]
        let detail = parts.compactMap { $0 }.joined(separator: " · ")
        var spoken = "\(item.name), \(width) by \(depth), turned \(degrees) degrees"
        if let room { spoken += ", in \(room)" }
        if placement.isLocked { spoken += ", locked" }
        return PlacedItemRow(id: placement.id, name: item.name, detail: detail, isMissing: false, accessibilityLabel: spoken)
    }

    /// The room a row names: the stored one, or, when a plan edit removed that room, the
    /// one that contains the item now. Display only; the layout is not changed.
    private func displayedRoomID(for placement: FurniturePlacement) -> UUID? {
        guard let stored = placement.roomID else { return nil }
        if plan.rooms.contains(where: { $0.id == stored }) { return stored }
        return LayoutMath.roomID(containing: placement.position, in: plan)
    }

    /// Shown in the detail of a locked placement's row.
    static let lockedDetail = "Locked"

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
