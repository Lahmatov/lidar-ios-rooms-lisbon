import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PaintCalculator and pack rounding")
struct PaintCalculatorTests {
    typealias Support = FinishEstimateTestSupport

    private func packs(forLitres litres: Double, sizes: [Double] = PaintParameters.defaultCanSizes) throws -> [PackCount] {
        let need = MaterialNeed(unit: .litre, net: litres, waste: 0)
        let purchase = try PaintCalculator.purchase(for: need, parameters: PaintParameters(canSizes: sizes))
        #expect(purchase.packUnit == .can)
        return purchase.packs
    }

    // MARK: Rounding

    @Test("whole packs ignore floating-point dust but not a real excess", arguments: [
        (0.0, 0), (-1.0, 0), (0.0000000001, 0), (0.001, 1), (1.0, 1),
        (10.0, 10), (10.0000000001, 10), (10.001, 11), (9.9999999999, 10),
    ])
    func wholePacks(ratio: Double, expected: Int) throws {
        let result = try PackRounding.wholePacks(ratio)
        #expect(result == expected)
    }

    @Test("a ratio that cannot be counted is an error, not a crash", arguments: [
        Double.nan, Double.infinity, -Double.infinity, 1e300,
    ])
    func uncountableRatio(ratio: Double) {
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try PackRounding.wholePacks(ratio)
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try PackRounding.wholePieces(ratio)
        }
    }

    // MARK: Need

    @Test("litres are area x coats / coverage, with the waste on top")
    func needWithDefaults() throws {
        // 33 m² x 2 coats / 12 m²/L = 5.5 L; 10 % waste = 0.55 L; together 6.05 L.
        let need = try PaintCalculator.need(area: 33, parameters: PaintParameters())
        #expect(need.unit == .litre)
        #expect(Support.isClose(need.net, 5.5))
        #expect(Support.isClose(need.waste, 0.55))
        #expect(Support.isClose(need.total, 6.05))
        #expect(need.strips.isEmpty)
    }

    @Test("no area needs no paint and no can")
    func zeroArea() throws {
        let need = try PaintCalculator.need(area: 0, parameters: PaintParameters())
        let purchase = try PaintCalculator.purchase(for: need, parameters: PaintParameters())
        #expect(need.total == 0.0)
        #expect(purchase.packs.isEmpty)
        #expect(purchase.packCount == 0)
    }

    @Test("an area that is not a measurement is rejected", arguments: [-1.0, Double.nan, Double.infinity])
    func invalidArea(area: Double) {
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try PaintCalculator.need(area: area, parameters: PaintParameters())
        }
    }

    @Test("parameters out of range are rejected before anything is divided", arguments: [
        PaintParameters(coverage: 0),
        PaintParameters(coverage: Double.nan),
        PaintParameters(coats: 0),
        PaintParameters(wasteFraction: -0.1),
        PaintParameters(canSizes: []),
        PaintParameters(canSizes: [0]),
    ])
    func invalidParameters(parameters: PaintParameters) {
        let need = MaterialNeed(unit: .litre, net: 1, waste: 0)
        #expect(throws: FinishCalculationError.self) {
            _ = try PaintCalculator.need(area: 10, parameters: parameters)
        }
        #expect(throws: FinishCalculationError.self) {
            _ = try PaintCalculator.purchase(for: need, parameters: parameters)
        }
    }

    // MARK: Cans

    @Test("a need of exactly one can buys one can, dust included")
    func exactCan() throws {
        #expect(try packs(forLitres: 5) == [PackCount(size: 5, count: 1)])
        #expect(try packs(forLitres: 5.0000000001) == [PackCount(size: 5, count: 1)])
        #expect(try packs(forLitres: 10) == [PackCount(size: 10, count: 1)])
    }

    @Test("just above a can size the smallest larger volume is bought")
    func justAboveACan() throws {
        // 5.1 L: 5.5 L (2.5 + 1 + 1 + 1) is the smallest volume that covers it.
        #expect(try packs(forLitres: 5.1) == [PackCount(size: 2.5, count: 1), PackCount(size: 1, count: 3)])
        // 4.6 L: 4.5 L (2.5 + 1 + 1) is too little, 5 L is next: one can.
        #expect(try packs(forLitres: 4.6) == [PackCount(size: 5, count: 1)])
    }

    @Test("the smallest volume wins over fewer cans")
    func smallestVolume() throws {
        // 5.5 L is reachable exactly as 2.5 + 1 + 1 + 1, so 5 + 1 = 6 L is not bought.
        #expect(try packs(forLitres: 5.5) == [PackCount(size: 2.5, count: 1), PackCount(size: 1, count: 3)])
        // 5.6 L: the next reachable volume is 6 L; 5 + 1 has the fewest cans.
        #expect(try packs(forLitres: 5.6) == [PackCount(size: 5, count: 1), PackCount(size: 1, count: 1)])
        // 9.2 L: 9.5 L = 5 + 2.5 + 1 + 1, less than one 10 L can.
        let expected = [PackCount(size: 5, count: 1), PackCount(size: 2.5, count: 1), PackCount(size: 1, count: 2)]
        #expect(try packs(forLitres: 9.2) == expected)
    }

    @Test("equal volumes are bought in fewer cans, in any order of the sizes")
    func fewerCans() throws {
        // 4.2 L from 2.5 and 5 L cans: 2 x 2.5 and 1 x 5 are both 5 L.
        #expect(try packs(forLitres: 4.2, sizes: [2.5, 5]) == [PackCount(size: 5, count: 1)])
        #expect(try packs(forLitres: 4.2, sizes: [5, 2.5, 5]) == [PackCount(size: 5, count: 1)])
    }

    @Test("sizes that do not divide each other are still combined exactly")
    func unevenSizes() throws {
        // 12 L from 3 and 10 L cans: 4 x 3 = 12 L beats 10 + 3 = 13 L.
        #expect(try packs(forLitres: 12, sizes: [3, 10]) == [PackCount(size: 3, count: 4)])
        // 3.1 L from 3 L cans only: two of them.
        #expect(try packs(forLitres: 3.1, sizes: [3]) == [PackCount(size: 3, count: 2)])
    }

    @Test("a need far above the largest can is mostly bought in the largest size")
    func manyCans() throws {
        // 97.2 L: 9 x 10 = 90 L, the other 7.2 L as 5 + 2.5 = 7.5 L.
        let expected = [PackCount(size: 10, count: 9), PackCount(size: 5, count: 1), PackCount(size: 2.5, count: 1)]
        #expect(try packs(forLitres: 97.2) == expected)
        // 1234 L: 123 x 10 = 1230 L and 4 x 1 L.
        #expect(try packs(forLitres: 1_234) == [PackCount(size: 10, count: 123), PackCount(size: 1, count: 4)])
    }
}
