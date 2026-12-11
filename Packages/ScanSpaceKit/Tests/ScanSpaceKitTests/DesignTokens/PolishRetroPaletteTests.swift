import Testing
@testable import ScanSpaceKit

@Suite("RetroPalette title bar")
struct PolishRetroPaletteTests {
    @Test func theWholeBarReachesBodyTextContrast() {
        let lowest: Double = RetroPalette.minimumTitleBarContrast()
        #expect(lowest >= RetroPalette.minimumTextContrast)
    }

    @Test func aSingleSampleCountStillChecksBothEnds() {
        let lowest: Double = RetroPalette.minimumTitleBarContrast(sampleCount: 0)
        #expect(lowest >= RetroPalette.minimumTextContrast)
    }

    @Test func endPointsAreTheStartAndEndColours() {
        #expect(RetroPalette.titleBarColor(at: 0) == RetroPalette.titleBarStart)
        #expect(RetroPalette.titleBarColor(at: 1) == RetroPalette.titleBarEnd)
    }

    @Test func titleBarEndHasTheDarkenedValue() {
        #expect(RetroPalette.titleBarEnd.hex == 0x1078C0)
    }

    @Test func mixingClampsTheFraction() {
        let black = RetroRGB(hex: 0x000000)
        let white = RetroRGB(hex: 0xFFFFFF)
        #expect(black.mixed(with: white, fraction: -3) == black)
        #expect(black.mixed(with: white, fraction: 7) == white)
    }

    @Test func mixingTreatsNonFiniteFractionsAsZero() {
        let black = RetroRGB(hex: 0x000000)
        let white = RetroRGB(hex: 0xFFFFFF)
        let nan: Double = Double.nan
        let infinity: Double = Double.infinity
        #expect(black.mixed(with: white, fraction: nan) == black)
        #expect(black.mixed(with: white, fraction: infinity) == black)
    }

    @Test func mixingHalfwayIsTheMidpoint() {
        let black = RetroRGB(hex: 0x000000)
        let white = RetroRGB(hex: 0xFFFFFF)
        let middle = black.mixed(with: white, fraction: 0.5)
        #expect(abs(middle.red - 0.5) < 1e-12)
        #expect(abs(middle.blue - 0.5) < 1e-12)
    }

    @Test func titleOnTitleBarEndIsABodyTextPairNotALargeOne() {
        let name = "title text on title bar end"
        #expect(RetroPalette.bodyTextPairs.contains { $0.name == name })
        #expect(!RetroPalette.largeTextPairs.contains { $0.name == name })
        let ratio: Double = RetroPalette.titleText.contrastRatio(with: RetroPalette.titleBarEnd)
        #expect(ratio >= RetroPalette.minimumTextContrast)
    }
}
