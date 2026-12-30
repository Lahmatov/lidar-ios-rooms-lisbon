import Foundation
import Testing
@testable import ScanSpaceKit

struct FinishSpecTests {
    @Test func switchingTheKindKeepsOtherParameters() {
        let paint = PaintParameters(coats: 3)
        let spec = FinishSpec(product: .paint(paint))
        let tiled = spec.settingProduct(.tile(TileParameters(piecesPerBox: 12)))
        let back = tiled.settingKind(.paint)
        #expect(back.product == .paint(paint))
        #expect(back.tile?.piecesPerBox == 12)
    }

    @Test func aDefaultNameFollowsTheKindAndACustomOneStays() {
        #expect(FinishSpec(kind: .paint).settingKind(.tile).name == "Tile")
        #expect(FinishSpec(kind: .paint, name: "Sage").settingKind(.tile).name == "Sage")
    }

    @Test func missingParametersMeanTheDefaults() {
        #expect(FinishSpec(kind: .plank).product == .plank(PlankParameters()))
    }

    @Test(arguments: [(1.0, true), (30.0, true), (0.999, false), (30.001, false)])
    func coverageRangeEdges(coverage: Double, isValid: Bool) {
        let spec = FinishSpec(product: .paint(PaintParameters(coverage: coverage)))
        #expect(spec.isValid == isValid)
    }

    @Test func clampingMovesValuesIntoRange() {
        var spec = FinishSpec(kind: .paint, name: "  Two\nlines  ")
        spec.paint = PaintParameters(coverage: .nan, coats: 9, wasteFraction: -1, canSizes: [0, 5, 5, 100, .infinity])
        let clamped = spec.clamped()
        #expect(clamped.isValid)
        #expect(clamped.name == "Two lines")
        #expect(clamped.paint?.coverage == PaintParameters.defaultCoverage)
        #expect(clamped.paint?.coats == 5)
        #expect(clamped.paint?.wasteFraction == 0.0)
        // 0 moves up to 0.1, 100 down to 50, the double 5 once, infinity is dropped.
        #expect(clamped.paint?.canSizes == [0.1, 5.0, 50.0])
    }

    @Test func aBlankNameBecomesTheKindsName() {
        #expect(FinishSpec(kind: .skirting, name: "   ").clamped().name == "Skirting")
    }

    @Test func aLongNameIsCut() {
        let long = String(repeating: "é", count: FinishSpec.maxNameLength + 5)
        let spec = FinishSpec(kind: .paint, name: long)
        #expect(!spec.isValid)
        #expect(spec.clamped().name.count == FinishSpec.maxNameLength)
    }

    @Test func productKeyIgnoresNameCaseAndSurroundingSpace() {
        let one = FinishSpec(kind: .paint, name: "Matt White")
        let two = FinishSpec(kind: .paint, name: " matt white ")
        #expect(one.productKey == two.productKey)
    }

    @Test func productKeyIgnoresWhatDoesNotDefineAPack() {
        let one = FinishSpec(product: .paint(PaintParameters(coats: 1)))
        let two = FinishSpec(product: .paint(PaintParameters(coats: 3)))
        #expect(one.productKey == two.productKey)
    }

    @Test func productKeyDiffersByColourPriceAndPackNumbers() throws {
        let price = try #require(FurniturePrice(amount: Decimal(5), currencyCode: "EUR"))
        let base = FinishSpec(product: .plank(PlankParameters()))
        let coloured = FinishSpec(product: .plank(PlankParameters()), color: FurnitureColor(red: 0, green: 0, blue: 0))
        let priced = FinishSpec(product: .plank(PlankParameters()), unitPrice: price)
        let bigger = FinishSpec(product: .plank(PlankParameters(areaPerPack: 2.5)))
        #expect(base.productKey != coloured.productKey)
        #expect(base.productKey != priced.productKey)
        #expect(base.productKey != bigger.productKey)
    }
}
