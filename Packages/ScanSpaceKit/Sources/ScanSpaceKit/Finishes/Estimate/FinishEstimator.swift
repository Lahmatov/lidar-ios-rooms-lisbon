import Foundation

/// Builds the bill of quantities from the chosen finishes and the measured surfaces
/// (Phase 8). Pure: the same input always gives the same bill.
///
/// Room rows (`FinishEstimator+Rooms.swift`) show unrounded needs; the shopping list
/// (`FinishEstimator+Shopping.swift`) adds the needs of identical products up first and
/// rounds to whole packs afterwards (docs/adr/0005).
public enum FinishEstimator {
    /// - Parameters:
    ///   - document: the finishes; entries for rooms or wall faces that are not in
    ///     `report` are ignored.
    ///   - report: `SurfaceAreaEngine.measure` of the plan, made with
    ///     `document.assumedWallHeight`.
    ///   - furniture: the furniture to list, empty to leave it out.
    public static func makeBill(
        document: FinishesDocument,
        report: PlanSurfaceReport,
        furniture: [FurnitureCostInput] = []
    ) -> BillOfQuantities {
        var sections: [EstimateRoomSection] = []
        var calculated: [CalculatedLine] = []
        for room in report.rooms {
            guard let roomID = room.roomID, let finishes = document.room(id: roomID) else { continue }
            let lines = calculatedLines(for: room, finishes: finishes)
            guard !lines.isEmpty else { continue }
            sections.append(section(for: room, lines: lines.map { $0.line }))
            calculated += lines
        }
        let shopping = shoppingItems(for: calculated)
        let furnitureList = furnitureRows(for: furniture)
        let materials = materialsTotal(of: shopping)
        let furnitureCost = furnitureList.reduce(CostSummary.zero) { $0.adding($1.cost) }
        return BillOfQuantities(
            rooms: sections,
            shoppingList: shopping,
            furniture: furnitureList,
            materialsTotal: materials,
            furnitureTotal: furnitureCost,
            grandTotal: materials.merging(furnitureCost),
            assumptions: billAssumptions(document: document, sections: sections, lines: calculated)
        )
    }

    /// The placed items of a layout as furniture input: one entry per catalog item,
    /// counted, in order of first appearance.
    public static func furnitureInputs(for placements: [ResolvedPlacement]) -> [FurnitureCostInput] {
        var order: [UUID] = []
        var inputs: [UUID: FurnitureCostInput] = [:]
        for resolved in placements {
            let item = resolved.item
            if inputs[item.id] == nil {
                order.append(item.id)
                inputs[item.id] = FurnitureCostInput(name: item.name, quantity: 0, unitPrice: item.price)
            }
            inputs[item.id]?.quantity += 1
        }
        return order.compactMap { inputs[$0] }
    }

    // MARK: - Money

    /// `quantity / unitsPerPrice` times `unitPrice`, rounded like every stored price;
    /// `nil` without a price (or for a quantity that cannot be priced).
    static func cost(of quantity: Double, at unitPrice: FurniturePrice?, unitsPerPrice: Double = 1) -> FurniturePrice? {
        guard let unitPrice, quantity.isFinite, unitsPerPrice.isFinite, unitsPerPrice > 0 else { return nil }
        let exact = Decimal(quantity) * unitPrice.amount / Decimal(unitsPerPrice)
        return FurniturePrice(amount: FurniturePrice.rounded(exact), currencyCode: unitPrice.currencyCode)
    }

    /// `count` whole packs or pieces at `unitPrice`.
    static func cost(ofCount count: Int, at unitPrice: FurniturePrice?) -> FurniturePrice? {
        guard let unitPrice else { return nil }
        let exact = Decimal(count) * unitPrice.amount
        return FurniturePrice(amount: FurniturePrice.rounded(exact), currencyCode: unitPrice.currencyCode)
    }

    // MARK: - Furniture

    private static func furnitureRows(for furniture: [FurnitureCostInput]) -> [FurnitureCostRow] {
        furniture.filter { $0.quantity > 0 }.enumerated().map { index, input in
            FurnitureCostRow(
                id: index,
                name: input.name,
                quantity: input.quantity,
                unitPrice: input.unitPrice,
                cost: cost(ofCount: input.quantity, at: input.unitPrice)
            )
        }
    }

    // MARK: - Statements for the whole bill

    private static func billAssumptions(
        document: FinishesDocument,
        sections: [EstimateRoomSection],
        lines: [CalculatedLine]
    ) -> [String] {
        guard !lines.isEmpty else { return [] }
        var sentences = [
            "The materials total prices whole packs, so it can be higher than the sum of the room subtotals.",
        ]
        if lines.contains(where: { $0.surface == .ceiling }) {
            sentences.append("Ceilings are taken as flat, with the area of the floor.")
        }
        let assumedRooms = Set(sections.filter { $0.usesAssumedHeight }.map { $0.id })
        if lines.contains(where: { $0.surface == .wall && assumedRooms.contains($0.sectionID) }) {
            let height = AssumptionText.number(document.assumedWallHeight)
            sentences.append("Rooms without walls in the plan use an assumed wall height of \(height) m (estimate).")
        }
        let incompleteRooms = Set(sections.filter { $0.missingWallLength > 0 }.map { $0.id })
        if lines.contains(where: { $0.surface == .wall && incompleteRooms.contains($0.sectionID) }) {
            sentences.append(
                "Part of some rooms' outline has no wall in the scan. If there is a wall, the wall quantities are too low."
            )
        }
        sentences.append("Values marked (estimate) are typical defaults. Replace them with the values of your product.")
        return sentences
    }
}
