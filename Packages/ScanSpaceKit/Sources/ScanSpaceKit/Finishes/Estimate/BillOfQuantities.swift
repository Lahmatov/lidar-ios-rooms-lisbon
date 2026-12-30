import Foundation

// The bill of quantities of the material estimate (Phase 8): rows by room, the
// consolidated shopping list, optional furniture and totals per currency. See
// `MaterialEstimateTypes.swift` for the quantities and money types it is made of.

// MARK: - Bill of quantities

/// One row of a room: what one finish needs there, before rounding to packs.
public struct EstimateLine: Identifiable, Equatable, Sendable {
    /// Unique within the bill and stable for the same document and plan.
    public var id: String
    public var material: EstimateMaterial
    /// What the row covers, e.g. "Walls (3 of 4)", "Floor", "Ceiling", "Skirting".
    public var surfaceTitle: String
    public var productName: String
    /// The product the row is added to in the shopping list.
    public var productKey: FinishProductKey
    /// The measured surface the need is calculated from: square metres after the
    /// material's openings policy, or metres of skirting run.
    public var basis: Double
    public var basisUnit: QuantityUnit
    /// `nil` when `issue` is set.
    public var need: MaterialNeed?
    /// The need at the product's price, not rounded to packs; `nil` without a price or
    /// a need.
    public var cost: FurniturePrice?
    /// The row has a need but the product has no price.
    public var isPriceMissing: Bool
    public var issue: FinishCalculationError?
    /// The values the row was calculated with, one short sentence each.
    public var assumptions: [String]
    /// The kind of surface the row covers; `nil` when it is not known.
    public var surface: FinishSurfaceKind?

    public init(
        id: String,
        material: EstimateMaterial,
        surfaceTitle: String,
        productName: String,
        productKey: FinishProductKey,
        basis: Double,
        basisUnit: QuantityUnit,
        need: MaterialNeed?,
        cost: FurniturePrice? = nil,
        isPriceMissing: Bool = false,
        issue: FinishCalculationError? = nil,
        assumptions: [String] = [],
        surface: FinishSurfaceKind? = nil
    ) {
        self.id = id
        self.material = material
        self.surfaceTitle = surfaceTitle
        self.surface = surface
        self.productName = productName
        self.productKey = productKey
        self.basis = basis
        self.basisUnit = basisUnit
        self.need = need
        self.cost = cost
        self.isPriceMissing = isPriceMissing
        self.issue = issue
        self.assumptions = assumptions
    }
}

/// The rows of one room with their subtotal.
public struct EstimateRoomSection: Identifiable, Equatable, Sendable {
    /// `RoomSurfaceMeasurement.id`.
    public var id: String
    public var roomID: UUID?
    public var name: String
    public var floorArea: Double
    /// Sum of the wall faces' areas with every opening deducted.
    public var wallArea: Double
    public var perimeter: Double
    public var ceilingHeight: Double?
    /// The room has no walls in the plan: its wall rows use the assumed height.
    public var usesAssumedHeight: Bool
    public var lines: [EstimateLine]
    /// Sum of the rows' costs before pack rounding; a row without a price or with an
    /// issue counts as missing.
    public var subtotal: CostSummary
    /// `RoomSurfaceMeasurement.missingWallLength`: metres of the outline without a wall in
    /// the scan, 0 when not significant.
    public var missingWallLength: Double

    public init(
        id: String,
        roomID: UUID?,
        name: String,
        floorArea: Double,
        wallArea: Double,
        perimeter: Double,
        ceilingHeight: Double?,
        usesAssumedHeight: Bool,
        lines: [EstimateLine],
        subtotal: CostSummary,
        missingWallLength: Double = 0
    ) {
        self.id = id
        self.roomID = roomID
        self.name = name
        self.floorArea = floorArea
        self.wallArea = wallArea
        self.perimeter = perimeter
        self.ceilingHeight = ceilingHeight
        self.usesAssumedHeight = usesAssumedHeight
        self.lines = lines
        self.subtotal = subtotal
        self.missingWallLength = missingWallLength
    }

    /// The text to show with the room's wall quantities; `nil` when walls stand all around.
    public func missingWallsNote(unit: LengthUnit, locale: Locale = .current) -> String? {
        FinishEstimateText.missingWallsNote(metres: missingWallLength, unit: unit, locale: locale)
    }
}

/// One product of the shopping list: the needs of all rooms added up, then rounded up
/// to whole packs.
public struct ShoppingItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var material: EstimateMaterial
    public var productName: String
    public var color: FurnitureColor
    /// The aggregated need of all rooms.
    public var need: MaterialNeed
    /// `nil` when `issue` is set.
    public var purchase: PurchaseQuantity?
    /// The price of one unit as entered (`unitPriceLabel` says of what).
    public var unitPrice: FurniturePrice?
    /// "per litre", "per roll", "per box", "per pack", "per board", "per kg".
    public var unitPriceLabel: String
    /// What the purchase costs; `nil` without a price or a purchase.
    public var cost: FurniturePrice?
    /// Number of rooms the product is used in.
    public var roomCount: Int
    public var issue: FinishCalculationError?
    public var assumptions: [String]

    public init(
        id: String,
        material: EstimateMaterial,
        productName: String,
        color: FurnitureColor,
        need: MaterialNeed,
        purchase: PurchaseQuantity?,
        unitPrice: FurniturePrice?,
        unitPriceLabel: String,
        cost: FurniturePrice?,
        roomCount: Int,
        issue: FinishCalculationError? = nil,
        assumptions: [String] = []
    ) {
        self.id = id
        self.material = material
        self.productName = productName
        self.color = color
        self.need = need
        self.purchase = purchase
        self.unitPrice = unitPrice
        self.unitPriceLabel = unitPriceLabel
        self.cost = cost
        self.roomCount = roomCount
        self.issue = issue
        self.assumptions = assumptions
    }
}

/// A piece of furniture of the selected layout, as the estimate takes it in.
public struct FurnitureCostInput: Equatable, Sendable {
    public var name: String
    /// How often the item is placed.
    public var quantity: Int
    /// `FurnitureItem.price`; `nil` when the item has none.
    public var unitPrice: FurniturePrice?

    public init(name: String, quantity: Int, unitPrice: FurniturePrice?) {
        self.name = name
        self.quantity = quantity
        self.unitPrice = unitPrice
    }
}

/// A furniture row of the bill.
public struct FurnitureCostRow: Identifiable, Equatable, Sendable {
    /// Position in the bill's furniture list.
    public var id: Int
    public var name: String
    public var quantity: Int
    public var unitPrice: FurniturePrice?
    /// Quantity times unit price; `nil` without a price.
    public var cost: FurniturePrice?

    public init(id: Int, name: String, quantity: Int, unitPrice: FurniturePrice?, cost: FurniturePrice?) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.cost = cost
    }
}

/// The estimate: rows by room with subtotals, the consolidated shopping list, optional
/// furniture and the totals per currency.
public struct BillOfQuantities: Equatable, Sendable {
    /// Rooms that have at least one row, in plan order.
    public var rooms: [EstimateRoomSection]
    /// One item per product, sorted by material and name.
    public var shoppingList: [ShoppingItem]
    /// Empty when the furniture is not included.
    public var furniture: [FurnitureCostRow]
    /// Cost of the shopping list (whole packs).
    public var materialsTotal: CostSummary
    public var furnitureTotal: CostSummary
    /// Materials plus furniture, per currency.
    public var grandTotal: CostSummary
    /// Statements that hold for the whole bill (flat ceilings, the assumed wall height
    /// when it was used, estimates among the defaults).
    public var assumptions: [String]
    /// `FinishEstimateText.aggregationNote` and `.approximateNote`, in that order.
    public var notes: [String]

    public init(
        rooms: [EstimateRoomSection] = [],
        shoppingList: [ShoppingItem] = [],
        furniture: [FurnitureCostRow] = [],
        materialsTotal: CostSummary = .zero,
        furnitureTotal: CostSummary = .zero,
        grandTotal: CostSummary = .zero,
        assumptions: [String] = [],
        notes: [String] = [FinishEstimateText.aggregationNote, FinishEstimateText.approximateNote]
    ) {
        self.rooms = rooms
        self.shoppingList = shoppingList
        self.furniture = furniture
        self.materialsTotal = materialsTotal
        self.furnitureTotal = furnitureTotal
        self.grandTotal = grandTotal
        self.assumptions = assumptions
        self.notes = notes
    }

    public static let empty = BillOfQuantities()

    /// Nothing to buy and no furniture.
    public var isEmpty: Bool { rooms.isEmpty && shoppingList.isEmpty && furniture.isEmpty }
}

/// Fixed texts of the estimate, shared by the screen, the PDF and the CSV.
public enum FinishEstimateText {
    public static let approximateNote = "Approximate: measurements come from a scan. Check them on site before you buy."
    public static let aggregationNote =
        "Shopping list: identical products are added up across rooms first, then rounded up to whole packs. Room rows show the need before rounding."
    public static let missingPrice = "No price"
    public static let incompleteTotal = "Incomplete: some prices are missing"
    public static let assumedHeightNote = "Wall height is assumed: this room has no walls in the plan."
    public static let estimateLabel = "Estimate"

    /// Says how much of a room's outline has no wall, rounded to 10 cm; `nil` for 0
    /// (`RoomSurfaceMeasurement.missingWallLength`). It does not claim that a wall was
    /// missed: an open-plan boundary has none.
    public static func missingWallsNote(metres: Double, unit: LengthUnit, locale: Locale = .current) -> String? {
        guard metres.isFinite, metres > 0 else { return nil }
        let rounded = (metres * 10).rounded() / 10
        let number = FinishNumberFormat.string(unit.fromMeters(rounded), maxFractionDigits: 0, locale: locale)
        return "About \(number) \(unit.symbol) of this room's outline has no wall in the scan. "
            + "If there is a wall, the wall quantities are too low."
    }
}
