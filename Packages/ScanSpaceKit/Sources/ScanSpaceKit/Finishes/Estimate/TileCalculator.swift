import Foundation

/// Tile in whole boxes, and the grout for the same area in whole kilograms.
public enum TileCalculator {
    /// - Throws: `FinishCalculationError` for parameters or an area that cannot be used.
    public static func need(area: Double, parameters: TileParameters) throws -> MaterialNeed {
        try validate(parameters)
        let measured = try PackRounding.checked(area)
        return MaterialNeed(unit: .squareMeter, net: measured, waste: measured * parameters.wasteFraction)
    }

    /// Whole pieces first, then whole boxes.
    public static func purchase(for need: MaterialNeed, parameters: TileParameters) throws -> PurchaseQuantity {
        try validate(parameters)
        let area = try PackRounding.checked(need.total)
        let pieces = try PackRounding.wholePacks(area / parameters.pieceArea)
        let boxes = (pieces + parameters.piecesPerBox - 1) / parameters.piecesPerBox
        return PackRounding.purchase(.box, size: boxArea(parameters), count: boxes)
    }

    /// Square metres in one box.
    static func boxArea(_ parameters: TileParameters) -> Double {
        Double(parameters.piecesPerBox) * parameters.pieceArea
    }

    static func assumptions(_ parameters: TileParameters) -> [String] {
        let width = AssumptionText.centimetres(parameters.pieceWidth)
        let length = AssumptionText.centimetres(parameters.pieceLength)
        return [
            "Tile: \(width) x \(length) cm, \(parameters.pattern.rawValue) pattern.",
            AssumptionText.waste(
                parameters.wasteFraction,
                isEstimate: parameters.wasteFraction == parameters.pattern.defaultWasteFraction
            ),
            boxAssumption(parameters),
        ]
    }

    static func boxAssumption(_ parameters: TileParameters) -> String {
        let pieces = parameters.piecesPerBox == 1 ? "1 piece" : "\(parameters.piecesPerBox) pieces"
        let mark = AssumptionText.estimate(if: parameters.piecesPerBox == TileParameters.defaultPiecesPerBox)
        return "Box: \(pieces)\(mark)."
    }

    private static func validate(_ parameters: TileParameters) throws {
        guard parameters.isValid else {
            throw FinishCalculationError.invalidParameters("Check the tile size, waste, pieces per box and grout.")
        }
    }

    // MARK: - Grout

    private static let litresPerCubicMeter: Double = 1_000

    /// ESTIMATE: (a + b) / (a x b) x tile thickness x joint width x density, with metres
    /// and kg/L. The source's formula text was garbled and the density is inferred.
    static func groutKilogramsPerSquareMeter(parameters: TileParameters, grout: GroutParameters) -> Double {
        let jointLength = (parameters.pieceWidth + parameters.pieceLength) / parameters.pieceArea
        return jointLength * grout.tileThickness * grout.jointWidth * grout.density * litresPerCubicMeter
    }

    /// Kilograms of `grout` for `area` square metres of tile.
    public static func groutNeed(area: Double, parameters: TileParameters, grout: GroutParameters) throws -> MaterialNeed {
        try validate(parameters)
        guard grout.isValid else {
            throw FinishCalculationError.invalidParameters("Check the joint, tile thickness, density and waste of the grout.")
        }
        let measured = try PackRounding.checked(area)
        let net = measured * groutKilogramsPerSquareMeter(parameters: parameters, grout: grout)
        return MaterialNeed(unit: .kilogram, net: net, waste: net * grout.wasteFraction)
    }

    /// Whole kilograms.
    public static func groutPurchase(for need: MaterialNeed) throws -> PurchaseQuantity {
        let total = try PackRounding.checked(need.total)
        let kilograms = try PackRounding.wholePacks(total)
        return PackRounding.purchase(.kilogram, size: 1, count: kilograms)
    }

    static func groutAssumptions(_ grout: GroutParameters) -> [String] {
        let joint = AssumptionText.number(grout.jointWidth * 1_000, digits: 1)
        let thickness = AssumptionText.number(grout.tileThickness * 1_000, digits: 1)
        return [
            "Grout: \(joint) mm joints, \(thickness) mm deep, \(AssumptionText.number(grout.density)) kg per litre (estimate).",
            AssumptionText.waste(grout.wasteFraction, isEstimate: grout.wasteFraction == GroutParameters.defaultWaste),
        ]
    }
}
