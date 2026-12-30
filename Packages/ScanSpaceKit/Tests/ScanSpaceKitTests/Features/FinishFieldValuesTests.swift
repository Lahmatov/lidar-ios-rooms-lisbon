import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FinishFieldValues")
struct FinishFieldValuesTests {
    private let german = Locale(identifier: "de_DE")
    private let posix = Locale(identifier: "en_US_POSIX")

    @Test func commaDecimalsAreRead() {
        // 2,5 m stays 2.5; 53 cm is 0.53 m; 12,5 % is the fraction 0.125.
        #expect(FinishFieldValues.parse("2,5", unit: .metres, range: 1...100) == .value(2.5))
        #expect(FinishFieldValues.parse("53", unit: .length(.cm), range: 0.1...2) == .value(0.53))
        #expect(FinishFieldValues.parse("12,5", unit: .percent, range: 0...1) == .value(0.125))
    }

    @Test func millimetresAreConverted() {
        // 3 mm is 0.003 m.
        let result = FinishFieldValues.parse("3", unit: .length(.mm), range: 0.0005...0.03)
        #expect(result == .value(0.003))
    }

    @Test func unusableTextIsReported() {
        #expect(FinishFieldValues.parse("", unit: .metres, range: 0...1) == .notANumber)
        #expect(FinishFieldValues.parse("-1", unit: .metres, range: 0...1) == .notANumber)
        #expect(FinishFieldValues.parse("8,5", unit: .count, range: 1...1000) == .notWholeNumber)
        #expect(FinishFieldValues.parse("0", unit: .length(.cm), range: 0.01...3) == .outOfRange)
    }

    @Test func storedValuesAreShownInTheUnit() {
        // 0.53 m is 53 cm; 0.125 is 12,5 % in German.
        #expect(FinishFieldValues.text(0.53, unit: .length(.cm), locale: german) == "53")
        #expect(FinishFieldValues.text(0.125, unit: .percent, locale: german) == "12,5")
    }

    @Test func outOfRangeHintNamesTheLimits() {
        // 0.01...3 m is 1...300 cm.
        let hint = FinishFieldValues.hint(for: .outOfRange, unit: .length(.cm), range: 0.01...3, locale: posix)
        #expect(hint == "Enter a value from 1 to 300 cm.")
        #expect(FinishFieldValues.hint(for: .value(1), unit: .metres, range: 0...2) == nil)
    }

    @Test func pricesAreRead() throws {
        // 1999 / 100 = 19.99.
        let expected = try #require(FurniturePrice(amount: Decimal(1999) / Decimal(100), currencyCode: "EUR"))
        let typed = FinishFieldValues.price(amountText: "19,99", currencyCode: "eur", locale: german)

        #expect(typed == .price(expected))
        #expect(FinishFieldValues.price(amountText: " ", currencyCode: "EUR", locale: german) == .empty)
        #expect(FinishFieldValues.price(amountText: "abc", currencyCode: "EUR", locale: german) == .invalidAmount)
        #expect(FinishFieldValues.price(amountText: "5", currencyCode: "EU", locale: german) == .invalidCurrency)
    }

    @Test func aDefaultWasteFollowsThePattern() {
        // Straight 10 % becomes herringbone 20 %; an edited 12 % stays.
        let followed = FinishFieldValues.changingPattern(of: TileParameters(), to: .herringbone)
        let kept = FinishFieldValues.changingPattern(of: PlankParameters(wasteFraction: 0.12), to: .herringbone)

        #expect(followed.wasteFraction == 0.2)
        #expect(followed.pattern == .herringbone)
        #expect(kept.wasteFraction == 0.12)
    }

    @Test func canSizesAreToggledButNeverEmptied() {
        #expect(FinishFieldValues.togglingCanSize(5, in: [1, 10]) == [1, 5, 10])
        #expect(FinishFieldValues.togglingCanSize(1, in: [1, 10]) == [10])
        #expect(FinishFieldValues.togglingCanSize(10, in: [10]) == [10])
    }
}
