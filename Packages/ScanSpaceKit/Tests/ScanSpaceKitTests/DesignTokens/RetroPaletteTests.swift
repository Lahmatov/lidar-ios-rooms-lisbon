import Testing
@testable import ScanSpaceKit

@Suite("RetroRGB")
struct RetroRGBTests {
    @Test(arguments: [UInt32(0x000000), 0xFFFFFF, 0xC0C0C0, 0x1084D0, 0x123456, 0x008080, 0xFFFFE1])
    func hexRoundTrips(hex: UInt32) {
        #expect(RetroRGB(hex: hex).hex == hex)
    }

    @Test func componentsAreScaledToZeroOne() {
        let colour = RetroRGB(hex: 0xFF8000)
        #expect(colour.red == 1)
        #expect(abs(colour.green - 128.0 / 255) < 1e-12)
        #expect(colour.blue == 0)
    }

    @Test func outOfRangeAndNonFiniteComponentsAreClamped() {
        let colour = RetroRGB(red: 2, green: -1, blue: .nan)
        #expect(colour.red == 1)
        #expect(colour.green == 0)
        #expect(colour.blue == 0)
    }

    @Test func luminanceOfBlackAndWhite() {
        #expect(RetroRGB(hex: 0x000000).relativeLuminance == 0)
        #expect(abs(RetroRGB(hex: 0xFFFFFF).relativeLuminance - 1) < 1e-9)
    }

    @Test func blackOnWhiteIsTwentyOneToOne() {
        let black = RetroRGB(hex: 0x000000)
        let white = RetroRGB(hex: 0xFFFFFF)
        #expect(abs(black.contrastRatio(with: white) - 21) < 1e-9)
        #expect(abs(white.contrastRatio(with: black) - 21) < 1e-9)
    }

    @Test func sameColourHasContrastOne() {
        let grey = RetroRGB(hex: 0x808080)
        #expect(abs(grey.contrastRatio(with: grey) - 1) < 1e-12)
    }
}

@Suite("RetroPalette")
struct RetroPaletteTests {
    @Test func everyBodyTextPairReachesTheBodyMinimum() {
        #expect(!RetroPalette.bodyTextPairs.isEmpty)
        for pair in RetroPalette.bodyTextPairs {
            #expect(
                pair.contrastRatio >= RetroPalette.minimumTextContrast,
                "\(pair.name): \(pair.contrastRatio) is below \(RetroPalette.minimumTextContrast)"
            )
        }
    }

    @Test func everyLargeTextPairReachesTheLargeMinimum() {
        #expect(!RetroPalette.largeTextPairs.isEmpty)
        for pair in RetroPalette.largeTextPairs {
            #expect(
                pair.contrastRatio >= RetroPalette.minimumLargeTextContrast,
                "\(pair.name): \(pair.contrastRatio) is below \(RetroPalette.minimumLargeTextContrast)"
            )
        }
    }

    @Test func pairNamesAreUnique() {
        let names = (RetroPalette.bodyTextPairs + RetroPalette.largeTextPairs).map(\.name)
        #expect(Set(names).count == names.count)
    }

    @Test func thresholdsAreTheWCAGAAValues() {
        #expect(RetroPalette.minimumTextContrast == 4.5)
        #expect(RetroPalette.minimumLargeTextContrast == 3)
    }

    @Test func classicSurfaceColours() {
        #expect(RetroPalette.face.hex == 0xC0C0C0)
        #expect(RetroPalette.shadow.hex == 0x808080)
        #expect(RetroPalette.titleBarStart.hex == 0x000080)
        #expect(RetroPalette.desktop.hex == 0x008080)
        #expect(RetroPalette.tooltip.hex == 0xFFFFE1)
        #expect(RetroPalette.window.hex == 0xFFFFFF)
    }

    @Test func tonesMapToThePalette() {
        #expect(RetroTone.allCases.count == 5)
        #expect(RetroTone.highlight.color == RetroPalette.highlight)
        #expect(RetroTone.light.color == RetroPalette.light)
        #expect(RetroTone.face.color == RetroPalette.face)
        #expect(RetroTone.shadow.color == RetroPalette.shadow)
        #expect(RetroTone.darkShadow.color == RetroPalette.darkShadow)
    }
}
