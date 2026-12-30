import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Parametric palette resolver")
struct ParametricPaletteResolverTests {
    private func parametricPalette(_ request: ParametricModelRequest) -> ParametricPalette {
        let kind = ParametricKindClassifier.kind(for: request)
        return ParametricPaletteResolver.palette(for: request, kind: kind)
    }

    @Test("a neutral colour uses the category's default on the main role")
    func neutralUsesDefault() {
        let request = parametricRequest(.sofa, "KIVIK 3-seat sofa", 228, 95, 83)
        let palette = parametricPalette(request)
        #expect(ParametricPaletteResolver.mainRole(for: .sofa) == .fabric)
        #expect(palette.color(for: .fabric) == GenericFurnitureCatalog.defaultColor(for: .sofa))
    }

    @Test("an explicit colour overrides the main role", arguments: ParametricFurnitureKind.allCases)
    func explicitColor(kind: ParametricFurnitureKind) {
        let red = FurnitureColor(red: 0.8, green: 0.1, blue: 0.1)
        var request = parametricSampleRequest(for: kind)
        request.color = red
        let palette = ParametricPaletteResolver.palette(for: request, kind: kind)
        #expect(palette.color(for: ParametricPaletteResolver.mainRole(for: kind)) == red)
    }

    @Test("an explicit colour wins over a colour word in the name")
    func explicitBeatsKeyword() {
        let red = FurnitureColor(red: 0.8, green: 0.1, blue: 0.1)
        let request = parametricRequest(.wardrobe, "Wardrobe, white", 100, 60, 200, color: red)
        #expect(parametricPalette(request).color(for: .panel) == red)
    }

    @Test(
        "colour words in the name override the default",
        arguments: [
            ("white", ParametricPaletteResolver.KeywordColor.white),
            ("black", .black),
            ("black-brown", .blackBrown),
            ("brown", .brown),
            ("birch", .birch),
            ("oak", .oak),
            ("walnut", .walnut),
            ("grey", .grey),
            ("gray", .grey),
            ("beige", .beige),
            ("blue", .blue),
            ("green", .green),
            ("red", .red),
        ]
    )
    func keywords(word: String, expected: ParametricPaletteResolver.KeywordColor) {
        let request = parametricRequest(.storage, "MALM 6-drawer chest, \(word)", 160, 48, 78)
        #expect(ParametricPaletteResolver.keywordColor(in: request.name) == expected)
        #expect(parametricPalette(request).color(for: .panel) == expected.color)
    }

    @Test("names without a colour word have no keyword colour")
    func noKeyword() {
        #expect(ParametricPaletteResolver.keywordColor(in: "KALLAX shelf unit") == nil)
        #expect(ParametricPaletteResolver.keywordColor(in: "Redwood bench") == nil)
        #expect(ParametricPaletteResolver.keywordColor(in: "") == nil)
    }

    @Test("a bed's colour word paints the frame, the explicit colour the bedding")
    func bedRoles() {
        let blue = FurnitureColor(red: 0.2, green: 0.3, blue: 0.7)
        let request = parametricRequest(.bed, "MALM bed frame, white", 166, 209, 100, color: blue)
        let palette = parametricPalette(request)
        #expect(palette.color(for: .bedding) == blue)
        #expect(palette.color(for: .wood) == ParametricPaletteResolver.KeywordColor.white.color)
    }

    @Test("cushions are a little lighter than the fabric", arguments: [
        ParametricFurnitureKind.sofa, .cornerSofa, .armchair,
    ])
    func cushionsLighter(kind: ParametricFurnitureKind) {
        let palette = ParametricPaletteResolver.palette(for: parametricSampleRequest(for: kind), kind: kind)
        let fabric = palette.color(for: .fabric)
        let cushion = palette.color(for: .cushion)
        #expect(cushion.red > fabric.red && cushion.green > fabric.green && cushion.blue > fabric.blue)
        let gap: Double = cushion.red - fabric.red
        #expect(gap < 0.2)
    }

    @Test("an item of category other keeps the role's own colour (no grey plants)")
    func otherCategory() {
        let request = parametricSampleRequest(for: .plant)
        let palette = parametricPalette(request)
        #expect(palette.color(for: .foliage) == ParametricMaterialRole.foliage.defaultColor)
    }

    @Test("every resolved colour is in range", arguments: ParametricFurnitureKind.allCases)
    func colorsInRange(kind: ParametricFurnitureKind) {
        let palette = ParametricPaletteResolver.palette(for: parametricSampleRequest(for: kind), kind: kind)
        for color in palette.colors.values {
            let components: [Double] = [color.red, color.green, color.blue]
            #expect(components.allSatisfy { (0...1).contains($0) })
        }
    }

    @Test("the built model carries the resolved palette")
    func modelCarriesPalette() {
        let request = parametricRequest(.wardrobe, "PAX wardrobe, black-brown", 100, 58, 201)
        let model = parametricBuild(request)
        #expect(model.palette.color(for: .panel) == ParametricPaletteResolver.KeywordColor.blackBrown.color)
    }
}
