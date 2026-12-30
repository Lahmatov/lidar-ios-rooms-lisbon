import Foundation

/// Skirting: the room's outline without its door openings plus waste, bought in whole
/// boards.
public enum SkirtingCalculator {
    /// - Parameter run: `RoomSurfaceMeasurement.skirtingRun`, in metres.
    /// - Throws: `FinishCalculationError` for parameters or a length that cannot be used.
    public static func need(run: Double, parameters: SkirtingParameters) throws -> MaterialNeed {
        try validate(parameters)
        let measured = try PackRounding.checked(run)
        return MaterialNeed(unit: .meter, net: measured, waste: measured * parameters.wasteFraction)
    }

    public static func purchase(for need: MaterialNeed, parameters: SkirtingParameters) throws -> PurchaseQuantity {
        try validate(parameters)
        let length = try PackRounding.checked(need.total)
        let boards = try PackRounding.wholePacks(length / parameters.boardLength)
        return PackRounding.purchase(.board, size: parameters.boardLength, count: boards)
    }

    static func assumptions(_ parameters: SkirtingParameters) -> [String] {
        [
            "Doors and openings that reach the floor are deducted.",
            AssumptionText.waste(
                parameters.wasteFraction,
                isEstimate: parameters.wasteFraction == SkirtingParameters.defaultWaste
            ),
            boardAssumption(parameters),
        ]
    }

    static func boardAssumption(_ parameters: SkirtingParameters) -> String {
        let mark = AssumptionText.estimate(if: parameters.boardLength == SkirtingParameters.defaultBoardLength)
        return "Board: \(AssumptionText.number(parameters.boardLength)) m\(mark)."
    }

    private static func validate(_ parameters: SkirtingParameters) throws {
        guard parameters.isValid else {
            throw FinishCalculationError.invalidParameters("Check the board length and the waste.")
        }
    }
}
