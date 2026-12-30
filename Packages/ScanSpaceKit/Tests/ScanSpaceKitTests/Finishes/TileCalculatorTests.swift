import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("TileCalculator")
struct TileCalculatorTests {
    typealias Support = FinishEstimateTestSupport

    /// 1 m² tiles, one per square metre, without waste.
    private let plain = TileParameters(pieceWidth: 1, pieceLength: 1, wasteFraction: 0, piecesPerBox: 4)

    private func boxes(area: Double, parameters: TileParameters) throws -> Int {
        let need = try TileCalculator.need(area: area, parameters: parameters)
        return try TileCalculator.purchase(for: need, parameters: parameters).packCount
    }

    @Test("pieces are rounded up first, then boxes")
    func defaultTile() throws {
        // 14.4 m² + 10 % = 15.84 m²; / 0.18 m² = 88 pieces = 11 boxes of 8 (1.44 m²).
        let parameters = TileParameters()
        let need = try TileCalculator.need(area: 14.4, parameters: parameters)
        let purchase = try TileCalculator.purchase(for: need, parameters: parameters)
        #expect(need.unit == .squareMeter)
        #expect(Support.isClose(need.net, 14.4))
        #expect(Support.isClose(need.waste, 1.44))
        #expect(purchase.packUnit == .box)
        let pack = try #require(purchase.packs.first)
        #expect(purchase.packs.count == 1)
        #expect(pack.count == 11)
        #expect(Support.isClose(pack.size, 1.44))
    }

    @Test("an exact multiple needs no extra box, a little more does")
    func boxEdges() throws {
        #expect(try boxes(area: 8, parameters: plain) == 2)
        #expect(try boxes(area: 8.01, parameters: plain) == 3)
        #expect(try boxes(area: 7.5, parameters: plain) == 2)
        #expect(try boxes(area: 0, parameters: plain) == 0)
    }

    @Test("the waste follows the pattern unless it was edited", arguments: [
        // 10 m² with 10, 10, 15 and 20 %.
        (TilePattern.straight, 1.0), (TilePattern.brick, 1.0), (TilePattern.diagonal, 1.5), (TilePattern.herringbone, 2.0),
    ])
    func patternWaste(pattern: TilePattern, expected: Double) throws {
        let need = try TileCalculator.need(area: 10, parameters: TileParameters(pattern: pattern))
        let edited = try TileCalculator.need(area: 10, parameters: TileParameters(pattern: pattern, wasteFraction: 0.05))
        #expect(Support.isClose(need.waste, expected))
        #expect(Support.isClose(edited.waste, 0.5))
    }

    @Test("invalid parameters and areas are rejected")
    func invalidInput() {
        let invalid = [
            TileParameters(pieceWidth: 0),
            TileParameters(piecesPerBox: 0),
            TileParameters(wasteFraction: 2),
            TileParameters(grout: GroutParameters(jointWidth: 0)),
        ]
        for parameters in invalid {
            #expect(throws: FinishCalculationError.self) {
                _ = try TileCalculator.need(area: 10, parameters: parameters)
            }
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try TileCalculator.need(area: -1, parameters: TileParameters())
        }
    }

    // MARK: Grout

    @Test("grout per square metre follows the joint formula")
    func groutPerSquareMeter() {
        // (0.3 + 0.6) / (0.3 x 0.6) = 5 m of joint per m²; x 0.009 x 0.003 x 1.6 x 1000
        // = 0.216 kg.
        let perSquareMeter = TileCalculator.groutKilogramsPerSquareMeter(parameters: TileParameters(), grout: GroutParameters())
        #expect(Support.isClose(perSquareMeter, 0.216))
    }

    @Test("grout is bought in whole kilograms")
    func groutPurchase() throws {
        // 14.4 m² x 0.216 = 3.1104 kg, + 10 % = 3.42144 kg -> 4 kg.
        let need = try TileCalculator.groutNeed(area: 14.4, parameters: TileParameters(), grout: GroutParameters())
        let purchase = try TileCalculator.groutPurchase(for: need)
        #expect(need.unit == .kilogram)
        #expect(Support.isClose(need.net, 3.1104))
        #expect(Support.isClose(need.waste, 0.31104))
        #expect(purchase == PurchaseQuantity(packUnit: .kilogram, packs: [PackCount(size: 1, count: 4)]))
    }

    @Test("a whole number of kilograms is not rounded further, none stays none")
    func groutEdges() throws {
        let exact = try TileCalculator.groutPurchase(for: MaterialNeed(unit: .kilogram, net: 3, waste: 0))
        let nothing = try TileCalculator.groutPurchase(for: MaterialNeed(unit: .kilogram, net: 0, waste: 0))
        #expect(exact.packCount == 3)
        #expect(nothing.packs.isEmpty)
    }

    @Test("grout values out of range are rejected")
    func invalidGrout() {
        #expect(throws: FinishCalculationError.self) {
            _ = try TileCalculator.groutNeed(area: 1, parameters: TileParameters(), grout: GroutParameters(density: 0))
        }
    }

    @Test("only values that are still defaults are marked as estimates")
    func estimateMarks() {
        let placeholder = TileCalculator.boxAssumption(TileParameters())
        let entered = TileCalculator.boxAssumption(TileParameters(piecesPerBox: 6))
        #expect(placeholder == "Box: 8 pieces (estimate).")
        #expect(entered == "Box: 6 pieces.")
    }
}
