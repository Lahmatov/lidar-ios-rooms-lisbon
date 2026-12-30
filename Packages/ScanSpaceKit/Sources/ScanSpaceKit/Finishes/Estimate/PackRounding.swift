import Foundation

/// The rounding and range checks every material calculator shares (Phase 8).
///
/// Sums of areas carry floating-point dust, so a need of exactly ten packs can arrive as
/// 10.0000000001. Rounding ignores `tolerance`, or that dust would buy an eleventh pack.
public enum PackRounding {
    /// Part of a pack that is not worth another pack; also the smallest measurement
    /// (square metres, metres) that counts as more than nothing.
    public static let tolerance: Double = 1e-9
    /// Far beyond any building. Keeps every conversion to `Int` and every product of two
    /// counts inside the range of `Int`.
    static let maximum: Double = 1e9

    /// Whole packs that cover `ratio` packs: rounded up, never negative.
    ///
    /// - Throws: `FinishCalculationError.invalidMeasurement` for a ratio that is not
    ///   finite or absurdly large.
    public static func wholePacks(_ ratio: Double) throws -> Int {
        guard ratio.isFinite, ratio <= maximum else { throw FinishCalculationError.invalidMeasurement }
        return Swift.max(0, Int((Swift.max(0, ratio) - tolerance).rounded(.up)))
    }

    /// How many whole pieces fit into `ratio` pieces: rounded down with the same
    /// tolerance, so 2.9999999999 still counts as three.
    static func wholePieces(_ ratio: Double) throws -> Int {
        guard ratio.isFinite, ratio <= maximum else { throw FinishCalculationError.invalidMeasurement }
        return Swift.max(0, Int((Swift.max(0, ratio) + tolerance).rounded(.down)))
    }

    /// `value` when it can be a measured area, length or quantity.
    ///
    /// - Throws: `FinishCalculationError.invalidMeasurement` when it is negative, not
    ///   finite or absurdly large.
    static func checked(_ value: Double) throws -> Double {
        guard value.isFinite, value >= 0, value <= maximum else { throw FinishCalculationError.invalidMeasurement }
        return value
    }

    /// `count` packs of one size as a purchase; no entry when nothing is needed.
    static func purchase(_ unit: PackUnit, size: Double, count: Int) -> PurchaseQuantity {
        PurchaseQuantity(packUnit: unit, packs: count > 0 ? [PackCount(size: size, count: count)] : [])
    }
}

/// Wording shared by the assumption sentences of the calculators. A value that is still
/// one of the app's low-confidence defaults is marked "(estimate)"; a value the user
/// replaced is not.
enum AssumptionText {
    static func estimate(if isEstimate: Bool) -> String {
        isEstimate ? " (estimate)" : ""
    }

    static func waste(_ fraction: Double, isEstimate: Bool) -> String {
        "Waste: \(FinishNumberFormat.percent(fraction))\(estimate(if: isEstimate))."
    }

    static func number(_ value: Double, digits: Int = 2) -> String {
        FinishNumberFormat.string(value, maxFractionDigits: digits)
    }

    /// `meters` in centimetres, without the unit.
    static func centimetres(_ meters: Double) -> String {
        number(meters * 100, digits: 1)
    }

    static func openings(_ policy: OpeningsPolicy) -> String {
        switch policy.mode {
        case .deductAll:
            return "Doors, windows and openings are deducted."
        case .ignoreSmall:
            let mark = estimate(if: policy.smallOpeningArea == OpeningsPolicy.defaultThreshold)
            return "Only openings of at least \(number(policy.smallOpeningArea)) m² are deducted\(mark)."
        case .doNotDeduct:
            return "Doors, windows and openings are not deducted."
        }
    }
}
