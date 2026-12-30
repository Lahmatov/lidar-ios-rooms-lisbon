import Foundation
import simd

/// Sofas, corner sofas, armchairs, chairs and office chairs (front on +Z, back at -Z).
enum ParametricSeatingBuilder {
    /// One seat cushion per this much seat width (metres).
    static let seatCushionWidth: Double = 0.65
    static let maximumSeatCushions = 5
    /// Sofas at least this wide (metres) get a middle pair of legs.
    static let sixLegWidth: Double = 2.0
    /// Backrests lean back by this angle (radians) where they fit.
    static let backLean: Double = -0.12
    static let starArmCount = 5

    // MARK: Sofa and armchair

    /// Vertical measures shared by upholstered seats.
    struct UpholsteryLevels {
        let legHeight: Double
        let baseTop: Double
        let seatTop: Double
        let armTop: Double
        let armWidth: Double
        let backFrameDepth: Double
        let backCushionDepth: Double

        init(_ c: ParametricBuildContext, armIdeal: Double, armShare: Double) {
            legHeight = c.length(0.10, maxShare: 0.15, of: c.height)
            seatTop = c.length(0.45, maxShare: 0.55, of: c.height)
            let cushionRoom: Double = Swift.max(seatTop - legHeight, ParametricPartKit.minimumPartSide)
            let cushion: Double = c.length(0.14, maxShare: 0.4, of: cushionRoom)
            baseTop = seatTop - cushion
            let aboveSeat: Double = c.height - seatTop
            let armRise: Double = c.length(0.20, maxShare: 0.6, of: aboveSeat)
            armTop = seatTop + armRise
            armWidth = c.length(armIdeal, maxShare: armShare, of: c.width)
            backFrameDepth = c.length(0.12, maxShare: 0.15, of: c.depth)
            backCushionDepth = c.length(0.18, maxShare: 0.25, of: c.depth)
        }
    }

    static func seatCushionCount(seatWidth: Double) -> Int {
        ParametricPartKit.count(for: seatWidth, per: seatCushionWidth, in: 1...maximumSeatCushions)
    }

    static func sofa(_ c: ParametricBuildContext) -> [ParametricPart] {
        let levels = UpholsteryLevels(c, armIdeal: 0.15, armShare: 0.12)
        let inner = c.xSpan.inset(by: levels.armWidth)
        let count = seatCushionCount(seatWidth: inner.length)
        let legCount = c.width >= sixLegWidth ? 6 : 4
        return upholstered(c, levels: levels, seatSpan: inner, cushionCount: count, armSides: [-1, 1])
            + legs(c, height: levels.legHeight, count: legCount, role: .wood)
    }

    static func armchair(_ c: ParametricBuildContext) -> [ParametricPart] {
        let levels = UpholsteryLevels(c, armIdeal: 0.16, armShare: 0.2)
        let inner = c.xSpan.inset(by: levels.armWidth)
        return upholstered(c, levels: levels, seatSpan: inner, cushionCount: 1, armSides: [-1, 1])
            + legs(c, height: levels.legHeight, count: 4, role: .wood)
    }

    /// Main run along the back, chaise forward on the +X side, armrest at -X.
    static func cornerSofa(_ c: ParametricBuildContext) -> [ParametricPart] {
        let levels = UpholsteryLevels(c, armIdeal: 0.15, armShare: 0.1)
        let chaiseWidth: Double = c.length(0.85, maxShare: 0.4, of: c.width)
        let mainDepth: Double = c.length(0.9, maxShare: 0.62, of: c.depth)
        let mainZ = ParametricSpan(start: -c.halfDepth, length: mainDepth)
        let chaiseX = ParametricSpan(from: c.halfWidth - chaiseWidth, to: c.halfWidth)
        let armX = ParametricSpan(start: -c.halfWidth, length: levels.armWidth)
        let seatX = ParametricSpan(from: armX.upper, to: chaiseX.lower)
        let legY = ParametricSpan(from: levels.legHeight, to: levels.baseTop)
        let seatY = ParametricSpan(from: levels.baseTop, to: levels.seatTop)
        let cushionZ = ParametricSpan(from: mainZ.lower + levels.backFrameDepth, to: mainZ.upper)
        let count = seatCushionCount(seatWidth: seatX.length)
        let gap: Double = c.length(0.01, maxShare: 0.02, of: c.width)

        var parts: [ParametricPart] = [
            c.part(.base, .box, .fabric, x: seatX, y: legY, z: mainZ, number: 1),
            c.part(.base, .box, .fabric, x: chaiseX, y: legY, z: c.zSpan, number: 2),
            c.part(.armrest, .roundedBox(cornerRadius: 0.04), .fabric,
                   x: armX, y: ParametricSpan(from: levels.legHeight, to: levels.armTop), z: mainZ, number: 1),
        ]
        parts += ParametricPartKit.evenSlots(count: count, in: seatX, gap: gap).enumerated().map { index, slot in
            c.part(.seatCushion, .roundedBox(cornerRadius: 0.03), .cushion,
                   x: slot, y: seatY, z: cushionZ, number: index + 1)
        }
        let chaiseCushionZ = ParametricSpan(from: cushionZ.lower, to: c.halfDepth)
        parts.append(c.part(.chaise, .roundedBox(cornerRadius: 0.03), .cushion,
                            x: chaiseX.inset(by: gap), y: seatY, z: chaiseCushionZ))
        let backX = ParametricSpan(from: armX.upper, to: c.halfWidth)
        parts += backParts(c, levels: levels, backSpan: backX, cushionCount: count + 1, gap: gap)
        parts += cornerSofaLegs(c, levels: levels, mainZ: mainZ, chaiseX: chaiseX)
        return parts
    }

    /// Base, seat cushions, back and back cushions, and armrests on the given sides
    /// (-1 left, +1 right).
    private static func upholstered(
        _ c: ParametricBuildContext,
        levels: UpholsteryLevels,
        seatSpan: ParametricSpan,
        cushionCount: Int,
        armSides: [Double]
    ) -> [ParametricPart] {
        let gap: Double = c.length(0.01, maxShare: 0.02, of: c.width)
        let baseY = ParametricSpan(from: levels.legHeight, to: levels.baseTop)
        let seatY = ParametricSpan(from: levels.baseTop, to: levels.seatTop)
        let frontInset: Double = c.length(0.01, maxShare: 0.02, of: c.depth)
        let cushionZ = ParametricSpan(from: -c.halfDepth + levels.backFrameDepth, to: c.halfDepth - frontInset)
        var parts: [ParametricPart] = [c.part(.base, .box, .fabric, x: seatSpan, y: baseY, z: c.zSpan)]
        parts += ParametricPartKit.evenSlots(count: cushionCount, in: seatSpan, gap: gap).enumerated().map {
            index, slot in
            c.part(.seatCushion, .roundedBox(cornerRadius: 0.03), .cushion,
                   x: slot, y: seatY, z: cushionZ, number: index + 1)
        }
        parts += backParts(c, levels: levels, backSpan: seatSpan, cushionCount: cushionCount, gap: gap)
        let armY = ParametricSpan(from: levels.legHeight, to: levels.armTop)
        for (index, side) in armSides.enumerated() {
            let armX = side < 0
                ? ParametricSpan(start: -c.halfWidth, length: levels.armWidth)
                : ParametricSpan(from: c.halfWidth - levels.armWidth, to: c.halfWidth)
            parts.append(c.part(.armrest, .roundedBox(cornerRadius: 0.04), .fabric,
                                x: armX, y: armY, z: c.zSpan, number: index + 1))
        }
        return parts
    }

    /// The back frame along `backSpan` at -Z and leaning back cushions in front of it.
    private static func backParts(
        _ c: ParametricBuildContext,
        levels: UpholsteryLevels,
        backSpan: ParametricSpan,
        cushionCount: Int,
        gap: Double
    ) -> [ParametricPart] {
        let backZ = ParametricSpan(start: -c.halfDepth, length: levels.backFrameDepth)
        let topMargin: Double = c.length(0.03, maxShare: 0.05, of: c.height)
        let back = c.part(.back, .roundedBox(cornerRadius: 0.03), .fabric,
                          x: backSpan, y: ParametricSpan(from: levels.legHeight, to: c.height), z: backZ)
        let cushionZ = ParametricSpan(start: backZ.upper, length: levels.backCushionDepth)
        let cushionY = ParametricSpan(from: levels.seatTop, to: c.height - topMargin)
        let cushions = ParametricPartKit.evenSlots(count: cushionCount, in: backSpan, gap: gap).enumerated().map {
            index, slot in
            c.part(.backCushion, .roundedBox(cornerRadius: 0.04), .cushion,
                   x: slot, y: cushionY, z: cushionZ, number: index + 1, pitch: backLean)
        }
        return [back] + cushions
    }

    private static func cornerSofaLegs(
        _ c: ParametricBuildContext,
        levels: UpholsteryLevels,
        mainZ: ParametricSpan,
        chaiseX: ParametricSpan
    ) -> [ParametricPart] {
        let side: Double = c.length(0.05, maxShare: 0.1, of: c.footprintSide)
        let half: Double = side / 2
        let positions: [SIMD2<Double>] = [
            SIMD2<Double>(-c.halfWidth + half, -c.halfDepth + half),
            SIMD2<Double>(c.halfWidth - half, -c.halfDepth + half),
            SIMD2<Double>(c.halfWidth - half, c.halfDepth - half),
            SIMD2<Double>(chaiseX.lower + half, c.halfDepth - half),
            SIMD2<Double>(-c.halfWidth + half, mainZ.upper - half),
        ]
        return legParts(c, positions: positions, side: side, height: levels.legHeight, role: .wood)
    }

    // MARK: Legs

    /// 4 legs at the corners, or 6 with a middle pair, inset by half a leg.
    static func legs(
        _ c: ParametricBuildContext,
        height: Double,
        count: Int,
        role: ParametricMaterialRole
    ) -> [ParametricPart] {
        let side: Double = c.length(0.05, maxShare: 0.1, of: c.footprintSide)
        let inset: Double = side / 2 + c.length(0.02, maxShare: 0.05, of: c.footprintSide)
        let x: Double = c.halfWidth - inset
        let z: Double = c.halfDepth - inset
        var positions: [SIMD2<Double>] = [
            SIMD2<Double>(-x, -z), SIMD2<Double>(x, -z), SIMD2<Double>(x, z), SIMD2<Double>(-x, z),
        ]
        if count >= 6 {
            positions += [SIMD2<Double>(0, -z), SIMD2<Double>(0, z)]
        }
        return legParts(c, positions: positions, side: side, height: height, role: role)
    }

    static func legParts(
        _ c: ParametricBuildContext,
        positions: [SIMD2<Double>],
        side: Double,
        height: Double,
        role: ParametricMaterialRole
    ) -> [ParametricPart] {
        positions.enumerated().map { index, position in
            let center = SIMD3<Double>(position.x, height / 2, position.y)
            return c.part(.leg, .cylinder, role, center: center,
                          size: SIMD3<Double>(side, height, side), number: index + 1)
        }
    }

    // MARK: Chairs

    static func chair(_ c: ParametricBuildContext) -> [ParametricPart] {
        let seatTop: Double = c.length(0.46, maxShare: 0.55, of: c.height)
        let thickness: Double = c.length(0.04, maxShare: 0.15, of: seatTop)
        let legHeight: Double = seatTop - thickness
        let backDepth: Double = c.length(0.03, maxShare: 0.12, of: c.depth)
        let seat = c.part(.seat, .roundedBox(cornerRadius: 0.01), .wood,
                          x: c.xSpan, y: ParametricSpan(from: legHeight, to: seatTop), z: c.zSpan)
        let backY = ParametricSpan(from: seatTop, to: c.height)
        let backZ = ParametricSpan(start: -c.halfDepth, length: backDepth)
        let backX = c.xSpan.inset(by: c.length(0.01, maxShare: 0.05, of: c.width))
        let back = c.part(.back, .roundedBox(cornerRadius: 0.01), .wood,
                          x: backX, y: backY, z: backZ, pitch: backLean / 2)
        return [seat, back] + chairLegs(c, height: legHeight)
    }

    private static func chairLegs(_ c: ParametricBuildContext, height: Double) -> [ParametricPart] {
        let side: Double = c.length(0.035, maxShare: 0.12, of: c.footprintSide)
        let half: Double = side / 2
        let x: Double = c.halfWidth - half
        let z: Double = c.halfDepth - half
        let positions: [SIMD2<Double>] = [
            SIMD2<Double>(-x, -z), SIMD2<Double>(x, -z), SIMD2<Double>(x, z), SIMD2<Double>(-x, z),
        ]
        return positions.enumerated().map { index, position in
            c.part(.leg, .box, .wood, center: SIMD3<Double>(position.x, height / 2, position.y),
                   size: SIMD3<Double>(side, height, side), number: index + 1)
        }
    }

    static func officeChair(_ c: ParametricBuildContext) -> [ParametricPart] {
        let baseHeight: Double = c.length(0.05, maxShare: 0.08, of: c.height)
        let seatTop: Double = c.length(0.48, maxShare: 0.42, of: c.height)
        let seatThickness: Double = c.length(0.08, maxShare: 0.3, of: seatTop)
        let seatBottom: Double = seatTop - seatThickness
        let seatWidth: Double = c.length(0.5, maxShare: 0.85, of: c.width)
        let seatDepth: Double = c.length(0.48, maxShare: 0.8, of: c.depth)
        let backThickness: Double = c.length(0.07, maxShare: 0.15, of: c.depth)
        let poleSide: Double = c.length(0.05, maxShare: 0.15, of: c.footprintSide)

        let seatZ = ParametricSpan(from: c.halfDepth - seatDepth, to: c.halfDepth)
        var parts: [ParametricPart] = starBase(c, height: baseHeight)
        parts.append(c.part(.pole, .cylinder, .metal, center: SIMD3<Double>(0, (baseHeight + seatBottom) / 2, 0),
                            size: SIMD3<Double>(poleSide, seatBottom - baseHeight, poleSide)))
        parts.append(c.part(.seat, .roundedBox(cornerRadius: 0.04), .fabric,
                            x: ParametricSpan(center: 0, length: seatWidth),
                            y: ParametricSpan(from: seatBottom, to: seatTop), z: seatZ))
        let gap: Double = c.length(0.03, maxShare: 0.05, of: c.height)
        let backWidth: Double = c.length(0.46, maxShare: 0.8, of: c.width)
        parts.append(c.part(.back, .roundedBox(cornerRadius: 0.05), .fabric,
                            x: ParametricSpan(center: 0, length: backWidth),
                            y: ParametricSpan(from: seatTop + gap, to: c.height),
                            z: ParametricSpan(start: -c.halfDepth, length: backThickness), pitch: backLean))
        parts += officeArmrests(c, seatTop: seatTop, seatWidth: seatWidth, seatZ: seatZ)
        return parts
    }

    /// Five arms radiating from the pole (`base.1` … `base.5`).
    private static func starBase(_ c: ParametricBuildContext, height: Double) -> [ParametricPart] {
        let radius: Double = c.footprintSide / 2
        let armWidth: Double = c.length(0.05, maxShare: 0.15, of: c.footprintSide)
        let armLength: Double = radius * 0.9
        let count = starArmCount
        let fullTurn: Double = 2 * Double.pi
        let quarterTurn: Double = Double.pi / 2
        return (0..<count).map { index in
            let fraction: Double = Double(index) / Double(count)
            let angle: Double = fraction * fullTurn + quarterTurn
            let reach: Double = armLength / 2
            // Ry(angle) takes the part's +X to (cos, 0, -sin).
            let centerX: Double = cos(angle) * reach
            let centerZ: Double = -sin(angle) * reach
            return c.part(.base, .box, .plastic, center: SIMD3<Double>(centerX, height / 2, centerZ),
                          size: SIMD3<Double>(armLength, height, armWidth), number: index + 1, yaw: angle)
        }
    }

    private static func officeArmrests(
        _ c: ParametricBuildContext,
        seatTop: Double,
        seatWidth: Double,
        seatZ: ParametricSpan
    ) -> [ParametricPart] {
        let aboveSeat: Double = c.height - seatTop
        let rise: Double = c.length(0.22, maxShare: 0.4, of: aboveSeat)
        let thickness: Double = c.length(0.04, maxShare: 0.1, of: aboveSeat)
        let armWidth: Double = c.length(0.06, maxShare: 0.1, of: c.width)
        let half: Double = seatWidth / 2
        let armZ = seatZ.inset(by: c.length(0.06, maxShare: 0.2, of: seatZ.length))
        let armY = ParametricSpan(start: seatTop + rise - thickness, length: thickness)
        return [-1.0, 1.0].enumerated().map { index, side in
            let centerX: Double = side * (half - armWidth / 2)
            return c.part(.armrest, .roundedBox(cornerRadius: 0.015), .plastic,
                          x: ParametricSpan(center: centerX, length: armWidth), y: armY, z: armZ, number: index + 1)
        }
    }
}
