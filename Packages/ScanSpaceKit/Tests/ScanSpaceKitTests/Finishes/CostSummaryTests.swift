import Foundation
import Testing
@testable import ScanSpaceKit

struct CostSummaryTests {
    private func price(_ amount: Int, _ currency: String) throws -> FurniturePrice {
        try #require(FurniturePrice(amount: Decimal(amount), currencyCode: currency))
    }

    @Test func startsEmptyAndComplete() {
        #expect(CostSummary.zero.isEmpty)
        #expect(CostSummary.zero.isComplete)
    }

    @Test func addsPricesOfOneCurrency() throws {
        let sum = CostSummary.zero.adding(try price(10, "EUR")).adding(try price(5, "EUR"))
        #expect(sum.totals == [MoneyTotal(currencyCode: "EUR", amount: Decimal(15))])
        #expect(sum.isComplete)
    }

    @Test func aMissingPriceIsCountedNotAddedAsZero() {
        let sum = CostSummary.zero.adding(nil).adding(nil)
        #expect(sum.totals.isEmpty)
        #expect(sum.missingPriceCount == 2)
        #expect(!sum.isComplete)
        #expect(!sum.isEmpty)
    }

    @Test func mergesCurrenciesSeparatelyAndSortsThemByCode() throws {
        let first = CostSummary.zero.adding(try price(3, "USD")).adding(nil)
        let second = CostSummary.zero.adding(try price(4, "EUR")).adding(try price(2, "USD")).adding(nil)
        let merged = first.merging(second)
        let expected = [
            MoneyTotal(currencyCode: "EUR", amount: Decimal(4)),
            MoneyTotal(currencyCode: "USD", amount: Decimal(5)),
        ]
        #expect(merged.totals == expected)
        #expect(merged.missingPriceCount == 2)
    }
}
