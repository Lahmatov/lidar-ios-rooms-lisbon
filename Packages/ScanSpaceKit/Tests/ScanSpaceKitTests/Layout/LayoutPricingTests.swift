import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutPricing")
struct LayoutPricingTests {
    typealias Support = LayoutUITestSupport

    private func ikea(_ name: String, price: FurniturePrice?) -> FurnitureItem {
        FurnitureTestSupport.item(name: name, source: .ikea, price: price)
    }

    @Test("prices are summed per currency, sorted by code, and an item placed twice counts twice")
    func sumsPerCurrency() {
        let sofa = ikea("Sofa", price: Support.price("499.99", "EUR"))
        let lamp = ikea("Lamp", price: Support.price("19.95", "EUR"))
        let shelf = ikea("Shelf", price: Support.price("79", "CHF"))
        let placements = [
            Support.resolved(1, item: sofa, at: .zero),
            Support.resolved(2, item: lamp, at: .zero),
            Support.resolved(3, item: lamp, at: .zero),
            Support.resolved(4, item: shelf, at: .zero),
        ]

        let summary = LayoutPricing.summary(for: placements)

        #expect(summary.totals.map(\.currencyCode) == ["CHF", "EUR"])
        #expect(summary.totals.map(\.amount) == [Support.decimal("79"), Support.decimal("539.89")])
        #expect(summary.totals.map(\.itemCount) == [1, 3])
        #expect(summary.unpricedCount == 0)
        #expect(!summary.isEmpty)
    }

    @Test("decimal sums are exact")
    func exactDecimals() {
        let item = ikea("Cheap", price: Support.price("0.1", "EUR"))
        let placements = (1...3).map { Support.resolved(UInt8($0), item: item, at: .zero) }
        #expect(LayoutPricing.summary(for: placements).totals.first?.amount == Decimal(string: "0.3"))
    }

    @Test("unpriced IKEA items are counted, items of other sources are ignored")
    func unpricedAndOtherSources() {
        let priced = ikea("Sofa", price: Support.price("100", "EUR"))
        let unpriced = ikea("Mystery", price: nil)
        let generic = FurnitureTestSupport.item(name: "Box", source: .generic, price: Support.price("5", "EUR"))
        let scanned = FurnitureTestSupport.item(name: "Mine", source: .scanned)
        let placements = [
            Support.resolved(1, item: priced, at: .zero),
            Support.resolved(2, item: unpriced, at: .zero),
            Support.resolved(3, item: unpriced, at: .zero),
            Support.resolved(4, item: generic, at: .zero),
            Support.resolved(5, item: scanned, at: .zero),
        ]

        let summary = LayoutPricing.summary(for: placements)

        #expect(summary.totals == [LayoutPriceTotal(currencyCode: "EUR", amount: 100, itemCount: 1)])
        #expect(summary.unpricedCount == 2)
    }

    @Test("another source can be summed")
    func otherSource() {
        let generic = FurnitureTestSupport.item(name: "Box", source: .generic, price: Support.price("5", "EUR"))
        let summary = LayoutPricing.summary(for: [Support.resolved(1, item: generic, at: .zero)], source: .generic)
        #expect(summary.totals.map(\.amount) == [5])
    }

    @Test("a layout without IKEA items has an empty summary")
    func emptySummary() {
        let generic = FurnitureTestSupport.item(name: "Box", source: .generic)
        #expect(LayoutPricing.summary(for: []).isEmpty)
        #expect(LayoutPricing.summary(for: [Support.resolved(1, item: generic, at: .zero)]).isEmpty)
        #expect(LayoutPriceSummary(totals: [], unpricedCount: 1).isEmpty == false)
    }

    @Test("totals format as currency in the given locale")
    func formatting() {
        let total = LayoutPriceTotal(currencyCode: "EUR", amount: Support.decimal("1234.5"), itemCount: 2)
        let text = total.formatted(locale: Locale(identifier: "en_US"))
        #expect(text.contains("€"))
        #expect(text.contains("1,234.50"))
        #expect(total.id == "EUR")
    }
}
