import Foundation

/// Display unit for lengths. All geometry inside the app is stored in metres
/// (RealityKit/USD/RoomPlan convention); conversion happens only at the edges.
public enum LengthUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case cm
    case mm

    public var id: String { rawValue }

    public var symbol: String { rawValue }

    /// Multiplier from metres to this unit.
    public var unitsPerMeter: Double {
        switch self {
        case .cm: 100
        case .mm: 1000
        }
    }

    /// Fraction digits used for display: 0.1 cm and 1 mm both resolve to a millimetre.
    public var displayFractionDigits: Int {
        switch self {
        case .cm: 1
        case .mm: 0
        }
    }

    public func fromMeters(_ meters: Double) -> Double { meters * unitsPerMeter }
    public func toMeters(_ value: Double) -> Double { value / unitsPerMeter }

    /// Formats a length given in metres, e.g. `0.4567` → "45.7 cm" or "457 mm".
    public func format(meters: Double, locale: Locale = .current) -> String {
        let value = fromMeters(meters)
        let number = value.formatted(
            .number
                .precision(.fractionLength(displayFractionDigits))
                .grouping(.never)
                .locale(locale)
        )
        return "\(number) \(symbol)"
    }
}
