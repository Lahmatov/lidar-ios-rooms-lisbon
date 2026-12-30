import Foundation
import Testing
@testable import ScanSpaceKit

/// Requests whose keywords or proportions decide the kind.
private let parametricKeywordCases: [(ParametricModelRequest, ParametricFurnitureKind)] = [
    (parametricRequest(.sofa, "Sectional", 280, 100, 85), .cornerSofa),
    (parametricRequest(.sofa, "Sofa with chaise longue", 240, 90, 85), .cornerSofa),
    (parametricRequest(.sofa, "Deep sofa", 200, 130, 85), .cornerSofa),
    (parametricRequest(.sofa, "Two-seat sofa", 160, 85, 80), .sofa),
    (parametricRequest(.chair, "Swivel chair", 60, 60, 110), .officeChair),
    (parametricRequest(.chair, "Desk chair", 60, 60, 110), .officeChair),
    (parametricRequest(.chair, "Wing chair", 80, 90, 105), .armchair),
    (parametricRequest(.table, "Coffee table", 120, 60, 45), .coffeeTable),
    (parametricRequest(.table, "Low table", 110, 60, 40), .coffeeTable),
    (parametricRequest(.table, "Small table", 45, 45, 50), .sideTable),
    (parametricRequest(.table, "Side table", 45, 45, 60), .sideTable),
    (parametricRequest(.table, "Bedside table", 45, 40, 55), .nightstand),
    (parametricRequest(.table, "Kitchen table", 120, 80, 75), .diningTable),
    (parametricRequest(.storage, "Chest", 80, 45, 90), .chestOfDrawers),
    (parametricRequest(.storage, "Dresser", 120, 50, 90), .chestOfDrawers),
    (parametricRequest(.storage, "Bedside unit", 40, 35, 50), .nightstand),
    (parametricRequest(.storage, "Kitchen base unit", 80, 60, 90), .kitchenCabinet),
    (parametricRequest(.storage, "Cabinet", 80, 40, 90), .kitchenCabinet),
    (parametricRequest(.storage, "Low unit", 180, 40, 60), .sideboard),
    (parametricRequest(.storage, "Tall unit", 60, 40, 180), .wardrobe),
    (parametricRequest(.bookshelf, "Cube storage", 77, 39, 77), .cubeShelf),
    (parametricRequest(.bookshelf, "Shelf", 80, 30, 180), .bookcase),
    (parametricRequest(.bed, "Cot", 60, 120, 90), .crib),
    (parametricRequest(.tvUnit, "Media console", 150, 40, 50), .tvBench),
    (parametricRequest(.television, "TV 55 inch", 123, 8, 71), .television),
    (parametricRequest(.lighting, "Pendant", 40, 40, 40), .lamp),
    (parametricRequest(.appliance, "Washing machine", 60, 60, 85), .appliance),
    (parametricRequest(.bathroom, "Toilet", 38, 65, 80), .bathroomFixture),
    (parametricRequest(.other, "Carpet", 200, 300, 2), .rug),
    (parametricRequest(.other, "Something flat", 100, 100, 3), .rug),
    (parametricRequest(.other, "Monstera plant", 60, 60, 120), .plant),
    (parametricRequest(.other, "Floor lamp", 40, 40, 160), .lamp),
    (parametricRequest(.other, "Box", 50, 50, 50), .generic),
    (parametricRequest(.desk, "Writing desk", 100, 50, 75), .desk),
    (parametricRequest(.wardrobe, "Closet", 100, 60, 200), .wardrobe),
]

@Suite("Parametric kind classifier")
struct ParametricKindClassifierTests {
    /// Expected kind of every bundled item, by name (generic set first, then the IKEA set).
    private static let parametricBundledKinds: [String: ParametricFurnitureKind] = [
        "Sofa": .sofa,
        "Armchair": .armchair,
        "Double bed 160 × 200": .bed,
        "Single bed 90 × 200": .bed,
        "Wardrobe": .wardrobe,
        "Dining table": .diningTable,
        "Dining chair": .chair,
        "Desk": .desk,
        "TV unit": .tvBench,
        "Bookshelf": .bookcase,
        "Crib": .crib,
        "KIVIK 3-seat sofa": .sofa,
        "KIVIK 2-seat sofa": .sofa,
        "EKTORP 3-seat sofa": .sofa,
        "EKTORP 2-seat sofa": .sofa,
        "FRIHETEN corner sofa-bed": .cornerSofa,
        "SÖDERHAMN 3-seat sofa": .sofa,
        "LANDSKRONA 3-seat sofa": .sofa,
        "KLIPPAN 2-seat sofa": .sofa,
        "POÄNG armchair": .armchair,
        "STRANDMON wing chair": .armchair,
        "MALM bed frame 160x200": .bed,
        "MALM bed frame 90x200": .bed,
        "MALM 6-drawer chest": .chestOfDrawers,
        "HEMNES bed frame 160x200": .bed,
        "HEMNES 6-drawer chest": .chestOfDrawers,
        "HEMNES bookcase": .bookcase,
        "HEMNES TV unit": .tvBench,
        "BRIMNES bed frame 160x200": .bed,
        "BRIMNES wardrobe": .wardrobe,
        "PAX wardrobe 100 cm": .wardrobe,
        "PAX wardrobe 150 cm": .wardrobe,
        "PAX wardrobe 200 cm": .wardrobe,
        "BILLY bookcase 80x202": .bookcase,
        "BILLY bookcase 40x202": .bookcase,
        "BILLY bookcase 80x106": .bookcase,
        "KALLAX shelf unit 2x2": .cubeShelf,
        "KALLAX shelf unit 2x4": .cubeShelf,
        "KALLAX shelf unit 4x4": .cubeShelf,
        "LACK coffee table": .coffeeTable,
        "LACK side table": .sideTable,
        "LACK TV unit": .tvBench,
        "BESTÅ TV bench": .tvBench,
        "BESTÅ storage combination": .sideboard,
        "MELLTORP dining table": .diningTable,
        "EKEDALEN extendable table": .diningTable,
        "LISABO dining table": .diningTable,
        "INGATORP extendable table": .diningTable,
        "EKEDALEN chair": .chair,
        "BEKANT desk 160x80": .desk,
        "MICKE desk": .desk,
        "ALEX desk": .desk,
        "MARKUS office chair": .officeChair,
        "SUNDVIK crib": .crib,
        "SNIGLAR crib": .crib,
    ]

    @Test("every bundled item gets its expected kind and none falls back to generic")
    func bundledItems() throws {
        let items = try parametricBundledItems()
        #expect(items.count == Self.parametricBundledKinds.count)
        for item in items {
            let kind = ParametricKindClassifier.kind(for: ParametricModelRequest(item: item))
            #expect(Self.parametricBundledKinds[item.name] == kind, "\(item.name) -> \(kind)")
            #expect(kind != .generic, "\(item.name) falls back to generic")
        }
    }

    @Test("every sample request used by the builder tests has its kind", arguments: ParametricFurnitureKind.allCases)
    func samples(kind: ParametricFurnitureKind) {
        #expect(ParametricKindClassifier.kind(for: parametricSampleRequest(for: kind)) == kind)
    }

    @Test("keywords and proportions pick the kind", arguments: parametricKeywordCases)
    func keywords(request: ParametricModelRequest, expected: ParametricFurnitureKind) {
        #expect(ParametricKindClassifier.kind(for: request) == expected, "\(request.name)")
    }

    @Test("names are lower-cased, diacritic-folded and split into padded words")
    func searchableText() {
        #expect(ParametricKindClassifier.searchableText("SÖDERHAMN Corner-Sofa") == " soderhamn corner sofa ")
        #expect(ParametricKindClassifier.searchableText("  BESTÅ  TV-bench, black/brown ") == " besta tv bench black brown ")
        #expect(ParametricKindClassifier.searchableText("") == " ")
        #expect(ParametricKindClassifier.searchableText("Double bed 160 × 200") == " double bed 160 200 ")
    }

    @Test("keywords match whole words only")
    func wholeWords() {
        let text = ParametricKindClassifier.searchableText("Soak tub, cornered")
        #expect(!ParametricKindClassifier.text(text, mentions: ["oak"]))
        #expect(!ParametricKindClassifier.text(text, mentions: ["corner"]))
        #expect(ParametricKindClassifier.text(text, mentions: ["tub"]))
        let phrase = ParametricKindClassifier.searchableText("MALM bed, black-brown")
        #expect(ParametricKindClassifier.text(phrase, mentions: ["black brown"]))
    }

    @Test("unusable sizes still classify without trapping")
    func unusableSizes() {
        let nan = parametricRequest(.sofa, "Sofa", .nan, .infinity, -1)
        let kind = ParametricKindClassifier.kind(for: nan)
        #expect(ParametricFurnitureKind.allCases.contains(kind))
        #expect(ParametricKindClassifier.kind(for: parametricRequest(.other, "Thing", .nan, .nan, .nan)) == .rug)
    }
}
