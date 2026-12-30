import Foundation

// The shopping list: the needs of identical products are added up across rooms first,
// then rounded up to whole packs.

extension FinishEstimator {
    private struct ShoppingKey: Hashable {
        var material: EstimateMaterial
        var product: FinishProductKey
    }

    /// One item per product, sorted by material, then name, then first use.
    static func shoppingItems(for lines: [CalculatedLine]) -> [ShoppingItem] {
        var order: [ShoppingKey] = []
        var linesByKey: [ShoppingKey: [CalculatedLine]] = [:]
        for calculated in lines {
            let key = ShoppingKey(material: calculated.line.material, product: calculated.line.productKey)
            if linesByKey[key] == nil { order.append(key) }
            linesByKey[key, default: []].append(calculated)
        }
        let sorted = order.enumerated().sorted { first, second in
            let firstRank = rank(of: first.element.material)
            let secondRank = rank(of: second.element.material)
            if firstRank != secondRank { return firstRank < secondRank }
            // The key's name is already trimmed and lower-cased.
            let firstName = first.element.product.name
            let secondName = second.element.product.name
            if firstName != secondName { return firstName < secondName }
            return first.offset < second.offset
        }
        return sorted.compactMap { shoppingItem(for: $0.element, lines: linesByKey[$0.element] ?? []) }
    }

    /// The price of the whole shopping list. An item without a price, or with rooms that
    /// could not be calculated, makes the total incomplete.
    static func materialsTotal(of items: [ShoppingItem]) -> CostSummary {
        items.reduce(CostSummary.zero) { total, item in
            guard let cost = item.cost else { return total.adding(nil) }
            let priced = total.adding(cost)
            return item.issue == nil ? priced : priced.adding(nil)
        }
    }

    private static func rank(of material: EstimateMaterial) -> Int {
        EstimateMaterial.allCases.firstIndex(of: material) ?? EstimateMaterial.allCases.count
    }

    private static func shoppingItem(for key: ShoppingKey, lines: [CalculatedLine]) -> ShoppingItem? {
        guard let first = lines.first else { return nil }
        let calculated = lines.filter { $0.line.need != nil }
        var issue = lines.compactMap { $0.line.issue }.first
        var assumptions: [String] = []
        if issue != nil, !calculated.isEmpty {
            assumptions.append("Some surfaces could not be calculated and are not included.")
        }

        let need = totalNeed(of: calculated, material: key.material)
        var bought: PurchaseQuantity?
        if let reference = calculated.first {
            let finishes = calculated.map { $0.finish }
            do {
                bought = try purchase(key.material, need: need, reference: reference.finish, finishes: finishes)
            } catch {
                issue = calculationError(error)
            }
            assumptions += packAssumptions(key.material, reference: reference.finish, finishes: finishes)
        }

        return ShoppingItem(
            id: itemID(for: key),
            material: key.material,
            productName: first.line.productName,
            color: key.product.color,
            need: need,
            purchase: bought,
            unitPrice: key.product.unitPrice,
            unitPriceLabel: key.material == .grout ? "per kg" : (key.product.kind.priceUnitLabel ?? ""),
            cost: purchaseCost(of: bought, material: key.material, unitPrice: key.product.unitPrice),
            roomCount: Set(lines.map { $0.sectionID }).count,
            issue: issue,
            assumptions: assumptions
        )
    }

    private static func totalNeed(of lines: [CalculatedLine], material: EstimateMaterial) -> MaterialNeed {
        let unit: QuantityUnit
        switch material {
        case .paint: unit = .litre
        case .wallpaper, .skirting: unit = .meter
        case .tile, .plank: unit = .squareMeter
        case .grout: unit = .kilogram
        }
        let empty = MaterialNeed(unit: unit, net: 0, waste: 0)
        let total = lines.compactMap { $0.line.need }.reduce(empty) { $0.adding($1) }
        return WallpaperCalculator.withMergedStrips(total)
    }

    // MARK: - Packs

    /// `reference` supplies the pack values: they are part of the product key, so every
    /// finish of the item has the same ones. The reserve rolls are not, see
    /// `reservingMost`.
    private static func purchase(
        _ material: EstimateMaterial,
        need: MaterialNeed,
        reference: FinishSpec,
        finishes: [FinishSpec]
    ) throws -> PurchaseQuantity {
        switch reference.product {
        case .noFinish:
            throw FinishCalculationError.invalidMeasurement
        case .paint(let parameters):
            return try PaintCalculator.purchase(for: need, parameters: parameters)
        case .wallpaper(let parameters):
            return try WallpaperCalculator.purchase(for: need, parameters: reservingMost(parameters, finishes: finishes))
        case .tile(let parameters):
            if material == .grout { return try TileCalculator.groutPurchase(for: need) }
            return try TileCalculator.purchase(for: need, parameters: parameters)
        case .plank(let parameters):
            return try PlankCalculator.purchase(for: need, parameters: parameters)
        case .skirting(let parameters):
            return try SkirtingCalculator.purchase(for: need, parameters: parameters)
        }
    }

    /// The reserve is bought once per product: the largest one any room asks for.
    private static func reservingMost(_ parameters: WallpaperParameters, finishes: [FinishSpec]) -> WallpaperParameters {
        var result = parameters
        for finish in finishes {
            guard case .wallpaper(let other) = finish.product else { continue }
            result.reserveRolls = Swift.max(result.reserveRolls, other.reserveRolls)
        }
        return result
    }

    private static func packAssumptions(
        _ material: EstimateMaterial,
        reference: FinishSpec,
        finishes: [FinishSpec]
    ) -> [String] {
        switch reference.product {
        case .noFinish:
            return []
        case .paint(let parameters):
            return PaintCalculator.packAssumptions(parameters)
        case .wallpaper(let parameters):
            return WallpaperCalculator.packAssumptions(reservingMost(parameters, finishes: finishes))
        case .tile(let parameters):
            if material == .grout { return ["Rounded up to whole kilograms (estimate)."] }
            return [TileCalculator.boxAssumption(parameters)]
        case .plank(let parameters):
            return [PlankCalculator.packAssumption(parameters)]
        case .skirting(let parameters):
            return [SkirtingCalculator.boardAssumption(parameters)]
        }
    }

    /// Paint is priced per litre bought, everything else per pack.
    private static func purchaseCost(
        of purchase: PurchaseQuantity?,
        material: EstimateMaterial,
        unitPrice: FurniturePrice?
    ) -> FurniturePrice? {
        guard let purchase else { return nil }
        if material == .paint { return cost(of: purchase.bought, at: unitPrice) }
        return cost(ofCount: purchase.packCount, at: unitPrice)
    }

    /// Unique per product and the same for the same product in every bill. The name comes
    /// last because it is the only part that is free text.
    private static func itemID(for key: ShoppingKey) -> String {
        let product = key.product
        let price = product.unitPrice.map { "\($0.amount) \($0.currencyCode)" } ?? "-"
        let color = [product.color.red, product.color.green, product.color.blue].map { "\($0)" }.joined(separator: ",")
        let pack = product.pack.map { "\($0)" }.joined(separator: ",")
        return [key.material.rawValue, price, color, pack, product.name].joined(separator: "|")
    }
}
