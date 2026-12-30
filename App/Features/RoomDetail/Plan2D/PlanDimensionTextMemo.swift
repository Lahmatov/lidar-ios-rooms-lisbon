import Foundation
import ScanSpaceKit

/// The distance texts of the live layer ("45.7 cm"), memoised per display step.
///
/// While an item is dragged, the same few distances come back on every tick. A text
/// depends only on the distance rounded to what the unit shows (`LengthUnit` shows
/// 0.1 cm or 1 mm), so the cache key is that rounded step: a drag formats each step
/// once instead of formatting every label on every tick. Bounded (`LRUCache`).
@MainActor
final class PlanDimensionTextMemo {
    struct Key: Hashable {
        let unit: LengthUnit
        let locale: Locale
        /// The distance in display steps (see `steps(forMeters:unit:)`).
        let steps: Int64
    }

    /// Above this many steps (10^12 mm) a value is formatted directly, so the conversion
    /// to `Int64` can never trap.
    nonisolated static let maximumSteps: Double = 1e12

    /// At most 128 texts: far more distinct steps than one drag shows at once.
    private var texts = LRUCache<Key, String>(countLimit: 128)
    /// How many texts were formatted (cache misses). For tests.
    private(set) var formatCount = 0

    init() {}

    /// The same text as `unit.format(meters:locale:)` (up to a value exactly half way
    /// between two display steps), formatted once per step.
    func text(forMeters meters: Double, unit: LengthUnit, locale: Locale) -> String {
        guard let steps = Self.steps(forMeters: meters, unit: unit) else {
            formatCount += 1
            return unit.format(meters: meters, locale: locale)
        }
        let key = Key(unit: unit, locale: locale, steps: steps)
        if let cached = texts.value(forKey: key) { return cached }
        formatCount += 1
        let text = unit.format(meters: Self.meters(forSteps: steps, unit: unit), locale: locale)
        texts.insert(text, forKey: key)
        return text
    }

    /// Display steps per metre: 1000 for both 0.1 cm and 1 mm.
    nonisolated static func stepsPerMeter(_ unit: LengthUnit) -> Double {
        unit.unitsPerMeter * pow(10, Double(unit.displayFractionDigits))
    }

    /// `meters` rounded to whole display steps; `nil` for a non-finite or huge value.
    nonisolated static func steps(forMeters meters: Double, unit: LengthUnit) -> Int64? {
        let scaled = (meters * stepsPerMeter(unit)).rounded()
        guard scaled.isFinite, abs(scaled) <= maximumSteps else { return nil }
        return Int64(scaled)
    }

    nonisolated static func meters(forSteps steps: Int64, unit: LengthUnit) -> Double {
        Double(steps) / stepsPerMeter(unit)
    }
}
