import Foundation
import simd

/// The shape family a procedural model is built as. Finer than `FurnitureCategory`
/// (which stays the stored, user-visible category): the builder derives the kind from
/// the category, keywords in the name and the proportions.
public enum ParametricFurnitureKind: String, CaseIterable, Sendable {
    case sofa
    /// An L-shaped sofa (chaise on one side).
    case cornerSofa
    case armchair
    case chair
    /// A swivel chair on a star base.
    case officeChair
    case bed
    case crib
    case wardrobe
    case chestOfDrawers
    /// Open shelves between two side panels.
    case bookcase
    /// A grid of open cubes (e.g. KALLAX).
    case cubeShelf
    /// A low cabinet with doors.
    case sideboard
    case tvBench
    case television
    case diningTable
    case desk
    case coffeeTable
    case sideTable
    case nightstand
    /// A floor or table lamp: base, pole, shade.
    case lamp
    case rug
    case plant
    case kitchenCabinet
    /// Fridge, washing machine, oven, dishwasher.
    case appliance
    case bathroomFixture
    /// A rounded box for everything else.
    case generic
}

/// Everything a procedural model depends on. Two requests that are equal give equal
/// models, so the request is also the cache key for built geometry, thumbnails and
/// plan symbols (it changes exactly when the item's category, name, size, colour or
/// front changes).
public struct ParametricModelRequest: Hashable, Sendable {
    public var category: FurnitureCategory
    /// The item's name; builders look for keywords in it (e.g. "corner", "white").
    public var name: String
    public var widthCm: Double
    public var depthCm: Double
    public var heightCm: Double
    /// The item's colour. `FurnitureColor.neutral` means "not chosen": the builder then
    /// uses a keyword in the name or the category's default.
    public var color: FurnitureColor
    public var front: FurnitureFront

    public init(
        category: FurnitureCategory,
        name: String,
        widthCm: Double,
        depthCm: Double,
        heightCm: Double,
        color: FurnitureColor = .neutral,
        front: FurnitureFront = .positiveZ
    ) {
        self.category = category
        self.name = name
        self.widthCm = widthCm
        self.depthCm = depthCm
        self.heightCm = heightCm
        self.color = color
        self.front = front
    }

    public init(item: FurnitureItem) {
        self.init(
            category: item.category,
            name: item.name,
            widthCm: item.widthCm,
            depthCm: item.depthCm,
            heightCm: item.heightCm,
            color: item.color,
            front: item.front
        )
    }

    /// `true` when every dimension is finite and positive.
    public var isUsable: Bool {
        [widthCm, depthCm, heightCm].allSatisfy { $0.isFinite && $0 > 0 }
    }

    /// Outer size in metres (`x` width, `y` height, `z` depth). Unusable dimensions are
    /// replaced by `ParametricModel.minimumSideMeters`, so builders never see zero,
    /// negative or non-finite sizes.
    public var sizeMeters: SIMD3<Double> {
        SIMD3<Double>(Self.meters(widthCm), Self.meters(heightCm), Self.meters(depthCm))
    }

    private static func meters(_ centimetres: Double) -> Double {
        guard centimetres.isFinite, centimetres > 0 else { return ParametricModel.minimumSideMeters }
        return Swift.max(centimetres / FurnitureItem.centimetresPerMetre, ParametricModel.minimumSideMeters)
    }
}

/// Builds the procedural model of a catalog item. Pure and deterministic; never traps on
/// odd input (tiny, huge or non-finite sizes give a usable model).
public protocol ParametricModelBuilding: Sendable {
    func model(for request: ParametricModelRequest) -> ParametricModel
}

extension ParametricModel {
    /// Smallest side a model is built with (1 cm, the lower bound of `FurnitureItem.sizeRangeCm`).
    public static let minimumSideMeters: Double = 0.01
    /// Largest corner radius of the generic fallback.
    static let genericCornerRadiusMeters: Double = 0.03

    /// One rounded box that fills the item's size: the last resort of every builder and
    /// the model of `ParametricFurnitureKind.generic`.
    public static func genericFallback(for request: ParametricModelRequest) -> ParametricModel {
        let size = request.sizeMeters
        let shortest: Double = Swift.min(size.x, Swift.min(size.y, size.z))
        let radius: Double = Swift.min(genericCornerRadiusMeters, shortest / 4)
        let body = ParametricPart(
            name: "body",
            primitive: .roundedBox(cornerRadius: radius),
            role: .panel,
            center: SIMD3<Double>(0, size.y / 2, 0),
            size: size
        )
        let palette = ParametricPalette(colors: [.panel: request.color])
        return ParametricModel(kind: .generic, size: size, parts: [body], palette: palette)
    }
}
