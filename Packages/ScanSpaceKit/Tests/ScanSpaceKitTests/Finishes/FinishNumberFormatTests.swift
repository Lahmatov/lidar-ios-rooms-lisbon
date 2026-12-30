import Foundation
import Testing
@testable import ScanSpaceKit

struct FinishNumberFormatTests {
    private let english = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")
    private let portuguese = Locale(identifier: "pt_PT")

    @Test(arguments: [
        ("2,5", 2.5),
        ("2.5", 2.5),
        ("1.234,5", 1234.5),
        ("1,234.5", 1234.5),
        ("1\u{00A0}234,5", 1234.5),
        ("1.234.567", 1_234_567.0),
        (" 12 ", 12.0),
    ])
    func parsesEitherSeparator(text: String, expected: Double) {
        let parsed = FinishNumberParser.parse(text)
        #expect(parsed == Optional(expected))
    }

    @Test(arguments: ["", " ", "-1", "+1", "1e3", "0x10", "abc", "nan", "inf", ".", "1,2,3.4.5"])
    func rejects(text: String) {
        let parsed = FinishNumberParser.parse(text)
        #expect(parsed == nil)
    }

    @Test func usesTheLocalesDecimalSeparatorWithoutGrouping() {
        #expect(FinishNumberFormat.string(1234.5, locale: english) == "1234.5")
        #expect(FinishNumberFormat.string(1234.5, locale: german) == "1234,5")
        #expect(FinishNumberFormat.string(2.5, locale: portuguese) == "2,5")
    }

    @Test func formattedTextParsesBack() {
        let text = FinishNumberFormat.string(1234.25, locale: german)
        let parsed = FinishNumberParser.parse(text)
        #expect(parsed == Optional(1234.25))
    }

    @Test func formatsQuantitiesAndPercentages() {
        #expect(FinishNumberFormat.quantity(3.24, unit: .litre, locale: english) == "3.2 L")
        #expect(FinishNumberFormat.quantity(12.45, unit: .squareMeter, locale: german) == "12,45 m²")
        #expect(FinishNumberFormat.quantity(8.6, unit: .meter, locale: english) == "8.6 m")
        #expect(FinishNumberFormat.percent(0.1, locale: english) == "10 %")
    }

    @Test func aValueThatIsNotFiniteShowsThePlaceholder() {
        #expect(FinishNumberFormat.string(.nan) == FinishNumberFormat.placeholder)
        #expect(FinishNumberFormat.quantity(.infinity, unit: .meter) == FinishNumberFormat.placeholder)
        #expect(FinishNumberFormat.percent(.nan) == FinishNumberFormat.placeholder)
    }

    @Test func formatsMoneyInItsOwnCurrency() throws {
        let euros = try #require(FurniturePrice(amount: Decimal(12), currencyCode: "EUR"))
        let dollars = MoneyTotal(currencyCode: "USD", amount: Decimal(12))
        let euroText = FinishNumberFormat.money(euros, locale: german)
        let dollarText = FinishNumberFormat.money(dollars, locale: english)
        let hasEuro = euroText.contains("€") && euroText.contains("12,00")
        let hasDollar = dollarText.contains("$") && dollarText.contains("12.00")
        #expect(hasEuro)
        #expect(hasDollar)
    }
}
