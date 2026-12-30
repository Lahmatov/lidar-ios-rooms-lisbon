import Foundation

/// What a text typed into a number field of the plan editor means.
public enum PlanEditFieldInput: Equatable, Sendable {
    /// The typed length in metres. Whether the plan accepts it is up to the engine.
    case meters(Double)
    case empty
    case notANumber
}

/// Converts between lengths in metres and the text of the property panel's fields.
///
/// The text is in the Settings unit, with the locale's decimal separator and without
/// grouping or a unit, so it can be parsed back. Parsing accepts "," and "." in every
/// locale (see `FinishNumberParser`).
public enum PlanEditFieldFormat {
    /// The length shown in the hint for a text that is not a number.
    private static let exampleMeters: Double = 3.425

    /// e.g. `3.42` as "342.0" (cm), "342,0" (cm with a comma locale) or "3420" (mm).
    public static func text(meters: Double, unit: LengthUnit, locale: Locale = .current) -> String {
        let value = unit.fromMeters(meters)
        guard value.isFinite else { return FinishNumberFormat.placeholder }
        let digits = unit.displayFractionDigits
        let scale = pow(10, Double(digits))
        // Floating-point noise just below zero must not be shown as "-0.0".
        let isZero = (value * scale).rounded() == 0
        let shown: Double = isZero ? 0 : value
        return shown.formatted(.number.precision(.fractionLength(digits)).grouping(.never).locale(locale))
    }

    public static func parse(_ text: String, unit: LengthUnit) -> PlanEditFieldInput {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        guard let typed = FinishNumberParser.parse(text) else { return .notANumber }
        let meters = unit.toMeters(typed)
        return meters.isFinite ? .meters(meters) : .notANumber
    }

    /// What to tell the user about an input that is not a length; `nil` for a length.
    public static func message(
        for input: PlanEditFieldInput,
        field: PlanEditField,
        unit: LengthUnit,
        locale: Locale = .current
    ) -> String? {
        let example = text(meters: exampleMeters, unit: unit, locale: locale)
        switch input {
        case .meters:
            return nil
        case .empty:
            return "\(field.title) is empty. Enter a number in \(unitName(unit)), for example \(example)."
        case .notANumber:
            return "\(field.title) is not a number. Enter a number in \(unitName(unit)), for example \(example)."
        }
    }

    /// The unit as a word, for messages and VoiceOver.
    public static func unitName(_ unit: LengthUnit) -> String {
        switch unit {
        case .cm: "centimetres"
        case .mm: "millimetres"
        }
    }
}
