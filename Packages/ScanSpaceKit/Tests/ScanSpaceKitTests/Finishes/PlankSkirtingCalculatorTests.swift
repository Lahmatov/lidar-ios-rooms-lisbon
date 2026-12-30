import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlankCalculator")
struct PlankCalculatorTests {
    typealias Support = FinishEstimateTestSupport

    private func packs(area: Double, parameters: PlankParameters) throws -> Int {
        let need = try PlankCalculator.need(area: area, parameters: parameters)
        return try PlankCalculator.purchase(for: need, parameters: parameters).packCount
    }

    @Test("the floor plus waste in whole packs")
    func defaultPlanks() throws {
        // 12 m² + 10 % = 13.2 m²; / 1.99 = 6.63 -> 7 packs.
        let parameters = PlankParameters()
        let need = try PlankCalculator.need(area: 12, parameters: parameters)
        let purchase = try PlankCalculator.purchase(for: need, parameters: parameters)
        #expect(need.unit == .squareMeter)
        #expect(Support.isClose(need.net, 12))
        #expect(Support.isClose(need.waste, 1.2))
        #expect(purchase == PurchaseQuantity(packUnit: .pack, packs: [PackCount(size: 1.99, count: 7)]))
    }

    @Test("a herringbone floor wastes twice as much as a straight one")
    func herringbone() throws {
        // 12 m² + 20 % = 14.4 m²; / 1.99 = 7.24 -> 8 packs.
        #expect(try packs(area: 12, parameters: PlankParameters(pattern: .herringbone)) == 8)
    }

    @Test("exact multiples, a little more, and nothing")
    func packEdges() throws {
        // 20 m² + 10 % = 22 m² = 11 packs of 2 m².
        let parameters = PlankParameters(areaPerPack: 2)
        #expect(try packs(area: 20, parameters: parameters) == 11)
        #expect(try packs(area: 20.01, parameters: parameters) == 12)
        #expect(try packs(area: 0, parameters: parameters) == 0)
    }

    @Test("invalid input is rejected")
    func invalidInput() {
        for parameters in [PlankParameters(areaPerPack: 0), PlankParameters(wasteFraction: Double.nan)] {
            #expect(throws: FinishCalculationError.self) {
                _ = try PlankCalculator.need(area: 12, parameters: parameters)
            }
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try PlankCalculator.need(area: Double.infinity, parameters: PlankParameters())
        }
    }
}

@Suite("SkirtingCalculator")
struct SkirtingCalculatorTests {
    typealias Support = FinishEstimateTestSupport

    private func boards(run: Double, parameters: SkirtingParameters) throws -> Int {
        let need = try SkirtingCalculator.need(run: run, parameters: parameters)
        return try SkirtingCalculator.purchase(for: need, parameters: parameters).packCount
    }

    @Test("the outline without the door plus waste in whole boards")
    func roomWithDoor() throws {
        // Perimeter 14 m - door 1 m = 13 m; + 10 % = 14.3 m; / 2.4 = 5.96 -> 6 boards.
        let run = Support.kitchen().skirtingRun
        let parameters = SkirtingParameters()
        let need = try SkirtingCalculator.need(run: run, parameters: parameters)
        let purchase = try SkirtingCalculator.purchase(for: need, parameters: parameters)
        #expect(need.unit == .meter)
        #expect(Support.isClose(need.net, 13))
        #expect(Support.isClose(need.waste, 1.3))
        #expect(purchase == PurchaseQuantity(packUnit: .board, packs: [PackCount(size: 2.4, count: 6)]))
    }

    @Test("exact multiples, a little more, and nothing")
    func boardEdges() throws {
        // 12 m = 5 boards of 2.4 m.
        let parameters = SkirtingParameters(wasteFraction: 0)
        #expect(try boards(run: 12, parameters: parameters) == 5)
        #expect(try boards(run: 12.01, parameters: parameters) == 6)
        #expect(try boards(run: 0, parameters: parameters) == 0)
    }

    @Test("invalid input is rejected")
    func invalidInput() {
        for parameters in [SkirtingParameters(boardLength: 0), SkirtingParameters(wasteFraction: 1.5)] {
            #expect(throws: FinishCalculationError.self) {
                _ = try SkirtingCalculator.need(run: 12, parameters: parameters)
            }
        }
        #expect(throws: FinishCalculationError.invalidMeasurement) {
            _ = try SkirtingCalculator.need(run: -0.5, parameters: SkirtingParameters())
        }
    }
}
