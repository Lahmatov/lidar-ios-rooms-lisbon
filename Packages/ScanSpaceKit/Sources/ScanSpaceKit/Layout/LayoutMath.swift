import Foundation

/// How rotating an item snaps (the editor's snap toggle).
public enum RotationSnap: String, CaseIterable, Identifiable, Sendable {
    /// No snapping.
    case off
    /// Multiples of 15°.
    case fine
    /// Multiples of 90°.
    case rightAngle

    public var id: String { rawValue }

    /// The snap step in degrees; `nil` for `.off`.
    public var stepDegrees: Double? {
        switch self {
        case .off: nil
        case .fine: 15
        case .rightAngle: 90
        }
    }

    public var title: String {
        switch self {
        case .off: "Free"
        case .fine: "15°"
        case .rightAngle: "90°"
        }
    }
}

/// A placement together with the catalog item it refers to: everything layout maths,
/// drawing and pricing need.
public struct ResolvedPlacement: Identifiable, Equatable, Sendable {
    public var placement: FurniturePlacement
    public var item: FurnitureItem

    public init(placement: FurniturePlacement, item: FurnitureItem) {
        self.placement = placement
        self.item = item
    }

    public var id: UUID { placement.id }

    /// The four corners of the item's box in the plan (see `LayoutMath.footprint`).
    public var footprint: [PlanPoint] {
        LayoutMath.footprint(of: placement, item: item)
    }
}

/// Pure geometry of manual furniture layout, in plan metres (see `FloorPlan` for the
/// axis and rotation conventions). Only an item's dimensions are used, never its mesh.
public enum LayoutMath {
    // MARK: Angles

    /// `degrees` wrapped into `0..<360`; 0 for a non-finite value.
    public static func normalizedDegrees(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        let fullTurn: Double = 360
        let remainder = degrees.truncatingRemainder(dividingBy: fullTurn)
        let wrapped = remainder < 0 ? remainder + fullTurn : remainder
        // A tiny negative remainder can round up to exactly 360.
        return wrapped >= fullTurn ? 0 : wrapped
    }

    /// `degrees` rounded to the nearest step of `snap` and wrapped into `0..<360`. The steps
    /// count from `base`: the rotation of an item parallel to the plan's main walls.
    public static func snappedDegrees(_ degrees: Double, snap: RotationSnap, base: Double = 0) -> Double {
        guard degrees.isFinite, base.isFinite else { return 0 }
        guard let step = snap.stepDegrees else { return normalizedDegrees(degrees) }
        let steps = ((degrees - base) / step).rounded()
        return normalizedDegrees(base + steps * step)
    }

    // MARK: Footprints

    /// The four corners of an upright box in the plan, in the order
    /// (−w, −d), (+w, −d), (+w, +d), (−w, +d) of its local half extents: the same order
    /// as `FloorPlan.ExistingObject.footprint`.
    public static func footprint(
        center: PlanPoint,
        widthMeters: Double,
        depthMeters: Double,
        rotationDegrees: Double
    ) -> [PlanPoint] {
        let radians = rotationDegrees * .pi / 180
        let widthAxis = PlanGeometry.widthAxis(rotationRadians: radians)
        let depthAxis = PlanGeometry.depthAxis(rotationRadians: radians)
        let halfWidth = widthAxis * (widthMeters / 2)
        let halfDepth = depthAxis * (depthMeters / 2)
        return [
            center - halfWidth - halfDepth,
            center + halfWidth - halfDepth,
            center + halfWidth + halfDepth,
            center - halfWidth + halfDepth,
        ]
    }

    public static func footprint(of placement: FurniturePlacement, item: FurnitureItem) -> [PlanPoint] {
        footprint(
            center: placement.position,
            widthMeters: item.widthMeters,
            depthMeters: item.depthMeters,
            rotationDegrees: placement.rotationDegrees
        )
    }

    /// Unit vector in the plan pointing out of the item's front side.
    public static func frontDirection(of front: FurnitureFront, rotationDegrees: Double) -> PlanPoint {
        let radians = rotationDegrees * .pi / 180
        let widthPart = PlanGeometry.widthAxis(rotationRadians: radians) * front.localX
        let depthPart = PlanGeometry.depthAxis(rotationRadians: radians) * front.localZ
        return widthPart + depthPart
    }

    /// The edge of `footprint` (four corners in `footprint(center:…)` order) on the
    /// item's front side; `nil` when `footprint` does not have four corners.
    public static func frontEdge(
        of footprint: [PlanPoint],
        front: FurnitureFront
    ) -> (start: PlanPoint, end: PlanPoint)? {
        guard footprint.count == 4 else { return nil }
        switch front {
        case .negativeZ: return (footprint[0], footprint[1])
        case .positiveX: return (footprint[1], footprint[2])
        case .positiveZ: return (footprint[3], footprint[2])
        case .negativeX: return (footprint[0], footprint[3])
        }
    }

    // MARK: Hit testing

    /// `true` when `point` is inside the placement's box, grown by `tolerance` metres on
    /// every side. `false` for non-finite input.
    public static func contains(
        _ point: PlanPoint,
        placement: FurniturePlacement,
        item: FurnitureItem,
        tolerance: Double = 0
    ) -> Bool {
        let values = [
            point.x, point.z, placement.position.x, placement.position.z,
            placement.rotationDegrees, item.widthMeters, item.depthMeters, tolerance,
        ]
        guard values.allSatisfy(\.isFinite) else { return false }
        let radians = placement.rotationRadians
        let offset = point - placement.position
        let alongWidth = PlanGeometry.dot(offset, PlanGeometry.widthAxis(rotationRadians: radians))
        let alongDepth = PlanGeometry.dot(offset, PlanGeometry.depthAxis(rotationRadians: radians))
        let halfWidth = item.widthMeters / 2 + tolerance
        let halfDepth = item.depthMeters / 2 + tolerance
        return abs(alongWidth) <= halfWidth && abs(alongDepth) <= halfDepth
    }

    /// The id of the topmost placement (the last in the array) under `point`.
    public static func hitTest(
        _ point: PlanPoint,
        in placements: [ResolvedPlacement],
        tolerance: Double = 0
    ) -> UUID? {
        for resolved in placements.reversed()
        where contains(point, placement: resolved.placement, item: resolved.item, tolerance: tolerance) {
            return resolved.id
        }
        return nil
    }

    // MARK: Moving

    /// `position` moved by a drag of `translation` view points, using the plan-to-view
    /// mapping the 2D plan was drawn with. Unchanged for an unusable transform.
    public static func moved(
        _ position: PlanPoint,
        byViewTranslation translation: CGSize,
        transform: PlanLayout.ViewTransform
    ) -> PlanPoint {
        let scale = transform.scale
        let deltaX = Double(translation.width)
        let deltaZ = Double(translation.height)
        guard scale.isFinite, scale > 0, deltaX.isFinite, deltaZ.isFinite else { return position }
        return PlanPoint(x: position.x + deltaX / scale, z: position.z + deltaZ / scale)
    }

    /// `position` kept inside `bounds` grown by `margin` metres, so an item cannot be
    /// dragged out of reach.
    public static func clamped(_ position: PlanPoint, to bounds: PlanBounds, margin: Double = 0) -> PlanPoint {
        let lowerX = bounds.minX - margin
        let upperX = bounds.maxX + margin
        let lowerZ = bounds.minZ - margin
        let upperZ = bounds.maxZ + margin
        guard lowerX <= upperX, lowerZ <= upperZ else { return position }
        return PlanPoint(
            x: Swift.min(Swift.max(position.x, lowerX), upperX),
            z: Swift.min(Swift.max(position.z, lowerZ), upperZ)
        )
    }

    // MARK: Plan lookups

    /// The first room whose outline contains `point`.
    public static func roomID(containing point: PlanPoint, in plan: FloorPlan) -> UUID? {
        plan.rooms.first { PlanGeometry.contains(point, in: $0.polygon) }?.id
    }

    /// Where a newly added item appears: the middle of the given room (or of the first
    /// room), else the centre of the whole plan, else the origin. In a room, moved aside
    /// when another item (`occupied`) already stands at the same place.
    public static func defaultPosition(
        in plan: FloorPlan,
        roomID: UUID? = nil,
        avoiding occupied: [PlanPoint] = []
    ) -> PlanPoint {
        let room = roomID.flatMap { plan.room(id: $0) } ?? plan.rooms.first
        if let room, let middle = interiorPoint(of: room.polygon) {
            return freePosition(near: middle, in: room.polygon, avoiding: occupied)
        }
        if let bounds = plan.bounds, bounds.center.x.isFinite, bounds.center.z.isFinite {
            return bounds.center
        }
        return .zero
    }

    /// Grid lines per axis when looking for the middle of a concave room.
    private static let interiorGridCount = 24
    /// Two items closer than this (metres) would hide each other.
    private static let samePlaceMeters: Double = 0.15
    /// How far apart (metres) items added at the same place are put.
    private static let placeAsideMeters: Double = 0.3
    private static let placeAsideRings = 8

    /// The centroid of the outline when it lies inside; otherwise (an L-shaped hall) the
    /// inner point of a coarse grid farthest from the walls. `nil` for an unusable outline.
    static func interiorPoint(of polygon: [PlanPoint]) -> PlanPoint? {
        guard let centroid = PlanGeometry.centroid(of: polygon), ValidatorGeometry.isFinite(centroid) else { return nil }
        guard !PlanGeometry.contains(centroid, in: polygon), let bounds = ValidatorGeometry.bounds(of: polygon) else {
            return centroid
        }
        var best = centroid
        var bestDistance: Double = 0
        for row in 0..<interiorGridCount {
            for column in 0..<interiorGridCount {
                let fractionX: Double = (Double(column) + 0.5) / Double(interiorGridCount)
                let fractionZ: Double = (Double(row) + 0.5) / Double(interiorGridCount)
                let point = PlanPoint(
                    x: bounds.minX + (bounds.maxX - bounds.minX) * fractionX,
                    z: bounds.minZ + (bounds.maxZ - bounds.minZ) * fractionZ
                )
                guard PlanGeometry.contains(point, in: polygon) else { continue }
                let distance = ValidatorGeometry.distance(from: point, toBoundaryOf: polygon)
                if distance.isFinite, distance > bestDistance {
                    best = point
                    bestDistance = distance
                }
            }
        }
        return best
    }

    /// `middle`, or the nearest free place around it that is inside the outline; `middle`
    /// when there is none.
    private static func freePosition(
        near middle: PlanPoint,
        in polygon: [PlanPoint],
        avoiding occupied: [PlanPoint]
    ) -> PlanPoint {
        func isFree(_ point: PlanPoint) -> Bool {
            !occupied.contains { PlanGeometry.distance($0, point) < samePlaceMeters }
        }
        if isFree(middle) { return middle }
        let directions: [(Double, Double)] = [(1, 0), (0, 1), (-1, 0), (0, -1), (1, 1), (-1, 1), (-1, -1), (1, -1)]
        for ring in 1...placeAsideRings {
            let step: Double = Double(ring) * placeAsideMeters
            for direction in directions {
                let point = PlanPoint(x: middle.x + direction.0 * step, z: middle.z + direction.1 * step)
                if isFree(point), PlanGeometry.contains(point, in: polygon) { return point }
            }
        }
        return middle
    }

    // MARK: Resolving

    /// A layout's placements split into those whose item is in the catalog and those
    /// whose item is gone.
    public struct Resolution: Equatable, Sendable {
        /// In the layout's order (last on top).
        public var placements: [ResolvedPlacement]
        /// Placements whose `itemID` is not in the catalog.
        public var missing: [FurniturePlacement]

        public init(placements: [ResolvedPlacement] = [], missing: [FurniturePlacement] = []) {
            self.placements = placements
            self.missing = missing
        }
    }

    public static func resolve(_ layout: FurnitureLayout, catalog: FurnitureCatalog) -> Resolution {
        var resolution = Resolution()
        for placement in layout.placements {
            if let item = catalog.item(id: placement.itemID) {
                resolution.placements.append(ResolvedPlacement(placement: placement, item: item))
            } else {
                resolution.missing.append(placement)
            }
        }
        return resolution
    }
}

// MARK: - 2D overlay

/// A placed item ready to draw on the 2D plan, in **view points** (the space of
/// `PlanLayout`).
public struct PlacementShape: Identifiable, Equatable, Sendable {
    /// The placement's id.
    public var id: UUID
    public var itemID: UUID
    /// The item's name.
    public var label: String
    public var color: FurnitureColor
    /// The footprint's four corners.
    public var corners: [CGPoint]
    public var center: CGPoint
    /// The footprint edge on the item's front side, drawn as a thicker line.
    public var frontStart: CGPoint
    public var frontEnd: CGPoint
    /// Rotation for the label along the item's longer side, kept upright
    /// (radians, view space, within −π/2…π/2).
    public var labelAngle: Double
    /// The longer side in points: the room the label has along `labelAngle`.
    public var labelLength: Double
    /// The shorter side in points.
    public var labelThickness: Double
    public var isSelected: Bool
    /// What the item's top-view symbol is built from (Phase 6); `nil` draws the plain
    /// rectangle. Also the cache key for the symbol.
    public var parametric: ParametricModelRequest?
    /// `FurniturePlacement.isLocked`: the plan shows a lock badge.
    public var isLocked: Bool

    public init(
        id: UUID,
        itemID: UUID,
        label: String,
        color: FurnitureColor,
        corners: [CGPoint],
        center: CGPoint,
        frontStart: CGPoint,
        frontEnd: CGPoint,
        labelAngle: Double,
        labelLength: Double,
        labelThickness: Double,
        isSelected: Bool,
        parametric: ParametricModelRequest? = nil,
        isLocked: Bool = false
    ) {
        self.id = id
        self.itemID = itemID
        self.label = label
        self.color = color
        self.corners = corners
        self.center = center
        self.frontStart = frontStart
        self.frontEnd = frontEnd
        self.labelAngle = labelAngle
        self.labelLength = labelLength
        self.labelThickness = labelThickness
        self.isSelected = isSelected
        self.parametric = parametric
        self.isLocked = isLocked
    }
}

/// Turns resolved placements into shapes for the 2D plan, with the same plan-to-view
/// mapping as the floor plan underneath (`PlanLayout.transform`).
public enum LayoutPlanOverlay {
    /// One shape per usable placement, in drawing order (last on top). Placements with
    /// non-finite or non-positive geometry are left out.
    public static func shapes(
        for placements: [ResolvedPlacement],
        transform: PlanLayout.ViewTransform,
        selectedID: UUID? = nil
    ) -> [PlacementShape] {
        placements.compactMap { shape(for: $0, transform: transform, selectedID: selectedID) }
    }

    static func shape(
        for resolved: ResolvedPlacement,
        transform: PlanLayout.ViewTransform,
        selectedID: UUID?
    ) -> PlacementShape? {
        let placement = resolved.placement
        let item = resolved.item
        let width = item.widthMeters
        let depth = item.depthMeters
        let values = [placement.position.x, placement.position.z, placement.rotationDegrees, width, depth]
        guard values.allSatisfy(\.isFinite), width > 0, depth > 0 else { return nil }

        let footprint = resolved.footprint
        guard let frontEdge = LayoutMath.frontEdge(of: footprint, front: item.front) else { return nil }

        let radians = placement.rotationRadians
        let alongWidth = width >= depth
        let axis = alongWidth
            ? PlanGeometry.widthAxis(rotationRadians: radians)
            : PlanGeometry.depthAxis(rotationRadians: radians)
        let longer = Swift.max(width, depth)
        let shorter = Swift.min(width, depth)

        return PlacementShape(
            id: placement.id,
            itemID: item.id,
            label: item.name,
            color: item.color,
            corners: footprint.map(transform.viewPoint),
            center: transform.viewPoint(placement.position),
            frontStart: transform.viewPoint(frontEdge.start),
            frontEnd: transform.viewPoint(frontEdge.end),
            labelAngle: PlanLayout.uprightAngle(atan2(axis.z, axis.x)),
            labelLength: transform.length(longer),
            labelThickness: transform.length(shorter),
            isSelected: placement.id == selectedID,
            parametric: ParametricModelRequest(item: item),
            isLocked: placement.isLocked
        )
    }
}

// MARK: - 3D solids

/// A placed item for the 3D view: metres, +Y up, floor at `y == 0`, like `PlanSolid`.
///
/// Rendering rule: when `modelPath` is set (and the file can be loaded), show that
/// model at `(center.x, baseElevation, center.z)`, turned by `rotationRadians` about +Y and scaled
/// so its bounding box is exactly `size`; otherwise, when `parametric` is set, show the
/// procedural model built from it (`ParametricModelBuilding`); otherwise show a box of
/// `size` in `color`.
public struct PlacedFurnitureSolid: Identifiable, Equatable, Sendable {
    /// The placement's id.
    public var id: UUID
    public var itemID: UUID
    /// Centre of the box (`y` is half the height above `baseElevation`).
    public var center: SIMD3<Double>
    /// Local X width, Y height, local Z depth.
    public var size: SIMD3<Double>
    /// Height of the box's bottom above the floor: 0, or the top of the item it stands on.
    public var baseElevation: Double { center.y - size.y / 2 }
    /// Right-handed about +Y; assign it to SceneKit's `eulerAngles.y`.
    public var rotationRadians: Double
    public var color: FurnitureColor
    /// `FurnitureItem.modelPath`, relative to the catalog folder
    /// (`CatalogLayout.resolve(relativePath:inCatalog:)`).
    public var modelPath: String?
    /// What the item's procedural model is built from (Phase 6), used when there is no
    /// loadable `modelPath`; also the cache key for the built geometry. `nil` shows the
    /// plain box in `color` (e.g. a placement highlighted as a problem).
    public var parametric: ParametricModelRequest?

    public init(
        id: UUID,
        itemID: UUID,
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        rotationRadians: Double,
        color: FurnitureColor,
        modelPath: String?,
        parametric: ParametricModelRequest? = nil
    ) {
        self.id = id
        self.itemID = itemID
        self.center = center
        self.size = size
        self.rotationRadians = rotationRadians
        self.color = color
        self.modelPath = modelPath
        self.parametric = parametric
    }
}

public enum LayoutSolidBuilder {
    /// One solid per usable placement. Placements with non-finite or non-positive
    /// geometry are left out. A television or lamp that stands on another item (the
    /// validator's rule) is raised to that item's top.
    public static func solids(for placements: [ResolvedPlacement]) -> [PlacedFurnitureSolid] {
        placements.compactMap { resolved -> PlacedFurnitureSolid? in
            let placement = resolved.placement
            let item = resolved.item
            let width = item.widthMeters
            let depth = item.depthMeters
            let height = item.heightMeters
            let values = [
                placement.position.x, placement.position.z, placement.rotationDegrees, width, depth, height,
            ]
            guard values.allSatisfy(\.isFinite), width > 0, depth > 0, height > 0 else { return nil }
            let centerHeight: Double = baseElevation(of: resolved, among: placements) + height / 2
            return PlacedFurnitureSolid(
                id: placement.id,
                itemID: item.id,
                center: SIMD3<Double>(placement.position.x, centerHeight, placement.position.z),
                size: SIMD3<Double>(width, height, depth),
                rotationRadians: placement.rotationRadians,
                color: item.color,
                modelPath: item.modelPath,
                parametric: ParametricModelRequest(item: item)
            )
        }
    }

    /// The top of the highest item `resolved` stands on; 0 on the floor.
    static func baseElevation(of resolved: ResolvedPlacement, among placements: [ResolvedPlacement]) -> Double {
        guard LayoutValidationRules.stackableCategories.contains(resolved.item.category) else { return 0 }
        let upper = shape(of: resolved)
        var elevation: Double = 0
        for other in placements where other.id != resolved.id {
            let height = other.item.heightMeters
            guard height.isFinite, height > elevation,
                  ValidatorCollisionChecks.stands(upper, on: shape(of: other))
            else { continue }
            elevation = height
        }
        return elevation
    }

    private static func shape(of resolved: ResolvedPlacement) -> ValidatorCollisionChecks.Shape {
        let footprint = resolved.footprint
        let tolerance = LayoutValidatorSettings.default.toleranceMeters
        return ValidatorCollisionChecks.Shape(
            item: resolved.item,
            footprint: footprint,
            insetFootprint: ValidatorGeometry.insetRectangle(footprint, by: tolerance)
        )
    }
}

// MARK: - Prices

/// The summed price of a layout's items in one currency.
public struct LayoutPriceTotal: Identifiable, Equatable, Sendable {
    /// ISO 4217 code.
    public var currencyCode: String
    public var amount: Decimal
    /// How many placed items the amount covers.
    public var itemCount: Int

    public init(currencyCode: String, amount: Decimal, itemCount: Int) {
        self.currencyCode = currencyCode
        self.amount = amount
        self.itemCount = itemCount
    }

    public var id: String { currencyCode }

    /// e.g. "€1,234.00" for the locale.
    public func formatted(locale: Locale = .current) -> String {
        amount.formatted(.currency(code: currencyCode).locale(locale))
    }
}

/// Price of the items of one source in a layout (the IKEA items by default).
public struct LayoutPriceSummary: Equatable, Sendable {
    /// One total per currency, sorted by currency code. Prices are never converted.
    public var totals: [LayoutPriceTotal]
    /// Placed items of the source that have no price.
    public var unpricedCount: Int

    public init(totals: [LayoutPriceTotal] = [], unpricedCount: Int = 0) {
        self.totals = totals
        self.unpricedCount = unpricedCount
    }

    /// `true` when the layout holds no item of the source at all.
    public var isEmpty: Bool { totals.isEmpty && unpricedCount == 0 }
}

public enum LayoutPricing {
    /// Sums the prices of every placed item whose source is `source`; an item placed
    /// twice counts twice.
    public static func summary(
        for placements: [ResolvedPlacement],
        source: FurnitureSource = .ikea
    ) -> LayoutPriceSummary {
        var amounts: [String: Decimal] = [:]
        var counts: [String: Int] = [:]
        var unpriced = 0
        for resolved in placements where resolved.item.source == source {
            guard let price = resolved.item.price else {
                unpriced += 1
                continue
            }
            amounts[price.currencyCode, default: Decimal(0)] += price.amount
            counts[price.currencyCode, default: 0] += 1
        }
        let totals = amounts.keys.sorted().map { code in
            LayoutPriceTotal(
                currencyCode: code,
                amount: amounts[code] ?? Decimal(0),
                itemCount: counts[code] ?? 0
            )
        }
        return LayoutPriceSummary(totals: totals, unpricedCount: unpriced)
    }
}
