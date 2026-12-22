import Foundation

/// A placement with its catalog item and the name the validator uses for it in
/// messages for the model.
public struct LayoutValidationPlacement: Identifiable, Equatable, Sendable {
    public var placement: FurniturePlacement
    public var item: FurnitureItem
    /// How model-facing messages refer to this placement, e.g. `placement 2 (i7 "MALM bed")`.
    /// Must already be sanitised (single line, no control characters).
    public var modelLabel: String

    public init(placement: FurniturePlacement, item: FurnitureItem, modelLabel: String) {
        self.placement = placement
        self.item = item
        self.modelLabel = modelLabel
    }

    public var id: UUID { placement.id }

    /// The four corners of the item's box in the plan (see `LayoutMath.footprint`).
    public var footprint: [PlanPoint] {
        LayoutMath.footprint(of: placement, item: item)
    }

    public var resolved: ResolvedPlacement {
        ResolvedPlacement(placement: placement, item: item)
    }
}

/// Everything one validation run looks at. The validator reads nothing else, so the
/// same input always gives the same report.
public struct LayoutValidationInput: Equatable, Sendable {
    public var plan: FloorPlan
    /// In layout order. A placement's room is `placement.roomID` when that room exists,
    /// otherwise the first room whose outline contains its centre.
    public var placements: [LayoutValidationPlacement]
    public var settings: LayoutValidatorSettings
    /// Names for rooms, doors, windows, openings and fixed objects in model-facing
    /// messages, by element id (e.g. `door d2`, `room r1 "Living room"`). Elements
    /// without an entry are named by kind and position (`door 2`).
    public var featureLabels: [UUID: String]

    public init(
        plan: FloorPlan,
        placements: [LayoutValidationPlacement],
        settings: LayoutValidatorSettings = .default,
        featureLabels: [UUID: String] = [:]
    ) {
        self.plan = plan
        self.placements = placements
        self.settings = settings
        self.featureLabels = featureLabels
    }

    /// For layouts made by hand (the critique, the editor): placements are labelled
    /// `placement <n> ("<item name>")`, counting from 1.
    public init(
        plan: FloorPlan,
        resolved: [ResolvedPlacement],
        settings: LayoutValidatorSettings = .default,
        featureLabels: [UUID: String] = [:]
    ) {
        var labelled: [LayoutValidationPlacement] = []
        for (index, entry) in resolved.enumerated() {
            let name = LayoutValidationRules.sanitizedName(entry.item.name)
            let number = index + 1
            let label = "placement \(number) (\"\(name)\")"
            labelled.append(LayoutValidationPlacement(placement: entry.placement, item: entry.item, modelLabel: label))
        }
        self.init(plan: plan, placements: labelled, settings: settings, featureLabels: featureLabels)
    }

    public var placementOrder: [UUID] { placements.map(\.id) }
}

/// Checks a furniture layout against the floor plan: pure Swift, no I/O, deterministic.
///
/// Implementations must never crash or hang on degenerate input (rooms with fewer than
/// three corners, zero-size items, non-finite numbers, missing references): what cannot
/// be checked is skipped or reported, never trapped on. `validate` is synchronous and
/// can take tens of milliseconds for a full apartment, so call it off the main actor.
public protocol LayoutValidating: Sendable {
    func validate(_ input: LayoutValidationInput) -> LayoutValidationReport
}

/// Which sides of an item must be reachable (check c) and, for beds and sofas, free
/// (check e). Sides are in the item's local axes, like `FurnitureItem.front`.
public enum LayoutAccessRequirement: Equatable, Sendable {
    /// Nothing is required (chairs, tables, lamps, …).
    case none
    /// At least one of the sides.
    case anyOf([FurnitureFront])
    /// Every one of the sides.
    case allOf([FurnitureFront])

    public var sides: [FurnitureFront] {
        switch self {
        case .none: []
        case .anyOf(let sides), .allOf(let sides): sides
        }
    }
}

/// The furniture rules the validator applies, kept in one place so the prompt builder
/// can tell the model the same rules the validator enforces.
public enum LayoutValidationRules {
    /// Scan object categories that cannot be moved: they are obstacles for every check.
    /// Other scanned objects (sofa, bed, table, chair, storage, television) are furniture
    /// the user may move or replace, so the validator ignores them.
    public static let fixedObjectCategories: Set<String> = [
        PlanObjectCategory.sink, PlanObjectCategory.toilet, PlanObjectCategory.bathtub,
        PlanObjectCategory.stove, PlanObjectCategory.oven, PlanObjectCategory.dishwasher,
        PlanObjectCategory.refrigerator, PlanObjectCategory.washerDryer,
        PlanObjectCategory.fireplace, PlanObjectCategory.stairs,
    ]

    public static func isFixedObject(_ object: FloorPlan.ExistingObject) -> Bool {
        fixedObjectCategories.contains(object.category)
    }

    /// The plan's fixed objects, in plan order.
    public static func fixedObjects(in plan: FloorPlan) -> [FloorPlan.ExistingObject] {
        plan.objects.filter(isFixedObject)
    }

    /// Categories that may stand on top of another item.
    public static let stackableCategories: Set<FurnitureCategory> = [.television, .lighting]
    /// Categories something from `stackableCategories` may stand on.
    public static let supportingCategories: Set<FurnitureCategory> = [.tvUnit, .storage, .table, .desk, .bookshelf]

    /// `true` when `upper` may stand on `lower` (a television on a TV unit, a lamp on a
    /// desk). Such a pair is not an overlap when the upper footprint lies inside the
    /// lower one; the validator checks that part.
    public static func canStand(_ upper: FurnitureItem, on lower: FurnitureItem) -> Bool {
        stackableCategories.contains(upper.category) && supportingCategories.contains(lower.category)
    }

    /// `true` for rugs, carpets and mats: flat items of no other category (the 3D models
    /// draw the same ones as rugs). Furniture stands on them and doors open over them, so
    /// they only have to stay inside the room and clear of walls.
    public static func isFloorCovering(_ item: FurnitureItem) -> Bool {
        item.category == .other && item.heightMeters <= ParametricKindClassifier.rugMaximumHeight
    }

    /// Tables and desks at least this high (metres) have room for a chair under them.
    public static let minimumTuckHeightMeters: Double = 0.6

    /// `true` when `chair` may be pushed under `table` (a chair under a dining table or a
    /// desk). A chair higher than the table cannot disappear under it completely; the
    /// validator checks that part.
    public static func canTuck(_ chair: FurnitureItem, under table: FurnitureItem) -> Bool {
        chair.category == .chair && (table.category == .table || table.category == .desk)
            && table.heightMeters >= minimumTuckHeightMeters
    }

    /// `false` for items that are pushed aside when walking past (chairs) or walked over
    /// (rugs): they do not block the reachability flood fill and are exempt from the
    /// pairwise gap check.
    public static func blocksWalking(_ item: FurnitureItem) -> Bool {
        item.category != .chair && !isFloorCovering(item)
    }

    /// `true` for the categories whose access side must also stay free (check e).
    public static func needsFreeAccessZone(_ item: FurnitureItem) -> Bool {
        item.category == .bed || item.category == .sofa
    }

    /// The two sides along an item's longer dimension (for a bed: the sides you get in
    /// from). With equal width and depth, the sides next to the front.
    public static func longSides(of item: FurnitureItem) -> [FurnitureFront] {
        if item.widthCm > item.depthCm {
            return [.positiveZ, .negativeZ]
        }
        if item.depthCm > item.widthCm {
            return [.positiveX, .negativeX]
        }
        return [item.front.rotated(byQuarterTurns: 1), item.front.rotated(byQuarterTurns: -1)]
    }

    /// `true` for a bed whose shorter side is at least `doubleBedMinWidthMeters` wide.
    public static func isDoubleBed(_ item: FurnitureItem, settings: LayoutValidatorSettings) -> Bool {
        guard item.category == .bed else { return false }
        let shorterSide = Swift.min(item.widthMeters, item.depthMeters)
        return shorterSide >= settings.doubleBedMinWidthMeters
    }

    /// Which sides of `item` must be reachable.
    ///
    /// - Bed: its long sides, both for a double bed, one for a single bed.
    /// - Sofa, armchair, wardrobe, storage, bookshelf, TV unit, desk, appliance, bathroom
    ///   furniture, crib: the front.
    /// - Chair, table, television, lighting, other: nothing.
    public static func accessRequirement(
        for item: FurnitureItem,
        settings: LayoutValidatorSettings
    ) -> LayoutAccessRequirement {
        switch item.category {
        case .bed:
            let sides = longSides(of: item)
            return isDoubleBed(item, settings: settings) ? .allOf(sides) : .anyOf(sides)
        case .sofa, .armchair, .wardrobe, .storage, .bookshelf, .tvUnit, .desk, .appliance, .bathroom, .crib:
            return .anyOf([item.front])
        case .chair, .table, .television, .lighting, .other:
            return .none
        }
    }

    /// An item blocks `window` when it is taller than this: the height threshold from
    /// the settings, or the window's sill when that is higher (furniture below the sill
    /// never covers the glass).
    public static func windowBlockingHeight(
        for window: FloorPlan.Window,
        settings: LayoutValidatorSettings
    ) -> Double {
        let sill = window.sillHeight.isFinite ? window.sillHeight : 0
        return Swift.max(settings.windowHeightThresholdMeters, sill)
    }

    /// Longest item, room or category name put into a violation text.
    public static let maxNameLength = 60

    /// A name made safe for violation texts and prompts: control characters and line
    /// breaks become spaces, double quotes become single quotes, runs of whitespace
    /// collapse, and the result is cut to `maxNameLength`. Never empty ("item" then).
    public static func sanitizedName(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                scalars.append(" ")
            } else if scalar == "\"" {
                scalars.append("'")
            } else {
                scalars.append(scalar)
            }
        }
        let collapsed = String(scalars).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let capped = String(collapsed.prefix(maxNameLength)).trimmingCharacters(in: .whitespaces)
        return capped.isEmpty ? "item" : capped
    }
}
