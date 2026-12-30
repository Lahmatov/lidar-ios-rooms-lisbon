import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LengthUnit")
struct LengthUnitTests {
    private let enUS = Locale(identifier: "en_US")
    private let deDE = Locale(identifier: "de_DE")

    @Test(arguments: [
        (LengthUnit.cm, 1.0, 100.0),
        (.mm, 1.0, 1000.0),
        (.cm, 0.0, 0.0),
        (.mm, 0.0254, 25.4),
        (.cm, -0.5, -50.0),
    ])
    func convertsFromMeters(unit: LengthUnit, meters: Double, expected: Double) {
        #expect(abs(unit.fromMeters(meters) - expected) < 1e-9)
    }

    @Test(arguments: LengthUnit.allCases)
    func roundTripsThroughMeters(unit: LengthUnit) {
        for meters in [0.0, 0.001, 0.4567, 2.2, 12.75] {
            #expect(abs(unit.toMeters(unit.fromMeters(meters)) - meters) < 1e-12)
        }
    }

    @Test func formatsCentimetresWithOneDecimal() {
        #expect(LengthUnit.cm.format(meters: 0.4567, locale: enUS) == "45.7 cm")
        #expect(LengthUnit.cm.format(meters: 2.2, locale: enUS) == "220.0 cm")
    }

    @Test func formatsMillimetresWithoutDecimals() {
        #expect(LengthUnit.mm.format(meters: 0.4567, locale: enUS) == "457 mm")
        #expect(LengthUnit.mm.format(meters: 0.0004, locale: enUS) == "0 mm")
    }

    @Test func doesNotGroupThousands() {
        #expect(LengthUnit.mm.format(meters: 12.345, locale: enUS) == "12345 mm")
    }

    @Test func usesLocaleDecimalSeparator() {
        #expect(LengthUnit.cm.format(meters: 0.4567, locale: deDE) == "45,7 cm")
    }

    @Test func rawValuesAreStableForPersistence() {
        #expect(LengthUnit(rawValue: "cm") == .cm)
        #expect(LengthUnit(rawValue: "mm") == .mm)
        #expect(LengthUnit(rawValue: "inch") == nil)
    }
}
