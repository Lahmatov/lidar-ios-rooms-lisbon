import Foundation

// The results of the material estimate (Phase 8): what one surface needs, what is
// bought for a product, and the bill of quantities built from both. Plain values; the
// calculators and `FinishEstimator` fill them, the screens and the exports only read
// them. Quantities are in metres, square metres, litres and kilograms; money is
// `Decimal` and is never added across currencies.

/// The unit a need is measured in.
public enum QuantityUnit: String, CaseIterable, Sendable {
    case litre
    case squareMeter
    case meter
    case kilogram

    public var symbol: String {
        switch self {
        case .litre: "L"
        case .squareMeter: "m²"
        case .meter: "m"
        case .kilogram: "kg"
        }
    }
}

/// What a product is bought in.
public enum PackUnit: String, CaseIterable, Sendable {
    case can
    case roll
    case box
    case pack
    case board
    case kilogram

    /// "1 can", "3 cans"; kilograms as "kg".
    public func label(count: Int) -> String {
        let singular = count == 1
        switch self {
        case .can: return singular ? "can" : "cans"
        case .roll: return singular ? "roll" : "rolls"
        case .box: return singular ? "box" : "boxes"
        case .pack: return singular ? "pack" : "packs"
        case .board: return singular ? "board" : "boards"
        case .kilogram: return "kg"
        }
    }
}

/// The materials the estimate lists: the finish kinds that are bought, plus grout.
public enum EstimateMaterial: String, CaseIterable, Sendable {
    case paint
    case wallpaper
    case tile
    case grout
    case plank
    case skirting

    public var displayName: String {
        switch self {
        case .paint: "Paint"
        case .wallpaper: "Wallpaper"
        case .tile: "Tile"
        case .grout: "Grout"
        case .plank: "Plank flooring"
        case .skirting: "Skirting"
        }
    }
}

/// Wallpaper strips of one cut length.
public struct WallpaperStripGroup: Hashable, Sendable {
    /// Metres per strip, trim and pattern allowance included.
    public var cutLength: Double
    public var count: Int

    public init(cutLength: Double, count: Int) {
        self.cutLength = cutLength
        self.count = count
    }
}

/// What a surface needs, before rounding to whole packs. `net` and `waste` are kept
/// apart so the user sees how much of the purchase is allowance.
public struct MaterialNeed: Equatable, Sendable {
    public var unit: QuantityUnit
    /// What the surface takes, without any allowance.
    public var net: Double
    /// The allowance on top: waste, trim and pattern repeat.
    public var waste: Double
    /// Wallpaper only: the strips to cut. Rolls are counted from these, never from metres.
    public var strips: [WallpaperStripGroup]

    public init(unit: QuantityUnit, net: Double, waste: Double, strips: [WallpaperStripGroup] = []) {
        self.unit = unit
        self.net = net
        self.waste = waste
        self.strips = strips
    }

    /// `net` plus `waste`: what has to be covered by the purchase.
    public var total: Double { net + waste }

    /// The sum of two needs of the same product (the same `unit`): quantities are added,
    /// strip groups joined. This is the "aggregate before rounding" step.
    public func adding(_ other: MaterialNeed) -> MaterialNeed {
        MaterialNeed(unit: unit, net: net + other.net, waste: waste + other.waste, strips: strips + other.strips)
    }
}

/// Packs of one size.
public struct PackCount: Hashable, Sendable {
    /// What one pack holds, in the need's unit (litres per can, metres per roll or
    /// board, square metres per box or pack, 1 for kilograms).
    public var size: Double
    public var count: Int

    public init(size: Double, count: Int) {
        self.size = size
        self.count = count
    }
}

/// What is bought for a product: whole packs that cover the aggregated need.
public struct PurchaseQuantity: Equatable, Sendable {
    public var packUnit: PackUnit
    /// One entry per pack size with a count above zero, largest size first (only paint
    /// has more than one size).
    public var packs: [PackCount]

    public init(packUnit: PackUnit, packs: [PackCount]) {
        self.packUnit = packUnit
        self.packs = packs
    }

    /// Number of packs of all sizes.
    public var packCount: Int { packs.reduce(0) { $0 + $1.count } }
    /// What the packs hold together, in the need's unit.
    public var bought: Double { packs.reduce(0) { $0 + $1.size * Double($1.count) } }
}

/// Why a quantity could not be calculated. Shown in the row instead of a number; the
/// totals are then marked incomplete.
public enum FinishCalculationError: Error, Equatable, Sendable, LocalizedError {
    /// A strip (wall height plus allowances) is longer than a whole roll.
    case wallTallerThanRoll(cutLength: Double, rollLength: Double)
    /// A parameter is not finite, not positive or out of its range.
    case invalidParameters(String)
    /// An area or a length is not finite or negative.
    case invalidMeasurement

    public var errorDescription: String? {
        switch self {
        case .wallTallerThanRoll:
            return "The wall is taller than one roll is long. Choose a longer roll."
        case .invalidParameters(let reason):
            return "The product values can't be used. \(reason)"
        case .invalidMeasurement:
            return "The surface could not be measured."
        }
    }
}

// MARK: - Money

/// The total of one currency.
public struct MoneyTotal: Hashable, Sendable {
    /// ISO 4217, upper case.
    public var currencyCode: String
    public var amount: Decimal

    public init(currencyCode: String, amount: Decimal) {
        self.currencyCode = currencyCode
        self.amount = amount
    }
}

/// A sum of prices: one total per currency (currencies are never converted or added
/// together) and the number of prices that were missing. A missing price is not zero:
/// the summary is then incomplete and must be shown so.
public struct CostSummary: Equatable, Sendable {
    /// Sorted by currency code; no entry for a currency without a price.
    public var totals: [MoneyTotal]
    /// Rows that have a quantity but no price.
    public var missingPriceCount: Int

    public init(totals: [MoneyTotal] = [], missingPriceCount: Int = 0) {
        self.totals = totals
        self.missingPriceCount = missingPriceCount
    }

    public static let zero = CostSummary()

    public var isComplete: Bool { missingPriceCount == 0 }
    /// Nothing priced and nothing missing.
    public var isEmpty: Bool { totals.isEmpty && missingPriceCount == 0 }

    /// A copy with `price` added to the total of its currency; `nil` counts as one
    /// missing price.
    public func adding(_ price: FurniturePrice?) -> CostSummary {
        guard let price else {
            return CostSummary(totals: totals, missingPriceCount: missingPriceCount + 1)
        }
        return merging(CostSummary(totals: [MoneyTotal(currencyCode: price.currencyCode, amount: price.amount)]))
    }

    /// The sum of both summaries, currency by currency.
    public func merging(_ other: CostSummary) -> CostSummary {
        var amounts: [String: Decimal] = [:]
        for total in totals + other.totals {
            amounts[total.currencyCode, default: Decimal(0)] += total.amount
        }
        let merged = amounts.keys.sorted().map { code in
            MoneyTotal(currencyCode: code, amount: amounts[code] ?? Decimal(0))
        }
        return CostSummary(totals: merged, missingPriceCount: missingPriceCount + other.missingPriceCount)
    }
}
