import Foundation

// The display rows of the estimate screen (Phase 8): plain strings made once from a
// `BillOfQuantities`, so the views neither format nor calculate anything. Areas are
// square metres, long lengths metres; small lengths (ceiling height, wallpaper strips)
// follow the length unit of the settings.

/// A label with its formatted value.
public struct FinishEstimateValue: Identifiable, Equatable, Sendable {
    /// Unique within a row.
    public var title: String
    public var value: String

    public var id: String { title }

    public init(_ title: String, _ value: String) {
        self.title = title
        self.value = value
    }
}

/// One row: a finish of a room, a product of the shopping list or a piece of furniture.
public struct FinishEstimateRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var values: [FinishEstimateValue]
    /// Why there is no quantity; `nil` when there is one.
    public var issueText: String?
    public var notes: [String]
    /// The whole row as sentences, for VoiceOver.
    public var spokenText: String
}

/// The total of one kind of cost, one amount per currency (never added together).
public struct FinishEstimateTotalRow: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var amounts: [String]
    /// `FinishEstimateText.incompleteTotal` when a price is missing.
    public var incompleteText: String?
    public var spokenText: String
}

public struct FinishEstimateRoomRows: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var areas: [FinishEstimateValue]
    public var assumedHeightNote: String?
    /// Part of the outline has no wall in the scan; also spoken with the wall rows.
    public var missingWallsNote: String?
    public var rows: [FinishEstimateRow]
    public var subtotal: FinishEstimateTotalRow?
}

/// Everything the estimate screen lists.
public struct FinishEstimateContent: Equatable, Sendable {
    public var rooms: [FinishEstimateRoomRows] = []
    public var shopping: [FinishEstimateRow] = []
    public var furniture: [FinishEstimateRow] = []
    public var totals: [FinishEstimateTotalRow] = []
    public var assumptions: [String] = []
    /// Nothing is chosen and no furniture is included. Wall works do not count.
    public var isEmpty = true
    /// "Demolished" and "Built"; empty when no wall is demolished or built.
    public var wallWorks: [FinishEstimateRow] = []

    public static let empty = FinishEstimateContent()
}

/// Builds `FinishEstimateContent` from a bill.
public struct FinishEstimateRows: Sendable {
    public var lengthUnit: LengthUnit
    public var locale: Locale

    public init(lengthUnit: LengthUnit, locale: Locale = .current) {
        self.lengthUnit = lengthUnit
        self.locale = locale
    }

    public func content(
        for bill: BillOfQuantities,
        wallWorks: WallWorksSummary = .none
    ) -> FinishEstimateContent {
        FinishEstimateContent(
            rooms: bill.rooms.map { roomRows($0) },
            shopping: bill.shoppingList.map { shoppingRow($0) },
            furniture: bill.furniture.map { furnitureRow($0) },
            totals: totals(for: bill),
            assumptions: bill.assumptions,
            isEmpty: bill.isEmpty,
            wallWorks: wallWorksRows(wallWorks)
        )
    }

    // MARK: Rooms

    private func roomRows(_ room: EstimateRoomSection) -> FinishEstimateRoomRows {
        var areas: [FinishEstimateValue] = []
        if room.floorArea > 0 {
            areas.append(FinishEstimateValue("Floor area", quantity(room.floorArea, .squareMeter)))
        }
        areas.append(FinishEstimateValue("Wall area without openings", quantity(room.wallArea, .squareMeter)))
        if room.floorArea > 0 {
            areas.append(FinishEstimateValue("Perimeter", quantity(room.perimeter, .meter)))
        }
        if let height = room.ceilingHeight {
            areas.append(FinishEstimateValue("Ceiling height", lengthUnit.format(meters: height, locale: locale)))
        }
        let missingWalls = room.missingWallsNote(unit: lengthUnit, locale: locale)
        return FinishEstimateRoomRows(
            id: room.id,
            name: room.name,
            areas: areas,
            assumedHeightNote: room.usesAssumedHeight ? FinishEstimateText.assumedHeightNote : nil,
            missingWallsNote: missingWalls,
            rows: room.lines.map { lineRow($0, missingWallsNote: missingWalls) },
            subtotal: totalRow(id: "subtotal-\(room.id)", title: "Room subtotal", summary: room.subtotal)
        )
    }

    private func lineRow(_ line: EstimateLine, missingWallsNote: String?) -> FinishEstimateRow {
        let material = line.material.displayName
        let subtitle = line.productName == material ? material : "\(line.productName), \(material)"
        var values = [FinishEstimateValue("Measured", quantity(line.basis, line.basisUnit))]
        var spoken = ["\(line.surfaceTitle), \(subtitle)", "Measured \(spokenQuantity(line.basis, line.basisUnit))"]
        if let need = line.need {
            values += needValues(need)
            spoken += spokenNeed(need)
            let cost = line.cost.map { FinishNumberFormat.money($0, locale: locale) } ?? FinishEstimateText.missingPrice
            values.append(FinishEstimateValue("Cost", cost))
            spoken.append("Cost \(cost)")
        }
        let issue = line.issue.map { issueText($0) }
        if let issue { spoken.append(issue) }
        if line.surface == .wall, let missingWallsNote { spoken.append(missingWallsNote) }
        spoken += line.assumptions
        return FinishEstimateRow(
            id: line.id,
            title: line.surfaceTitle,
            subtitle: subtitle,
            values: values,
            issueText: issue,
            notes: line.assumptions,
            spokenText: sentences(spoken)
        )
    }

    // MARK: Shopping list and furniture

    private func shoppingRow(_ item: ShoppingItem) -> FinishEstimateRow {
        let material = item.material.displayName
        let title = item.productName == material ? material : "\(item.productName), \(material)"
        let rooms = item.roomCount == 1 ? "1 room" : "\(item.roomCount) rooms"
        var values = needValues(item.need)
        var spoken = [title, "Used in \(rooms)"] + spokenNeed(item.need)
        if let purchase = item.purchase {
            values.append(FinishEstimateValue("Buy", packsText(purchase, unit: item.need.unit)))
            spoken.append("Buy \(spokenPacks(purchase, unit: item.need.unit))")
        }
        let unitPrice = item.unitPrice.map {
            "\(FinishNumberFormat.money($0, locale: locale)) \(item.unitPriceLabel)"
        } ?? FinishEstimateText.missingPrice
        values.append(FinishEstimateValue("Unit price", unitPrice))
        spoken.append("Unit price \(unitPrice)")
        if item.purchase != nil {
            let cost = item.cost.map { FinishNumberFormat.money($0, locale: locale) } ?? FinishEstimateText.missingPrice
            values.append(FinishEstimateValue("Cost", cost))
            spoken.append("Cost \(cost)")
        }
        let issue = item.issue.map { issueText($0) }
        if let issue { spoken.append(issue) }
        spoken += item.assumptions
        return FinishEstimateRow(
            id: item.id,
            title: title,
            subtitle: "Used in \(rooms)",
            values: values,
            issueText: issue,
            notes: item.assumptions,
            spokenText: sentences(spoken)
        )
    }

    private func furnitureRow(_ row: FurnitureCostRow) -> FinishEstimateRow {
        let unitPrice = row.unitPrice.map { FinishNumberFormat.money($0, locale: locale) } ?? FinishEstimateText.missingPrice
        let cost = row.cost.map { FinishNumberFormat.money($0, locale: locale) } ?? FinishEstimateText.missingPrice
        return FinishEstimateRow(
            id: "furniture-\(row.id)",
            title: row.name,
            subtitle: nil,
            values: [
                FinishEstimateValue("Quantity", "\(row.quantity)"),
                FinishEstimateValue("Unit price", unitPrice),
                FinishEstimateValue("Cost", cost),
            ],
            issueText: nil,
            notes: [],
            spokenText: sentences([row.name, "Quantity \(row.quantity)", "Unit price \(unitPrice)", "Cost \(cost)"])
        )
    }

    // MARK: Totals

    private func totals(for bill: BillOfQuantities) -> [FinishEstimateTotalRow] {
        var rows: [FinishEstimateTotalRow?] = []
        if !bill.furniture.isEmpty {
            rows.append(totalRow(id: "materials", title: "Materials", summary: bill.materialsTotal))
            rows.append(totalRow(id: "furniture", title: "Furniture", summary: bill.furnitureTotal))
        }
        rows.append(totalRow(id: "total", title: "Total", summary: bill.grandTotal))
        return rows.compactMap { $0 }
    }

    /// `nil` when there is nothing priced and nothing missing.
    private func totalRow(id: String, title: String, summary: CostSummary) -> FinishEstimateTotalRow? {
        guard !summary.isEmpty else { return nil }
        var amounts = summary.totals.map { FinishNumberFormat.money($0, locale: locale) }
        if amounts.isEmpty { amounts = [FinishEstimateText.missingPrice] }
        let incomplete = summary.isComplete ? nil : FinishEstimateText.incompleteTotal
        var spoken = ["\(title): \(amounts.joined(separator: " and, separately, "))"]
        if let incomplete { spoken.append(incomplete) }
        return FinishEstimateTotalRow(
            id: id, title: title, amounts: amounts, incompleteText: incomplete, spokenText: sentences(spoken)
        )
    }

    // MARK: Quantities

    private func needValues(_ need: MaterialNeed) -> [FinishEstimateValue] {
        var values = [
            FinishEstimateValue("Net need", quantity(need.net, need.unit)),
            FinishEstimateValue("Waste", quantity(need.waste, need.unit)),
            FinishEstimateValue("Total need", quantity(need.total, need.unit)),
        ]
        if !need.strips.isEmpty {
            let strips = stripGroups(need.strips).map {
                "\($0.count) x \(lengthUnit.format(meters: $0.cutLength, locale: locale))"
            }
            values.append(FinishEstimateValue("Strips", strips.joined(separator: " + ")))
        }
        return values
    }

    private func spokenNeed(_ need: MaterialNeed) -> [String] {
        var parts = [
            "Net need \(spokenQuantity(need.net, need.unit))",
            "Waste \(spokenQuantity(need.waste, need.unit))",
            "Total need \(spokenQuantity(need.total, need.unit))",
        ]
        for group in stripGroups(need.strips) {
            let noun = group.count == 1 ? "strip" : "strips"
            parts.append("\(group.count) \(noun) of \(lengthUnit.format(meters: group.cutLength, locale: locale))")
        }
        return parts
    }

    /// Strips of the same length (several rooms) counted together, longest first.
    private func stripGroups(_ strips: [WallpaperStripGroup]) -> [WallpaperStripGroup] {
        var counts: [Double: Int] = [:]
        for group in strips { counts[group.cutLength, default: 0] += group.count }
        return counts.keys.sorted(by: >).map { WallpaperStripGroup(cutLength: $0, count: counts[$0] ?? 0) }
    }

    /// "2 x 5 L + 1 x 1 L" for cans, "3 boxes of 1.44 m²" for other packs.
    private func packsText(_ purchase: PurchaseQuantity, unit: QuantityUnit) -> String {
        switch purchase.packUnit {
        case .kilogram:
            return quantity(purchase.bought, .kilogram)
        case .can:
            return purchase.packs.map { "\($0.count) x \(quantity($0.size, unit))" }.joined(separator: " + ")
        case .roll, .box, .pack, .board:
            return purchase.packs
                .map { "\($0.count) \(purchase.packUnit.label(count: $0.count)) of \(quantity($0.size, unit))" }
                .joined(separator: " + ")
        }
    }

    private func spokenPacks(_ purchase: PurchaseQuantity, unit: QuantityUnit) -> String {
        if purchase.packUnit == .kilogram { return spokenQuantity(purchase.bought, .kilogram) }
        return purchase.packs
            .map { "\($0.count) \(purchase.packUnit.label(count: $0.count)) of \(spokenQuantity($0.size, unit))" }
            .joined(separator: " and ")
    }

    func quantity(_ value: Double, _ unit: QuantityUnit) -> String {
        FinishNumberFormat.quantity(value, unit: unit, locale: locale)
    }

    func spokenQuantity(_ value: Double, _ unit: QuantityUnit) -> String {
        let digits: Int
        let word: String
        switch unit {
        case .litre:
            digits = 1
            word = "litres"
        case .squareMeter:
            digits = 2
            word = "square metres"
        case .meter:
            digits = 2
            word = "metres"
        case .kilogram:
            digits = 1
            word = "kilograms"
        }
        let number = FinishNumberFormat.string(value, maxFractionDigits: digits, locale: locale)
        // "1 litre", not "1 litres".
        return "\(number) \(number == "1" ? String(word.dropLast()) : word)"
    }

    private func issueText(_ error: FinishCalculationError) -> String {
        let message = error.errorDescription ?? "This quantity could not be calculated."
        guard case .wallTallerThanRoll(let cutLength, let rollLength) = error else { return message }
        let cut = lengthUnit.format(meters: cutLength, locale: locale)
        let roll = lengthUnit.format(meters: rollLength, locale: locale)
        return "\(message) A strip is \(cut) and the roll is \(roll)."
    }

    /// Joins parts into sentences without doubling full stops.
    func sentences(_ parts: [String]) -> String {
        parts.map { $0.hasSuffix(".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}
