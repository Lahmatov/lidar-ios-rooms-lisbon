import Foundation
import simd

// The top-view drawing of a piece of furniture (Phase 6), in item-local plan coordinates:
// metres, x along the item's width, z along its depth, origin at the footprint centre. It is
// pure data (Foundation + simd); `App/` draws it inside the item's exact footprint, so the
// 2D plan and the 3D model describe the same piece. See `PlanSymbolBuilder`.
//
// Angles follow `ParametricPart.yawRadians`: a shape turned by `yawRadians` has its own
// width axis along `(cos yaw, -sin yaw)` in (x, z).

/// The colour a shape is filled with and the material role it came from.
public struct PlanSymbolFill: Hashable, Sendable {
    public var role: ParametricMaterialRole
    public var color: FurnitureColor

    public init(role: ParametricMaterialRole, color: FurnitureColor) {
        self.role = role
        self.color = color
    }
}

/// A filled (and outlined) rectangle, optionally with rounded corners.
public struct PlanSymbolRectangle: Hashable, Sendable {
    /// The part the shape came from (`seatCushion.2`), or a plan-only name. For tests.
    public var name: String
    public var center: SIMD2<Double>
    /// Along the shape's own x axis (before `yawRadians`).
    public var width: Double
    /// Along the shape's own z axis.
    public var depth: Double
    public var yawRadians: Double
    public var cornerRadius: Double
    public var fill: PlanSymbolFill?

    public init(
        name: String,
        center: SIMD2<Double>,
        width: Double,
        depth: Double,
        yawRadians: Double = 0,
        cornerRadius: Double = 0,
        fill: PlanSymbolFill? = nil
    ) {
        self.name = name
        self.center = center
        self.width = width
        self.depth = depth
        self.yawRadians = yawRadians
        self.cornerRadius = cornerRadius
        self.fill = fill
    }

    /// The four corners in item-local coordinates, in the order (-w, -d), (+w, -d),
    /// (+w, +d), (-w, +d) of the shape's own axes.
    public var corners: [SIMD2<Double>] {
        let halfWidth: Double = width / 2
        let halfDepth: Double = depth / 2
        let cosine: Double = cos(yawRadians)
        let sine: Double = sin(yawRadians)
        let locals: [SIMD2<Double>] = [
            SIMD2<Double>(-halfWidth, -halfDepth), SIMD2<Double>(halfWidth, -halfDepth),
            SIMD2<Double>(halfWidth, halfDepth), SIMD2<Double>(-halfWidth, halfDepth),
        ]
        return locals.map { local in
            let turnedX: Double = local.x * cosine + local.y * sine
            let turnedZ: Double = local.y * cosine - local.x * sine
            return SIMD2<Double>(center.x + turnedX, center.y + turnedZ)
        }
    }
}

/// A filled (and outlined) ellipse inscribed in a width x depth box.
public struct PlanSymbolEllipse: Hashable, Sendable {
    public var name: String
    public var center: SIMD2<Double>
    public var width: Double
    public var depth: Double
    public var yawRadians: Double
    public var fill: PlanSymbolFill?

    public init(
        name: String,
        center: SIMD2<Double>,
        width: Double,
        depth: Double,
        yawRadians: Double = 0,
        fill: PlanSymbolFill? = nil
    ) {
        self.name = name
        self.center = center
        self.width = width
        self.depth = depth
        self.yawRadians = yawRadians
        self.fill = fill
    }
}

/// A stroke-only line (door divisions, pillow outlines).
public struct PlanSymbolLine: Hashable, Sendable {
    public var name: String
    public var start: SIMD2<Double>
    public var end: SIMD2<Double>

    public init(name: String, start: SIMD2<Double>, end: SIMD2<Double>) {
        self.name = name
        self.start = start
        self.end = end
    }
}

public enum PlanSymbolShape: Hashable, Sendable {
    case rectangle(PlanSymbolRectangle)
    case ellipse(PlanSymbolEllipse)
    case line(PlanSymbolLine)

    public var name: String {
        switch self {
        case .rectangle(let shape): shape.name
        case .ellipse(let shape): shape.name
        case .line(let shape): shape.name
        }
    }

    /// The axis-aligned box around the shape, in item-local coordinates.
    public var extent: (min: SIMD2<Double>, max: SIMD2<Double>) {
        switch self {
        case .rectangle(let rectangle):
            return Self.bounds(of: rectangle.corners)
        case .ellipse(let ellipse):
            let halfWidth: Double = ellipse.width / 2
            let halfDepth: Double = ellipse.depth / 2
            let cosine: Double = cos(ellipse.yawRadians)
            let sine: Double = sin(ellipse.yawRadians)
            let halfX: Double = ((halfWidth * cosine) * (halfWidth * cosine) + (halfDepth * sine) * (halfDepth * sine)).squareRoot()
            let halfZ: Double = ((halfWidth * sine) * (halfWidth * sine) + (halfDepth * cosine) * (halfDepth * cosine)).squareRoot()
            let half = SIMD2<Double>(halfX, halfZ)
            return (ellipse.center - half, ellipse.center + half)
        case .line(let line):
            return Self.bounds(of: [line.start, line.end])
        }
    }

    private static func bounds(of points: [SIMD2<Double>]) -> (min: SIMD2<Double>, max: SIMD2<Double>) {
        guard let first = points.first else { return (.zero, .zero) }
        var lower = first
        var upper = first
        for point in points.dropFirst() {
            lower = pointwiseMin(lower, point)
            upper = pointwiseMax(upper, point)
        }
        return (lower, upper)
    }
}

/// The top view of one item: its footprint and the shapes to draw in it, first to last
/// (later shapes are drawn on top).
public struct PlanSymbol: Hashable, Sendable {
    /// Footprint size in metres (the item's width and depth).
    public var widthMeters: Double
    public var depthMeters: Double
    public var shapes: [PlanSymbolShape]

    public init(widthMeters: Double, depthMeters: Double, shapes: [PlanSymbolShape]) {
        self.widthMeters = widthMeters
        self.depthMeters = depthMeters
        self.shapes = shapes
    }

    /// `true` when every shape lies within the footprint (`tolerance` metres of slack).
    public func isContained(tolerance: Double = 1e-6) -> Bool {
        let halfWidth: Double = widthMeters / 2 + tolerance
        let halfDepth: Double = depthMeters / 2 + tolerance
        return shapes.allSatisfy { shape in
            let box = shape.extent
            return box.min.x >= -halfWidth && box.max.x <= halfWidth
                && box.min.y >= -halfDepth && box.max.y <= halfDepth
        }
    }
}
