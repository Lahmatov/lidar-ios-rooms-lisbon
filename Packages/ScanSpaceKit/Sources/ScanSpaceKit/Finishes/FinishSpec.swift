import Foundation

/// What a surface is finished with. The raw values are the names in `finishes.json`.
///
/// The "nothing chosen" case is called `noFinish`, not `none`, so it can never be
/// confused with `Optional.none` in a comparison such as `spec?.kind == .noFinish`.
public enum FinishKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case noFinish = "none"
    case paint
    case wallpaper
    case tile
    case plank
    case skirting

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .noFinish: "None"
        case .paint: "Paint"
        case .wallpaper: "Wallpaper"
        case .tile: "Tile"
        case .plank: "Plank flooring"
        case .skirting: "Skirting"
        }
    }

    /// What `FinishSpec.unitPrice` is the price of; `nil` for `noFinish`.
    /// Paint is priced per litre because one purchase can mix can sizes.
    public var priceUnitLabel: String? {
        switch self {
        case .noFinish: return nil
        case .paint: return "per litre"
        case .wallpaper: return "per roll"
        case .tile: return "per box"
        case .plank: return "per pack"
        case .skirting: return "per board"
        }
    }
}

/// The part of a room a finish is chosen for.
public enum FinishSurfaceKind: String, Codable, CaseIterable, Sendable {
    case wall
    case floor
    case ceiling
    case skirting

    /// The finish kinds offered for this part, `noFinish` first.
    public var allowedKinds: [FinishKind] {
        switch self {
        case .wall: [.noFinish, .paint, .wallpaper, .tile]
        case .floor: [.noFinish, .plank, .tile]
        case .ceiling: [.noFinish, .paint]
        case .skirting: [.noFinish, .skirting]
        }
    }

    public var displayName: String {
        switch self {
        case .wall: "Walls"
        case .floor: "Floor"
        case .ceiling: "Ceiling"
        case .skirting: "Skirting"
        }
    }
}

/// A finish kind together with its parameters: what the calculators switch over.
public enum FinishProduct: Hashable, Sendable {
    case noFinish
    case paint(PaintParameters)
    case wallpaper(WallpaperParameters)
    case tile(TileParameters)
    case plank(PlankParameters)
    case skirting(SkirtingParameters)

    public var kind: FinishKind {
        switch self {
        case .noFinish: .noFinish
        case .paint: .paint
        case .wallpaper: .wallpaper
        case .tile: .tile
        case .plank: .plank
        case .skirting: .skirting
        }
    }
}

/// What tells one product from another in the shopping list: two finishes with the same
/// key are bought together (their needs are added up before rounding to whole packs).
public struct FinishProductKey: Hashable, Sendable {
    public var kind: FinishKind
    /// Trimmed and lower-cased.
    public var name: String
    public var color: FurnitureColor
    public var unitPrice: FurniturePrice?
    /// The numbers that define a pack of the product (can sizes, roll size and repeat,
    /// piece size and pieces per box, square metres per pack, board length).
    public var pack: [Double]

    public init(kind: FinishKind, name: String, color: FurnitureColor, unitPrice: FurniturePrice?, pack: [Double]) {
        self.kind = kind
        self.name = name
        self.color = color
        self.unitPrice = unitPrice
        self.pack = pack
    }
}

/// One chosen finish: its kind, a product name, a colour, the parameters of the kind and
/// an optional price.
///
/// The parameters of every kind the user has edited are kept, so switching the kind back
/// restores them; only the parameters of `kind` count (`product`). JSON keys of unused
/// kinds are simply absent.
public struct FinishSpec: Codable, Hashable, Sendable {
    public static let maxNameLength = 80

    public var kind: FinishKind
    /// The user's name for the product, e.g. "Matt white". At most `maxNameLength`.
    public var name: String
    public var color: FurnitureColor
    /// Price of one unit (`FinishKind.priceUnitLabel`): a litre of paint, a roll, a box,
    /// a pack or a board. `nil` when unknown; it is then shown as missing, never as zero.
    public var unitPrice: FurniturePrice?
    public var paint: PaintParameters?
    public var wallpaper: WallpaperParameters?
    public var tile: TileParameters?
    public var plank: PlankParameters?
    public var skirting: SkirtingParameters?

    /// A finish of `kind` with the default parameters, name and colour of the kind.
    public init(kind: FinishKind, name: String? = nil, color: FurnitureColor? = nil, unitPrice: FurniturePrice? = nil) {
        self.kind = kind
        self.name = name ?? kind.displayName
        self.color = color ?? FinishSpec.defaultColor(for: kind)
        self.unitPrice = unitPrice
    }

    public init(product: FinishProduct, name: String? = nil, color: FurnitureColor? = nil, unitPrice: FurniturePrice? = nil) {
        self.init(kind: product.kind, name: name, color: color, unitPrice: unitPrice)
        store(product)
    }

    /// The kind with its parameters; the defaults when none were stored for the kind.
    public var product: FinishProduct {
        switch kind {
        case .noFinish: .noFinish
        case .paint: .paint(paint ?? PaintParameters())
        case .wallpaper: .wallpaper(wallpaper ?? WallpaperParameters())
        case .tile: .tile(tile ?? TileParameters())
        case .plank: .plank(plank ?? PlankParameters())
        case .skirting: .skirting(skirting ?? SkirtingParameters())
        }
    }

    /// A copy of this finish with `product` as its kind and parameters.
    public func settingProduct(_ product: FinishProduct) -> FinishSpec {
        var copy = self
        copy.kind = product.kind
        copy.store(product)
        return copy
    }

    /// A copy with another kind. A name that was the old kind's default becomes the new
    /// kind's default; parameters stored earlier for the new kind are used again.
    public func settingKind(_ newKind: FinishKind) -> FinishSpec {
        var copy = self
        if name == kind.displayName { copy.name = newKind.displayName }
        copy.kind = newKind
        return copy
    }

    private mutating func store(_ product: FinishProduct) {
        switch product {
        case .noFinish: break
        case .paint(let parameters): paint = parameters
        case .wallpaper(let parameters): wallpaper = parameters
        case .tile(let parameters): tile = parameters
        case .plank(let parameters): plank = parameters
        case .skirting(let parameters): skirting = parameters
        }
    }

    // MARK: Identity in the shopping list

    public var productKey: FinishProductKey {
        let pack: [Double]
        switch product {
        case .noFinish:
            pack = []
        case .paint(let parameters):
            pack = parameters.canSizes.sorted()
        case .wallpaper(let parameters):
            let matchIndex = WallpaperMatch.allCases.firstIndex(of: parameters.match) ?? 0
            pack = [parameters.rollWidth, parameters.rollLength, parameters.patternRepeat, Double(matchIndex)]
        case .tile(let parameters):
            pack = [parameters.pieceWidth, parameters.pieceLength, Double(parameters.piecesPerBox)]
        case .plank(let parameters):
            pack = [parameters.areaPerPack]
        case .skirting(let parameters):
            pack = [parameters.boardLength]
        }
        return FinishProductKey(
            kind: kind,
            name: FinishSpec.normalizedName(name).lowercased(),
            color: color,
            unitPrice: unitPrice,
            pack: pack
        )
    }

    // MARK: Validation

    /// `false` for a finish a damaged or hostile file could carry: a name that is too
    /// long, a colour outside 0...1 or any stored parameter outside its range.
    public var isValid: Bool {
        guard name.count <= Self.maxNameLength else { return false }
        for component in [color.red, color.green, color.blue] where !FinishBounds.isValid(component, in: 0...1) {
            return false
        }
        guard paint?.isValid ?? true, wallpaper?.isValid ?? true, tile?.isValid ?? true else { return false }
        return (plank?.isValid ?? true) && (skirting?.isValid ?? true)
    }

    /// A copy that is always valid: the name on one line and cut to `maxNameLength`
    /// (the kind's name when blank), every stored parameter inside its range.
    public func clamped() -> FinishSpec {
        var copy = self
        let cleaned = FinishSpec.normalizedName(name)
        copy.name = cleaned.isEmpty ? kind.displayName : cleaned
        copy.color = FurnitureColor(red: color.red, green: color.green, blue: color.blue)
        copy.paint = paint?.clamped()
        copy.wallpaper = wallpaper?.clamped()
        copy.tile = tile?.clamped()
        copy.plank = plank?.clamped()
        copy.skirting = skirting?.clamped()
        return copy
    }

    /// `raw` on one line, trimmed and cut to `maxNameLength` characters.
    public static func normalizedName(_ raw: String) -> String {
        let singleLine = raw.components(separatedBy: .newlines).joined(separator: " ")
        let trimmed = singleLine.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxNameLength))
    }

    // MARK: Defaults

    /// The colour a new finish of `kind` starts with.
    public static func defaultColor(for kind: FinishKind) -> FurnitureColor {
        switch kind {
        case .noFinish, .paint: FurnitureColor(red: 0.93, green: 0.92, blue: 0.89)
        case .wallpaper: FurnitureColor(red: 0.86, green: 0.84, blue: 0.78)
        case .tile: FurnitureColor(red: 0.82, green: 0.83, blue: 0.84)
        case .plank: FurnitureColor(red: 0.78, green: 0.67, blue: 0.53)
        case .skirting: FurnitureColor(red: 0.96, green: 0.96, blue: 0.95)
        }
    }
}
