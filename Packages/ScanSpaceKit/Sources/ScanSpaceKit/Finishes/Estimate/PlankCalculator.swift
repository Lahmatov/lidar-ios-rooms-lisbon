import Foundation

/// Plank flooring: the floor area plus waste, bought in whole packs.
public enum PlankCalculator {
    /// - Throws: `FinishCalculationError` for parameters or an area that cannot be used.
    public static func need(area: Double, parameters: PlankParameters) throws -> MaterialNeed {
        try validate(parameters)
        let measured = try PackRounding.checked(area)
        return MaterialNeed(unit: .squareMeter, net: measured, waste: measured * parameters.wasteFraction)
    }

    public static func purchase(for need: MaterialNeed, parameters: PlankParameters) throws -> PurchaseQuantity {
        try validate(parameters)
        let area = try PackRounding.checked(need.total)
        let packs = try PackRounding.wholePacks(area / parameters.areaPerPack)
        return PackRounding.purchase(.pack, size: parameters.areaPerPack, count: packs)
    }

    static func assumptions(_ parameters: PlankParameters) -> [String] {
        [
            "Laid in a \(parameters.pattern.rawValue) pattern.",
            AssumptionText.waste(
                parameters.wasteFraction,
                isEstimate: parameters.wasteFraction == parameters.pattern.defaultWasteFraction
            ),
            packAssumption(parameters),
        ]
    }

    static func packAssumption(_ parameters: PlankParameters) -> String {
        let mark = AssumptionText.estimate(if: parameters.areaPerPack == PlankParameters.defaultAreaPerPack)
        return "Pack: \(AssumptionText.number(parameters.areaPerPack, digits: 3)) m²\(mark)."
    }

    private static func validate(_ parameters: PlankParameters) throws {
        guard parameters.isValid else {
            throw FinishCalculationError.invalidParameters("Check the area per pack and the waste.")
        }
    }
}
