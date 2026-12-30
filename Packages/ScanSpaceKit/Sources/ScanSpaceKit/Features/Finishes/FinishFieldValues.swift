import Foundation

/// The unit a number is typed in. Values are stored in metres and fractions.
public enum FinishFieldUnit: Hashable, Sendable {
    /// A small length, shown in the Settings unit, stored in metres.
    case length(LengthUnit)
    case metres
    /// Typed in percent, stored as a fraction.
    case percent
    /// A whole number.
    case count
    /// Stored as typed, e.g. "m²".
    case plain(String)

    public var symbol: String {
        switch self {
        case .length(let unit): unit.symbol
        case .metres: "m"
        case .percent: "%"
        case .count: ""
        case .plain(let symbol): symbol
        }
    }

    func shown(_ stored: Double) -> Double {
        switch self {
        case .length(let unit): unit.fromMeters(stored)
        case .percent: stored * 100
        case .metres, .count, .plain: stored
        }
    }

    func stored(_ typed: Double) -> Double {
        switch self {
        case .length(let unit): unit.toMeters(typed)
        case .percent: typed / 100
        case .metres, .count, .plain: typed
        }
    }
}

/// What a typed number means.
public enum FinishFieldResult: Equatable, Sendable {
    /// The value in stored units, inside the range.
    case value(Double)
    case notANumber
    case notWholeNumber
    case outOfRange
}

/// What the price fields mean.
public enum FinishPriceInput: Equatable, Sendable {
    /// No amount: the price is unknown.
    case empty
    case price(FurniturePrice)
    case invalidAmount
    case invalidCurrency
}

/// Converts between stored metric values and the text of the finish editor's fields.
public enum FinishFieldValues {
    /// Rounding slack of unit conversions at the ends of a range.
    private static let slack = 1e-9

    public static func text(_ stored: Double, unit: FinishFieldUnit, locale: Locale = .current) -> String {
        FinishNumberFormat.string(unit.shown(stored), maxFractionDigits: 3, locale: locale)
    }

    public static func parse(_ text: String, unit: FinishFieldUnit, range: ClosedRange<Double>) -> FinishFieldResult {
        guard let typed = FinishNumberParser.parse(text) else { return .notANumber }
        if unit == .count, typed != typed.rounded() { return .notWholeNumber }
        let stored = unit.stored(typed)
        guard stored >= range.lowerBound - slack, stored <= range.upperBound + slack else { return .outOfRange }
        return .value(Swift.min(Swift.max(stored, range.lowerBound), range.upperBound))
    }

    /// The hint under a field; `nil` for a usable value.
    public static func hint(
        for result: FinishFieldResult,
        unit: FinishFieldUnit,
        range: ClosedRange<Double>,
        locale: Locale = .current
    ) -> String? {
        switch result {
        case .value:
            return nil
        case .notANumber:
            return "Enter a number."
        case .notWholeNumber:
            return "Enter a whole number."
        case .outOfRange:
            let lower = text(range.lowerBound, unit: unit, locale: locale)
            let upper = text(range.upperBound, unit: unit, locale: locale)
            let suffix = unit.symbol.isEmpty ? "" : " \(unit.symbol)"
            return "Enter a value from \(lower) to \(upper)\(suffix)."
        }
    }

    // MARK: Price

    public static func amountText(_ price: FurniturePrice?, locale: Locale = .current) -> String {
        guard let price else { return "" }
        return price.amount.formatted(.number.grouping(.never).locale(locale))
    }

    public static func price(amountText: String, currencyCode: String, locale: Locale = .current) -> FinishPriceInput {
        if amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .empty }
        guard let amount = CatalogNumberParser.decimal(from: amountText, locale: locale) else { return .invalidAmount }
        guard let price = FurniturePrice(amount: amount, currencyCode: currencyCode) else { return .invalidCurrency }
        return .price(price)
    }

    // MARK: Linked parameters

    /// Another tile pattern. A waste that was the old pattern's default follows the new one.
    public static func changingPattern(of parameters: TileParameters, to pattern: TilePattern) -> TileParameters {
        var copy = parameters
        if parameters.wasteFraction == parameters.pattern.defaultWasteFraction {
            copy.wasteFraction = pattern.defaultWasteFraction
        }
        copy.pattern = pattern
        return copy
    }

    /// Another plank pattern, with the waste rule of the tile version.
    public static func changingPattern(of parameters: PlankParameters, to pattern: PlankPattern) -> PlankParameters {
        var copy = parameters
        if parameters.wasteFraction == parameters.pattern.defaultWasteFraction {
            copy.wasteFraction = pattern.defaultWasteFraction
        }
        copy.pattern = pattern
        return copy
    }

    /// The can sizes with `size` added or removed, ascending. The last size and sizes
    /// beyond the maximum count are left as they are.
    public static func togglingCanSize(_ size: Double, in sizes: [Double]) -> [Double] {
        if sizes.contains(size) {
            let remaining = sizes.filter { $0 != size }
            return remaining.isEmpty ? sizes : remaining.sorted()
        }
        guard sizes.count < PaintParameters.maxCanSizes else { return sizes }
        return (sizes + [size]).sorted()
    }
}
