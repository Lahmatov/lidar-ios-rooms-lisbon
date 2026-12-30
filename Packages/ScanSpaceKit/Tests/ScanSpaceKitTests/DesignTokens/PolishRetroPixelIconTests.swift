import Testing
@testable import ScanSpaceKit

@Suite("RetroPixelIcon")
struct PolishRetroPixelIconTests {
    @Test func everyIconIsASixteenBySixteenGrid() {
        for icon in RetroPixelIcon.all {
            #expect(icon.rows.count == 16, "\(icon.name) rows")
            for row in icon.rows {
                #expect(row.count == 16, "\(icon.name) row width")
            }
            #expect(icon.isValid, "\(icon.name) is valid")
        }
    }

    @Test func everyIconUsesOnlyPaletteCharacters() {
        for icon in RetroPixelIcon.all {
            for character in icon.rows.joined() {
                let isKnown = character == RetroPixelIcon.transparent || RetroPixelIcon.palette[character] != nil
                #expect(isKnown, "\(icon.name) uses \(character)")
            }
        }
    }

    @Test func noIconIsBlank() {
        for icon in RetroPixelIcon.all {
            #expect(icon.filledCellCount > 20, "\(icon.name) is blank or nearly")
        }
    }

    @Test func allIconsAreDistinctAndNamesAreUnique() {
        let grids = Set(RetroPixelIcon.all.map(\.rows))
        let names = Set(RetroPixelIcon.all.map(\.name))
        #expect(grids.count == RetroPixelIcon.all.count)
        #expect(names.count == RetroPixelIcon.all.count)
    }

    @Test func malformedGridsAreNotValid() {
        let short = RetroPixelIcon(name: "short", rows: Array(repeating: String(repeating: ".", count: 16), count: 15))
        let narrow = RetroPixelIcon(name: "narrow", rows: Array(repeating: ".", count: 16))
        let unknown = RetroPixelIcon(name: "unknown", rows: Array(repeating: String(repeating: "?", count: 16), count: 16))
        #expect(!short.isValid)
        #expect(!narrow.isValid)
        #expect(!unknown.isValid)
    }

    @Test func colourLookupMapsCharactersAndRejectsOutOfRange() {
        let icon = RetroPixelIcon.cube
        #expect(icon.color(row: 0, column: 0) == nil)
        #expect(icon.color(row: 1, column: 4) == RetroPalette.text)
        #expect(icon.color(row: -1, column: 0) == nil)
        #expect(icon.color(row: 0, column: 16) == nil)
        #expect(icon.color(row: 16, column: 0) == nil)
    }

    @Test func messageIconsKeepTheirSeverityColours() {
        #expect(RetroPixelIcon.warning.color(row: 6, column: 5) == RetroPalette.iconWarning)
        #expect(RetroPixelIcon.error.color(row: 2, column: 5) == RetroPalette.iconError)
        #expect(RetroPixelIcon.info.color(row: 2, column: 5) == RetroPalette.iconInfo)
    }
}
