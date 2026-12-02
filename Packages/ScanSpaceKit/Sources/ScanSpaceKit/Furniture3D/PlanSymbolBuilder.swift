import Foundation
import simd

/// Builds the top-view `PlanSymbol` of a `ParametricModel`.
///
/// Every usable part is projected to x/z (boxes and rounded boxes become rectangles with
/// the part's yaw, cylinders, cones and ellipsoids become ellipses; a pitched part uses
/// the axis-aligned box of its rotated box). Parts are ordered by their top height, so
/// higher parts are drawn last, and filled with the palette colour of their role. A part
/// completely hidden by a later opaque rectangle is dropped. A few plan-only lines are
/// added by kind: door divisions on wardrobes, sideboards and kitchen cabinets, pillow
/// outlines on beds. Tables show only their top.
public enum PlanSymbolBuilder {
    /// Cabinet doors without door parts are assumed about this wide (metres).
    static let assumedDoorWidthMeters: Double = 0.5
    static let maximumDividerCount = 12
    /// Door divisions reach this far in from the front edge, at most (metres).
    static let dividerLengthMeters: Double = 0.1
    static let dividerDepthShare: Double = 0.3
    /// Pillow outlines sit this far inside the pillow (metres), at most a fifth of its side.
    static let pillowInsetMeters: Double = 0.01
    static let pillowInsetShare: Double = 0.2
    private static let heightScale: Double = 1_000_000
    private static let coverTolerance: Double = 1e-9
    private static let rightAngle: Double = Double.pi / 2

    public static func symbol(for model: ParametricModel) -> PlanSymbol {
        let usable = model.parts.enumerated().filter { $0.element.isUsable }
        let shown = partsShown(of: model, from: usable)
        let ordered = shown.sorted { lhs, rhs in
            let lhsTop = topHeight(of: lhs.element)
            let rhsTop = topHeight(of: rhs.element)
            return lhsTop != rhsTop ? lhsTop < rhsTop : lhs.offset < rhs.offset
        }
        let projected = ordered.map { projection(of: $0.element, palette: model.palette) }
        let visible = withoutCovered(projected)
        let lines = planOnlyLines(for: model, usable: usable.map { $0.element }, shapes: visible)
        return PlanSymbol(
            widthMeters: model.size.x,
            depthMeters: model.size.z,
            shapes: visible + lines.map { PlanSymbolShape.line($0) }
        )
    }

    // MARK: Parts

    private static func component(of part: ParametricPart) -> ParametricComponent? {
        let base = part.name.split(separator: ".", maxSplits: 1).first.map(String.init) ?? part.name
        return ParametricComponent(rawValue: base)
    }

    private static func isTable(_ kind: ParametricFurnitureKind) -> Bool {
        switch kind {
        case .diningTable, .desk, .coffeeTable, .sideTable: true
        default: false
        }
    }

    /// A table shows its top only (when it has one); everything else shows every part.
    private static func partsShown(
        of model: ParametricModel,
        from parts: [(offset: Int, element: ParametricPart)]
    ) -> [(offset: Int, element: ParametricPart)] {
        guard isTable(model.kind) else { return parts }
        let tops = parts.filter { component(of: $0.element) == .top }
        return tops.isEmpty ? parts : tops
    }

    private static func topHeight(of part: ParametricPart) -> Double {
        let top: Double = part.center.y + part.axisAlignedHalfExtents.y
        return (top * heightScale).rounded()
    }

    // MARK: Projection

    private static func projection(of part: ParametricPart, palette: ParametricPalette) -> PlanSymbolShape {
        let fill = PlanSymbolFill(role: part.role, color: palette.color(for: part.role))
        let center = SIMD2<Double>(part.center.x, part.center.z)
        let isPitched = abs(part.pitchRadians) > coverTolerance
        let half = part.axisAlignedHalfExtents
        let width: Double = isPitched ? 2 * half.x : part.size.x
        let depth: Double = isPitched ? 2 * half.z : part.size.z
        let yaw: Double = isPitched ? 0 : part.yawRadians
        switch part.primitive {
        case .box:
            return .rectangle(PlanSymbolRectangle(
                name: part.name, center: center, width: width, depth: depth, yawRadians: yaw, fill: fill
            ))
        case .roundedBox(let cornerRadius):
            let limit: Double = Swift.min(width, depth) / 2
            let radius: Double = cornerRadius.isFinite ? Swift.min(Swift.max(cornerRadius, 0), limit) : 0
            return .rectangle(PlanSymbolRectangle(
                name: part.name, center: center, width: width, depth: depth, yawRadians: yaw,
                cornerRadius: radius, fill: fill
            ))
        case .cylinder, .cone, .ellipsoid:
            return .ellipse(PlanSymbolEllipse(
                name: part.name, center: center, width: width, depth: depth, yawRadians: yaw, fill: fill
            ))
        }
    }

    // MARK: Hidden parts

    /// Drops a shape that a later, opaque, axis-aligned rectangle covers completely.
    private static func withoutCovered(_ shapes: [PlanSymbolShape]) -> [PlanSymbolShape] {
        var kept: [PlanSymbolShape] = []
        for (index, shape) in shapes.enumerated() {
            let later = shapes[(index + 1)...]
            let isHidden = later.contains { covers($0, shape) }
            if !isHidden { kept.append(shape) }
        }
        return kept
    }

    private static func covers(_ top: PlanSymbolShape, _ bottom: PlanSymbolShape) -> Bool {
        guard case .rectangle(let rectangle) = top, let fill = rectangle.fill, isOpaque(fill.role),
              isAxisAligned(rectangle.yawRadians)
        else { return false }
        let upper = top.extent
        let lower = bottom.extent
        let t = coverTolerance
        return upper.min.x <= lower.min.x + t && upper.min.y <= lower.min.y + t
            && upper.max.x >= lower.max.x - t && upper.max.y >= lower.max.y - t
    }

    private static func isOpaque(_ role: ParametricMaterialRole) -> Bool {
        role.surface.opacity >= 1
    }

    private static func isAxisAligned(_ yaw: Double) -> Bool {
        let turns: Double = yaw / rightAngle
        return abs(turns - turns.rounded()) < coverTolerance
    }

    // MARK: Plan-only lines

    private static func planOnlyLines(
        for model: ParametricModel,
        usable: [ParametricPart],
        shapes: [PlanSymbolShape]
    ) -> [PlanSymbolLine] {
        switch model.kind {
        case .wardrobe, .sideboard, .kitchenCabinet:
            return doorDividers(for: model, parts: usable)
        case .bed:
            return pillowOutlines(in: shapes)
        default:
            return []
        }
    }

    /// Short lines from the front edge inward at every division between two doors.
    private static func doorDividers(for model: ParametricModel, parts: [ParametricPart]) -> [PlanSymbolLine] {
        let doors = parts.filter { component(of: $0) == .door }
        let halfWidth: Double = model.size.x / 2
        let halfDepth: Double = model.size.z / 2
        guard !doors.isEmpty else { return assumedDividers(halfWidth: halfWidth, halfDepth: halfDepth) }
        let count: Double = Double(doors.count)
        let meanX: Double = doors.reduce(0) { $0 + $1.center.x } / count
        let meanZ: Double = doors.reduce(0) { $0 + $1.center.z } / count
        // The doors sit on the front side; they are spread along the other axis.
        let frontIsAlongZ = abs(meanZ) >= abs(meanX)
        let frontSign: Double = (frontIsAlongZ ? meanZ : meanX) < 0 ? -1 : 1
        let sorted = doors.sorted { lhs, rhs in
            frontIsAlongZ ? lhs.center.x < rhs.center.x : lhs.center.z < rhs.center.z
        }
        var positions: [Double] = []
        for (left, right) in zip(sorted, sorted.dropFirst()) {
            let leftHalf = left.axisAlignedHalfExtents
            let rightHalf = right.axisAlignedHalfExtents
            if frontIsAlongZ {
                positions.append((left.center.x + leftHalf.x + right.center.x - rightHalf.x) / 2)
            } else {
                positions.append((left.center.z + leftHalf.z + right.center.z - rightHalf.z) / 2)
            }
        }
        return dividerLines(at: positions, frontIsAlongZ: frontIsAlongZ, frontSign: frontSign,
                            halfWidth: halfWidth, halfDepth: halfDepth)
    }

    /// One door per `assumedDoorWidthMeters` along the longer side, on the +Z side (or
    /// +X when the item is deeper than wide).
    private static func assumedDividers(halfWidth: Double, halfDepth: Double) -> [PlanSymbolLine] {
        let frontIsAlongZ = halfWidth >= halfDepth
        let length: Double = 2 * (frontIsAlongZ ? halfWidth : halfDepth)
        let doorCount = Swift.min(Swift.max(Int((length / assumedDoorWidthMeters).rounded()), 1), maximumDividerCount)
        guard doorCount >= 2 else { return [] }
        let start: Double = -length / 2
        let step: Double = length / Double(doorCount)
        let positions = (1..<doorCount).map { start + step * Double($0) }
        return dividerLines(at: positions, frontIsAlongZ: frontIsAlongZ, frontSign: 1,
                            halfWidth: halfWidth, halfDepth: halfDepth)
    }

    private static func dividerLines(
        at positions: [Double],
        frontIsAlongZ: Bool,
        frontSign: Double,
        halfWidth: Double,
        halfDepth: Double
    ) -> [PlanSymbolLine] {
        let frontHalf: Double = frontIsAlongZ ? halfDepth : halfWidth
        let reach: Double = Swift.min(dividerLengthMeters, 2 * frontHalf * dividerDepthShare)
        let across: Double = frontIsAlongZ ? halfWidth : halfDepth
        let outer: Double = frontSign * frontHalf
        let inner: Double = frontSign * (frontHalf - reach)
        return positions.enumerated().map { index, raw in
            let position: Double = Swift.min(Swift.max(raw, -across), across)
            let start = frontIsAlongZ ? SIMD2<Double>(position, outer) : SIMD2<Double>(outer, position)
            let end = frontIsAlongZ ? SIMD2<Double>(position, inner) : SIMD2<Double>(inner, position)
            return PlanSymbolLine(name: "doorDivision.\(index + 1)", start: start, end: end)
        }
    }

    /// A thin outline inside every pillow (four lines each).
    private static func pillowOutlines(in shapes: [PlanSymbolShape]) -> [PlanSymbolLine] {
        var lines: [PlanSymbolLine] = []
        for shape in shapes {
            guard case .rectangle(let pillow) = shape, pillow.name.hasPrefix(ParametricComponent.pillow.rawValue)
            else { continue }
            let shortest: Double = Swift.min(pillow.width, pillow.depth)
            let inset: Double = Swift.min(pillowInsetMeters, shortest * pillowInsetShare)
            var outline = pillow
            outline.width = pillow.width - 2 * inset
            outline.depth = pillow.depth - 2 * inset
            let corners = outline.corners
            for index in corners.indices {
                let next = corners[(index + 1) % corners.count]
                lines.append(PlanSymbolLine(name: "\(pillow.name).outline.\(index + 1)", start: corners[index], end: next))
            }
        }
        return lines
    }
}
