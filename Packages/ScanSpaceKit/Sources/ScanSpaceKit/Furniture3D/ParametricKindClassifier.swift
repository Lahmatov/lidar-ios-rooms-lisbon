import Foundation

/// Picks the `ParametricFurnitureKind` of a request from its category, keywords in its
/// name (lower-cased, diacritic-folded, whole words) and its proportions.
///
/// Proportions are measured relative to the front: "width" runs along the front side and
/// "depth" away from it, so a sofa turned to face +X is still classified as a sofa.
enum ParametricKindClassifier {
    /// A sofa deeper than this share of its width is L-shaped.
    static let cornerSofaDepthShare: Double = 0.6
    /// ...and at least this deep (metres); a small, deep loveseat stays a sofa.
    static let cornerSofaMinimumDepth: Double = 1.2
    /// Tables up to this height (metres) are coffee tables.
    static let coffeeTableMaximumHeight: Double = 0.5
    /// Items of category `.other` up to this height (metres) are rugs.
    static let rugMaximumHeight: Double = 0.03
    /// A low table whose sides are both at most this long (metres) and nearly equal is a
    /// side table.
    static let sideTableMaximumSide: Double = 0.6
    /// Width and depth differ by at most this share for a "square" footprint.
    static let squareTolerance: Double = 0.25
    /// Storage up to this height (metres) and at least as wide as tall is a sideboard.
    static let sideboardMaximumHeight: Double = 1.0
    /// Storage at most this wide and this tall (metres) is a nightstand.
    static let nightstandMaximumWidth: Double = 0.6
    static let nightstandMaximumHeight: Double = 0.8

    static func kind(for request: ParametricModelRequest) -> ParametricFurnitureKind {
        let text = searchableText(request.name)
        let shape = Shape(request: request)
        switch request.category {
        case .sofa: return sofaKind(text, shape)
        case .armchair: return .armchair
        case .chair: return chairKind(text)
        case .bed: return text.mentionsAny(Keywords.crib) ? .crib : .bed
        case .crib: return .crib
        case .table: return tableKind(text, shape)
        case .desk: return .desk
        case .wardrobe: return .wardrobe
        case .storage: return storageKind(text, shape)
        case .bookshelf: return text.mentionsAny(Keywords.cubeShelf) ? .cubeShelf : .bookcase
        case .tvUnit: return .tvBench
        case .television: return .television
        case .appliance: return .appliance
        case .bathroom: return .bathroomFixture
        case .lighting: return .lamp
        case .other: return otherKind(text, shape)
        }
    }

    // MARK: Text

    /// `name` folded (case and diacritics), with every run of characters that are not
    /// letters or digits turned into one space, and padded with a space at both ends, so
    /// `text(_:mentions:)` can match whole words and phrases: `" soderhamn corner sofa "`.
    static func searchableText(_ name: String) -> String {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        var result = " "
        for character in folded {
            if character.isLetter || character.isNumber {
                result.append(character)
            } else if result.last != " " {
                result.append(" ")
            }
        }
        if result.last != " " {
            result.append(" ")
        }
        return result
    }

    /// `true` when `text` (from `searchableText`) contains one of `keywords` as whole
    /// words. Keywords are lower case; a phrase uses single spaces (`"black brown"`).
    static func text(_ text: String, mentions keywords: [String]) -> Bool {
        keywords.contains { text.contains(" \($0) ") }
    }

    // MARK: Keyword table

    enum Keywords {
        static let cornerSofa = ["corner", "sectional", "chaise", "chaiselongue", "l shaped", "u shaped", "modular"]
        static let officeChair = ["office", "swivel", "desk chair", "gaming", "task chair"]
        static let armchair = ["armchair", "wing", "lounge", "recliner"]
        static let crib = ["crib", "cot", "cradle"]
        static let nightstand = ["bedside", "nightstand", "night stand", "nightstands"]
        static let desk = ["desk"]
        static let sideTable = ["side", "end", "lamp table"]
        static let coffeeTable = ["coffee"]
        static let drawers = ["drawer", "drawers", "chest", "dresser", "commode"]
        static let kitchen = ["kitchen", "cabinet", "base unit", "wall unit"]
        static let tv = ["tv", "television", "media"]
        static let cubeShelf = ["kallax", "cube", "cubes", "eket", "expedit"]
        static let bookcase = ["bookcase", "bookshelf", "shelf", "shelves", "shelving"]
        static let wardrobe = ["wardrobe", "closet", "armoire"]
        static let rug = ["rug", "carpet", "mat"]
        static let plant = ["plant", "tree", "ficus", "monstera", "palm", "cactus"]
        static let lamp = ["lamp", "light", "lantern"]
        static let appliance = [
            "fridge", "refrigerator", "freezer", "washing machine", "washer", "dryer", "dishwasher", "oven",
        ]
        static let bathroom = ["toilet", "sink", "washbasin", "bathtub", "bath", "shower"]
    }

    // MARK: Per category

    /// Front-relative sizes in metres.
    private struct Shape {
        let width: Double
        let depth: Double
        let height: Double

        init(request: ParametricModelRequest) {
            let size = request.sizeMeters
            let sideways = request.front.quarterTurnsFromPositiveZ % 2 == 1
            width = sideways ? size.z : size.x
            depth = sideways ? size.x : size.z
            height = size.y
        }

        var isSmallSquare: Bool {
            let longer: Double = Swift.max(width, depth)
            let shorter: Double = Swift.min(width, depth)
            let difference: Double = longer - shorter
            let isSquare = difference <= ParametricKindClassifier.squareTolerance * longer
            return isSquare && longer <= ParametricKindClassifier.sideTableMaximumSide
        }
    }

    private static func sofaKind(_ text: String, _ shape: Shape) -> ParametricFurnitureKind {
        let deep: Double = cornerSofaDepthShare * shape.width
        let isDeep = shape.depth > deep && shape.depth >= cornerSofaMinimumDepth
        if text.mentionsAny(Keywords.cornerSofa) || isDeep { return .cornerSofa }
        return .sofa
    }

    private static func chairKind(_ text: String) -> ParametricFurnitureKind {
        if text.mentionsAny(Keywords.officeChair) { return .officeChair }
        if text.mentionsAny(Keywords.armchair) { return .armchair }
        return .chair
    }

    private static func tableKind(_ text: String, _ shape: Shape) -> ParametricFurnitureKind {
        if text.mentionsAny(Keywords.nightstand) { return .nightstand }
        if text.mentionsAny(Keywords.desk) { return .desk }
        if text.mentionsAny(Keywords.sideTable) { return .sideTable }
        if text.mentionsAny(Keywords.coffeeTable) { return .coffeeTable }
        if shape.height <= coffeeTableMaximumHeight {
            return shape.isSmallSquare ? .sideTable : .coffeeTable
        }
        return .diningTable
    }

    private static func storageKind(_ text: String, _ shape: Shape) -> ParametricFurnitureKind {
        if text.mentionsAny(Keywords.nightstand) { return .nightstand }
        if text.mentionsAny(Keywords.drawers) { return .chestOfDrawers }
        if text.mentionsAny(Keywords.tv) { return .tvBench }
        if text.mentionsAny(Keywords.cubeShelf) { return .cubeShelf }
        if text.mentionsAny(Keywords.bookcase) { return .bookcase }
        if text.mentionsAny(Keywords.wardrobe) { return .wardrobe }
        if text.mentionsAny(Keywords.kitchen) { return .kitchenCabinet }
        let isSmall = shape.width <= nightstandMaximumWidth && shape.height <= nightstandMaximumHeight
        if isSmall { return .nightstand }
        if shape.height <= sideboardMaximumHeight && shape.width >= shape.height { return .sideboard }
        if shape.height > shape.width { return .wardrobe }
        return .sideboard
    }

    private static func otherKind(_ text: String, _ shape: Shape) -> ParametricFurnitureKind {
        if text.mentionsAny(Keywords.rug) || shape.height <= rugMaximumHeight { return .rug }
        if text.mentionsAny(Keywords.plant) { return .plant }
        if text.mentionsAny(Keywords.lamp) { return .lamp }
        if text.mentionsAny(Keywords.tv) { return .television }
        if text.mentionsAny(Keywords.appliance) { return .appliance }
        if text.mentionsAny(Keywords.bathroom) { return .bathroomFixture }
        return .generic
    }
}

extension String {
    /// `ParametricKindClassifier.text(self, mentions:)`.
    fileprivate func mentionsAny(_ keywords: [String]) -> Bool {
        ParametricKindClassifier.text(self, mentions: keywords)
    }
}
