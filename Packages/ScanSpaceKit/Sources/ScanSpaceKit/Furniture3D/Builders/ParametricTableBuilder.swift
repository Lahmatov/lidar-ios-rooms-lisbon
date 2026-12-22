import Foundation
import simd

/// Dining tables, desks, coffee tables and side tables. The top is flush with the item's
/// height; its thickness stays well under 15 % of the height.
enum ParametricTableBuilder {
    /// Desks at least this wide (metres) stand on four legs, narrower ones on side panels.
    static let leggedDeskWidth: Double = 1.4
    /// Low tables at least this tall (metres) get a shelf under the top.
    static let shelfMinimumHeight: Double = 0.3

    static func diningTable(_ c: ParametricBuildContext) -> [ParametricPart] {
        let thickness: Double = c.length(0.03, maxShare: 0.08, of: c.height)
        let legSide: Double = c.length(0.06, maxShare: 0.12, of: c.footprintSide)
        let legInset: Double = c.length(0.04, maxShare: 0.08, of: c.footprintSide)
        let legHeight: Double = c.height - thickness
        return [top(c, thickness: thickness)]
            + cornerLegs(c, side: legSide, inset: legInset, height: legHeight, primitive: .box, role: .wood)
    }

    static func desk(_ c: ParametricBuildContext) -> [ParametricPart] {
        let thickness: Double = c.length(0.025, maxShare: 0.08, of: c.height)
        let below: Double = c.height - thickness
        guard c.width < leggedDeskWidth else {
            let legSide: Double = c.length(0.05, maxShare: 0.1, of: c.footprintSide)
            let legInset: Double = c.length(0.03, maxShare: 0.06, of: c.footprintSide)
            return [top(c, thickness: thickness)]
                + cornerLegs(c, side: legSide, inset: legInset, height: below, primitive: .box, role: .metal)
        }
        let panel: Double = c.length(0.02, maxShare: 0.1, of: c.width)
        let inset: Double = c.length(0.02, maxShare: 0.05, of: c.depth)
        let panelZ = c.zSpan.inset(by: inset)
        let panelY = ParametricSpan(from: 0, to: below)
        let left = ParametricSpan(start: -c.halfWidth, length: panel)
        let right = ParametricSpan(from: c.halfWidth - panel, to: c.halfWidth)
        let modestyY = ParametricSpan(from: below * 0.45, to: below)
        let modestyZ = ParametricSpan(start: panelZ.lower, length: panel)
        return [
            top(c, thickness: thickness),
            c.part(.sidePanel, .box, .panel, x: left, y: panelY, z: panelZ, number: 1),
            c.part(.sidePanel, .box, .panel, x: right, y: panelY, z: panelZ, number: 2),
            c.part(.backPanel, .box, .panel, x: ParametricSpan(from: left.upper, to: right.lower), y: modestyY,
                   z: modestyZ),
        ]
    }

    static func coffeeTable(_ c: ParametricBuildContext) -> [ParametricPart] {
        lowTable(c, legIdeal: 0.05)
    }

    static func sideTable(_ c: ParametricBuildContext) -> [ParametricPart] {
        lowTable(c, legIdeal: 0.04)
    }

    /// A thick top on four square legs with a shelf between them (e.g. LACK).
    private static func lowTable(_ c: ParametricBuildContext, legIdeal: Double) -> [ParametricPart] {
        let thickness: Double = c.length(0.04, maxShare: 0.12, of: c.height)
        let legSide: Double = c.length(legIdeal, maxShare: 0.15, of: c.footprintSide)
        let legHeight: Double = c.height - thickness
        var parts: [ParametricPart] = [top(c, thickness: thickness)]
        parts += cornerLegs(c, side: legSide, inset: 0, height: legHeight, primitive: .box, role: .wood)
        if c.height >= shelfMinimumHeight {
            let shelfThickness: Double = c.length(0.02, maxShare: 0.06, of: c.height)
            let shelfBottom: Double = c.length(0.08, maxShare: 0.25, of: c.height)
            parts.append(c.part(.shelf, .box, .wood,
                                x: c.xSpan.inset(by: legSide), y: ParametricSpan(start: shelfBottom, length: shelfThickness),
                                z: c.zSpan.inset(by: legSide), number: 1))
        }
        return parts
    }

    private static func top(_ c: ParametricBuildContext, thickness: Double) -> ParametricPart {
        c.part(.top, .roundedBox(cornerRadius: 0.01), .wood,
               x: c.xSpan, y: ParametricSpan(from: c.height - thickness, to: c.height), z: c.zSpan)
    }

    /// Four legs inset by `inset` from the edges.
    static func cornerLegs(
        _ c: ParametricBuildContext,
        side: Double,
        inset: Double,
        height: Double,
        primitive: ParametricPrimitive,
        role: ParametricMaterialRole
    ) -> [ParametricPart] {
        let offset: Double = inset + side / 2
        let x: Double = c.halfWidth - offset
        let z: Double = c.halfDepth - offset
        let positions: [SIMD2<Double>] = [
            SIMD2<Double>(-x, -z), SIMD2<Double>(x, -z), SIMD2<Double>(x, z), SIMD2<Double>(-x, z),
        ]
        return positions.enumerated().map { index, position in
            c.part(.leg, primitive, role, center: SIMD3<Double>(position.x, height / 2, position.y),
                   size: SIMD3<Double>(side, height, side), number: index + 1)
        }
    }
}
