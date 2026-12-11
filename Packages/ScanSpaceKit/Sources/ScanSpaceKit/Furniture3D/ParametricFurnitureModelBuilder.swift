import Foundation
import simd

/// The app's procedural furniture builder: picks a `ParametricFurnitureKind` for the
/// request and builds its parts.
///
/// Steps: sanitise the size (`ParametricModelRequest.sizeMeters`), classify the kind
/// (`ParametricKindClassifier`), resolve the colours (`ParametricPaletteResolver`), build
/// the parts with the front on +Z (width and depth swapped first when the item's front is
/// ±X), then turn the model so its front is on the item's front side. The result's `size`
/// is always the item's (width, height, depth). A builder result that is empty, not
/// contained or over `maximumPartCount` is replaced by `ParametricModel.genericFallback`.
///
/// Keep the type name, `init()` and `model(for:)` exactly: the SceneKit renderer, the
/// thumbnails and the 2D plan symbols call them.
public struct ParametricFurnitureModelBuilder: ParametricModelBuilding {
    /// Upper bound on the parts of one model (rendering budget).
    static let maximumPartCount = 80

    public init() {}

    public func model(for request: ParametricModelRequest) -> ParametricModel {
        let kind = ParametricKindClassifier.kind(for: request)
        let palette = ParametricPaletteResolver.palette(for: request, kind: kind)
        let itemSize = request.sizeMeters
        let turns = request.front.quarterTurnsFromPositiveZ
        let isSideways = turns % 2 == 1
        let buildSize = isSideways ? SIMD3<Double>(itemSize.z, itemSize.y, itemSize.x) : itemSize
        let context = ParametricBuildContext(size: buildSize, name: request.name)
        let parts = Self.parts(for: kind, in: context)
        let built = ParametricModel(kind: kind, size: buildSize, parts: parts, palette: palette)
        let turned = built.rotated(byQuarterTurns: turns)
        let isAcceptable = parts.count <= Self.maximumPartCount && built.isContained() && turned.isContained()
        guard isAcceptable else { return ParametricModel.genericFallback(for: request) }
        // `rotated` swaps width and depth back for odd turns; pin the exact item size.
        var result = turned
        result.size = itemSize
        return result
    }

    /// The parts of `kind` in `context` (front on +Z).
    static func parts(for kind: ParametricFurnitureKind, in context: ParametricBuildContext) -> [ParametricPart] {
        switch kind {
        case .sofa: ParametricSeatingBuilder.sofa(context)
        case .cornerSofa: ParametricSeatingBuilder.cornerSofa(context)
        case .armchair: ParametricSeatingBuilder.armchair(context)
        case .chair: ParametricSeatingBuilder.chair(context)
        case .officeChair: ParametricSeatingBuilder.officeChair(context)
        case .bed: ParametricBedBuilder.bed(context)
        case .crib: ParametricBedBuilder.crib(context)
        case .wardrobe: ParametricStorageBuilder.wardrobe(context)
        case .chestOfDrawers: ParametricStorageBuilder.chestOfDrawers(context)
        case .bookcase: ParametricShelfBuilder.bookcase(context)
        case .cubeShelf: ParametricShelfBuilder.cubeShelf(context)
        case .sideboard: ParametricStorageBuilder.sideboard(context)
        case .tvBench: ParametricMediaBuilder.tvBench(context)
        case .television: ParametricMediaBuilder.television(context)
        case .diningTable: ParametricTableBuilder.diningTable(context)
        case .desk: ParametricTableBuilder.desk(context)
        case .coffeeTable: ParametricTableBuilder.coffeeTable(context)
        case .sideTable: ParametricTableBuilder.sideTable(context)
        case .nightstand: ParametricStorageBuilder.nightstand(context)
        case .lamp: ParametricDecorBuilder.lamp(context)
        case .rug: ParametricDecorBuilder.rug(context)
        case .plant: ParametricDecorBuilder.plant(context)
        case .kitchenCabinet: ParametricStorageBuilder.kitchenCabinet(context)
        case .appliance: ParametricFixtureBuilder.appliance(context)
        case .bathroomFixture: ParametricFixtureBuilder.bathroomFixture(context)
        case .generic: [genericBody(context)]
        }
    }

    /// The generic fallback's rounded box, built in the context's frame.
    private static func genericBody(_ context: ParametricBuildContext) -> ParametricPart {
        let shortest: Double = Swift.min(context.width, Swift.min(context.height, context.depth))
        let quarter: Double = shortest / 4
        let radius: Double = Swift.min(ParametricModel.genericCornerRadiusMeters, quarter)
        return context.part(.body, .roundedBox(cornerRadius: radius), .panel,
                            x: context.xSpan, y: context.ySpan, z: context.zSpan)
    }
}
