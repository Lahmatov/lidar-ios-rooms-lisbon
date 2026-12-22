import Foundation

/// The colours of a procedural model.
///
/// Order of precedence for the kind's main role: the item's colour when it is not
/// `FurnitureColor.neutral` ("not chosen"), else a colour word in the name, else the
/// category's default (`GenericFurnitureCatalog.defaultColor(for:)`; items of category
/// `.other` keep the role's own colour). A colour word paints the kind's finish role,
/// which is the main role except for beds (the word names the frame, the item's colour
/// the bedding). Cushions are drawn a little lighter than the fabric.
enum ParametricPaletteResolver {
    /// How much lighter cushions are than the fabric (share of the way to white).
    static let cushionLightening: Double = 0.15

    /// Colour words recognised in a name, most specific first.
    enum KeywordColor: String, CaseIterable, Sendable {
        case blackBrown
        case white
        case black
        case brown
        case birch
        case oak
        case walnut
        case grey
        case beige
        case blue
        case green
        case red

        /// Words of `ParametricKindClassifier.searchableText` that name the colour.
        var words: [String] {
            switch self {
            case .blackBrown: ["black brown", "blackbrown"]
            case .white: ["white"]
            case .black: ["black"]
            case .brown: ["brown"]
            case .birch: ["birch"]
            case .oak: ["oak"]
            case .walnut: ["walnut"]
            case .grey: ["grey", "gray"]
            case .beige: ["beige"]
            case .blue: ["blue"]
            case .green: ["green"]
            case .red: ["red"]
            }
        }

        var color: FurnitureColor {
            switch self {
            case .blackBrown: FurnitureColor(red: 0.20, green: 0.16, blue: 0.13)
            case .white: FurnitureColor(red: 0.94, green: 0.94, blue: 0.92)
            case .black: FurnitureColor(red: 0.10, green: 0.10, blue: 0.11)
            case .brown: FurnitureColor(red: 0.45, green: 0.32, blue: 0.22)
            case .birch: FurnitureColor(red: 0.86, green: 0.76, blue: 0.60)
            case .oak: FurnitureColor(red: 0.76, green: 0.62, blue: 0.44)
            case .walnut: FurnitureColor(red: 0.40, green: 0.28, blue: 0.19)
            case .grey: FurnitureColor(red: 0.55, green: 0.56, blue: 0.57)
            case .beige: FurnitureColor(red: 0.84, green: 0.78, blue: 0.67)
            case .blue: FurnitureColor(red: 0.29, green: 0.41, blue: 0.62)
            case .green: FurnitureColor(red: 0.35, green: 0.51, blue: 0.38)
            case .red: FurnitureColor(red: 0.70, green: 0.22, blue: 0.20)
            }
        }
    }

    static func palette(for request: ParametricModelRequest, kind: ParametricFurnitureKind) -> ParametricPalette {
        let main = mainRole(for: kind)
        let finish = finishRole(for: kind)
        var colors = baseColors(for: kind)
        if request.category != .other {
            colors[main] = GenericFurnitureCatalog.defaultColor(for: request.category)
        }
        if let keyword = keywordColor(in: request.name) {
            colors[finish] = keyword.color
        }
        if request.color != .neutral {
            colors[main] = request.color
        }
        if let fabric = colors[.fabric] {
            colors[.cushion] = lightened(fabric)
        }
        return ParametricPalette(colors: colors)
    }

    /// The role that takes the item's colour.
    static func mainRole(for kind: ParametricFurnitureKind) -> ParametricMaterialRole {
        switch kind {
        case .sofa, .cornerSofa, .armchair, .officeChair: .fabric
        case .chair, .crib, .diningTable, .desk, .coffeeTable, .sideTable: .wood
        case .bed: .bedding
        case .wardrobe, .chestOfDrawers, .bookcase, .cubeShelf, .sideboard, .tvBench, .nightstand,
             .kitchenCabinet, .appliance, .generic:
            .panel
        case .television: .plastic
        case .lamp: .lampShade
        case .rug: .rug
        case .plant: .ceramic
        case .bathroomFixture: .ceramic
        }
    }

    /// The role a colour word in the name paints.
    static func finishRole(for kind: ParametricFurnitureKind) -> ParametricMaterialRole {
        switch kind {
        case .bed: .wood
        case .lamp: .metal
        default: mainRole(for: kind)
        }
    }

    /// The first colour word in `name`, most specific first (`black-brown` before `black`).
    static func keywordColor(in name: String) -> KeywordColor? {
        let text = ParametricKindClassifier.searchableText(name)
        return KeywordColor.allCases.first { ParametricKindClassifier.text(text, mentions: $0.words) }
    }

    /// Kind-specific colours of the secondary roles.
    private static func baseColors(for kind: ParametricFurnitureKind) -> [ParametricMaterialRole: FurnitureColor] {
        switch kind {
        case .sofa, .cornerSofa, .armchair:
            // Dark wooden legs.
            [.wood: FurnitureColor(red: 0.32, green: 0.23, blue: 0.16)]
        case .officeChair:
            [.plastic: FurnitureColor(red: 0.16, green: 0.16, blue: 0.17)]
        case .lamp:
            [.metal: FurnitureColor(red: 0.18, green: 0.18, blue: 0.19)]
        case .plant:
            [.wood: FurnitureColor(red: 0.42, green: 0.30, blue: 0.20)]
        case .television:
            [.plastic: FurnitureColor(red: 0.12, green: 0.12, blue: 0.14)]
        default:
            [:]
        }
    }

    private static func lightened(_ color: FurnitureColor) -> FurnitureColor {
        let share = cushionLightening
        let red: Double = color.red + (1 - color.red) * share
        let green: Double = color.green + (1 - color.green) * share
        let blue: Double = color.blue + (1 - color.blue) * share
        return FurnitureColor(red: red, green: green, blue: blue)
    }
}
