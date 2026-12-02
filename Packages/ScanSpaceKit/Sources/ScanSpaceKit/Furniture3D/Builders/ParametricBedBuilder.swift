import Foundation
import simd

/// Beds and cribs. A bed's foot is its front (+Z); the headboard is at -Z.
enum ParametricBedBuilder {
    /// Beds at least this wide (metres) get two pillows.
    static let twoPillowWidth: Double = 1.2
    /// The duvet is left out when less than this much height (metres) is above the mattress.
    static let duvetMinimumRoom: Double = 0.02
    /// Crib slats are spaced about this far apart (metres).
    static let slatSpacing: Double = 0.09
    static let maximumSlatsPerSide = 12

    static func pillowCount(width: Double) -> Int {
        width >= twoPillowWidth ? 2 : 1
    }

    static func bed(_ c: ParametricBuildContext) -> [ParametricPart] {
        let mattressTop: Double = c.length(0.50, maxShare: 0.92, of: c.height)
        let mattressThickness: Double = c.length(0.20, maxShare: 0.45, of: mattressTop)
        let frameTop: Double = mattressTop - mattressThickness
        let headboardDepth: Double = c.length(0.06, maxShare: 0.08, of: c.depth)
        let margin: Double = c.length(0.03, maxShare: 0.05, of: c.footprintSide)
        let headZ = ParametricSpan(start: -c.halfDepth, length: headboardDepth)
        let frameZ = ParametricSpan(from: headZ.upper, to: c.halfDepth)
        let mattressX = c.xSpan.inset(by: margin)
        let mattressZ = ParametricSpan(from: frameZ.lower, to: frameZ.upper - margin)

        var parts: [ParametricPart] = [
            c.part(.headboard, .roundedBox(cornerRadius: 0.02), .wood, x: c.xSpan, y: c.ySpan, z: headZ),
            c.part(.frame, .box, .wood, x: c.xSpan, y: ParametricSpan(from: 0, to: frameTop), z: frameZ),
            c.part(.mattress, .roundedBox(cornerRadius: 0.05), .mattress,
                   x: mattressX, y: ParametricSpan(from: frameTop, to: mattressTop), z: mattressZ),
        ]
        let room: Double = c.height - mattressTop
        let pillowThickness: Double = c.length(0.12, maxShare: 0.9, of: room)
        let pillowDepth: Double = c.length(0.40, maxShare: 0.2, of: mattressZ.length)
        let pillowInset: Double = c.length(0.02, maxShare: 0.03, of: mattressZ.length)
        let pillowZ = ParametricSpan(start: mattressZ.lower + pillowInset, length: pillowDepth)
        let pillowY = ParametricSpan(start: mattressTop, length: pillowThickness)
        let pillowGap: Double = c.length(0.06, maxShare: 0.1, of: mattressX.length)
        let pillowArea = mattressX.inset(by: pillowGap / 2)
        let pillowSlots = ParametricPartKit.evenSlots(count: pillowCount(width: c.width), in: pillowArea, gap: pillowGap)
        parts += pillowSlots.enumerated().map { index, slot in
            c.part(.pillow, .roundedBox(cornerRadius: 0.05), .bedding,
                   x: slot, y: pillowY, z: pillowZ, number: index + 1)
        }
        if room >= duvetMinimumRoom {
            let duvetThickness: Double = c.length(0.05, maxShare: 0.5, of: room)
            let duvetZ = ParametricSpan(from: pillowZ.upper + pillowInset, to: mattressZ.upper)
            parts.append(c.part(.duvet, .roundedBox(cornerRadius: 0.02), .bedding,
                                x: mattressX, y: ParametricSpan(start: mattressTop, length: duvetThickness), z: duvetZ))
        }
        return parts
    }

    /// Mattress on a base, four corner posts, top and bottom rails and vertical slats on
    /// every side (all `rail.<n>`). Works with the long side along X or Z.
    static func crib(_ c: ParametricBuildContext) -> [ParametricPart] {
        let post: Double = c.length(0.045, maxShare: 0.12, of: c.footprintSide)
        let half: Double = post / 2
        let railHeight: Double = c.length(0.04, maxShare: 0.06, of: c.height)
        let mattressTop: Double = c.length(0.35, maxShare: 0.45, of: c.height)
        let mattressThickness: Double = c.length(0.10, maxShare: 0.5, of: mattressTop)
        let baseBottom: Double = mattressTop - mattressThickness
        let baseThickness: Double = c.length(0.02, maxShare: 0.3, of: baseBottom)
        let innerX = c.xSpan.inset(by: post)
        let innerZ = c.zSpan.inset(by: post)

        var parts: [ParametricPart] = [
            c.part(.base, .box, .wood, x: innerX, y: ParametricSpan(from: baseBottom - baseThickness, to: baseBottom),
                   z: innerZ),
            c.part(.mattress, .roundedBox(cornerRadius: 0.03), .mattress,
                   x: innerX, y: ParametricSpan(from: baseBottom, to: mattressTop), z: innerZ),
        ]
        let x: Double = c.halfWidth - half
        let z: Double = c.halfDepth - half
        let corners: [SIMD2<Double>] = [
            SIMD2<Double>(-x, -z), SIMD2<Double>(x, -z), SIMD2<Double>(x, z), SIMD2<Double>(-x, z),
        ]
        parts += corners.enumerated().map { index, corner in
            c.part(.leg, .box, .wood, center: SIMD3<Double>(corner.x, c.height / 2, corner.y),
                   size: SIMD3<Double>(post, c.height, post), number: index + 1)
        }
        let topRail = ParametricSpan(from: c.height - railHeight, to: c.height)
        let bottomRail = ParametricSpan(start: baseBottom - baseThickness, length: railHeight)
        let slatY = ParametricSpan(from: bottomRail.upper, to: topRail.lower)
        let railThickness: Double = c.length(0.025, maxShare: 0.5, of: post)
        let sides = cribSides(c, innerX: innerX, innerZ: innerZ, thickness: railThickness)
        var number = 1
        for side in sides {
            for railY in [topRail, bottomRail] {
                parts.append(c.part(.rail, .box, .wood, x: side.x, y: railY, z: side.z, number: number))
                number += 1
            }
            for slat in slats(along: side, c) {
                parts.append(c.part(.rail, .box, .wood, x: slat.x, y: slatY, z: slat.z, number: number))
                number += 1
            }
        }
        return parts
    }

    /// One side panel of a crib: its spans in X and Z and whether it runs along X.
    private struct CribSide {
        let x: ParametricSpan
        let z: ParametricSpan
        let runsAlongX: Bool
    }

    private static func cribSides(
        _ c: ParametricBuildContext,
        innerX: ParametricSpan,
        innerZ: ParametricSpan,
        thickness: Double
    ) -> [CribSide] {
        let backZ = ParametricSpan(start: -c.halfDepth, length: thickness)
        let frontZ = ParametricSpan(from: c.halfDepth - thickness, to: c.halfDepth)
        let leftX = ParametricSpan(start: -c.halfWidth, length: thickness)
        let rightX = ParametricSpan(from: c.halfWidth - thickness, to: c.halfWidth)
        return [
            CribSide(x: innerX, z: backZ, runsAlongX: true),
            CribSide(x: innerX, z: frontZ, runsAlongX: true),
            CribSide(x: leftX, z: innerZ, runsAlongX: false),
            CribSide(x: rightX, z: innerZ, runsAlongX: false),
        ]
    }

    private static func slats(
        along side: CribSide,
        _ c: ParametricBuildContext
    ) -> [(x: ParametricSpan, z: ParametricSpan)] {
        let run = side.runsAlongX ? side.x : side.z
        let count = ParametricPartKit.count(
            for: run.length, per: slatSpacing, in: 1...maximumSlatsPerSide, rounding: .down
        )
        let slatWidth: Double = c.length(0.025, maxShare: 0.4, of: run.length / Double(count))
        let step: Double = run.length / Double(count)
        return (0..<count).map { index in
            let offset: Double = (Double(index) + 0.5) * step
            let along = ParametricSpan(center: run.lower + offset, length: slatWidth)
            return side.runsAlongX ? (x: along, z: side.z) : (x: side.x, z: along)
        }
    }
}
