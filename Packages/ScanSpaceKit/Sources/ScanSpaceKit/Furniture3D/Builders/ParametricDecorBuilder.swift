import Foundation
import simd

/// Lamps, rugs and plants.
enum ParametricDecorBuilder {
    /// The shade's top is this share of its bottom.
    static let shadeTopScale: Double = 0.65
    /// Plants taller than this (metres) show a trunk between pot and leaves.
    static let trunkMinimumHeight: Double = 0.8

    /// A round base, a thin pole and a cone shade at the top.
    static func lamp(_ c: ParametricBuildContext) -> [ParametricPart] {
        let side = c.footprintSide
        let baseHeight: Double = c.length(0.03, maxShare: 0.1, of: c.height)
        let baseSide: Double = c.length(0.28, maxShare: 0.9, of: side)
        let shadeHeight: Double = c.length(0.30, maxShare: 0.35, of: c.height)
        let poleSide: Double = c.length(0.025, maxShare: 0.2, of: side)
        let shadeBottom: Double = c.height - shadeHeight
        // The pole reaches a little into the shade so no gap shows.
        let overlap: Double = shadeHeight * 0.3
        let poleTop: Double = shadeBottom + overlap
        return [
            c.part(.base, .cylinder, .metal, center: SIMD3<Double>(0, baseHeight / 2, 0),
                   size: SIMD3<Double>(baseSide, baseHeight, baseSide)),
            c.part(.pole, .cylinder, .metal, x: ParametricSpan(center: 0, length: poleSide),
                   y: ParametricSpan(from: baseHeight, to: poleTop), z: ParametricSpan(center: 0, length: poleSide)),
            c.part(.shade, .cone(topScale: shadeTopScale), .lampShade,
                   x: ParametricSpan(center: 0, length: side), y: ParametricSpan(from: shadeBottom, to: c.height),
                   z: ParametricSpan(center: 0, length: side)),
        ]
    }

    /// One slab that fills the item's box.
    static func rug(_ c: ParametricBuildContext) -> [ParametricPart] {
        [c.part(.slab, .box, .rug, x: c.xSpan, y: c.ySpan, z: c.zSpan)]
    }

    /// A pot, an optional trunk and three ellipsoid clumps of leaves.
    static func plant(_ c: ParametricBuildContext) -> [ParametricPart] {
        let side = c.footprintSide
        let potSide: Double = c.length(0.30, maxShare: 0.6, of: side)
        let potHeight: Double = c.length(0.30, maxShare: 0.3, of: c.height)
        var parts: [ParametricPart] = [
            c.part(.pot, .cylinder, .ceramic, center: SIMD3<Double>(0, potHeight / 2, 0),
                   size: SIMD3<Double>(potSide, potHeight, potSide)),
        ]
        let hasTrunk = c.height > trunkMinimumHeight
        let leavesBottom: Double = hasTrunk ? c.height * 0.45 : potHeight * 0.8
        if hasTrunk {
            let trunkSide: Double = c.length(0.03, maxShare: 0.1, of: side)
            let trunkTop: Double = leavesBottom + (c.height - leavesBottom) * 0.3
            parts.append(c.part(.trunk, .cylinder, .wood, x: ParametricSpan(center: 0, length: trunkSide),
                                y: ParametricSpan(from: potHeight, to: trunkTop),
                                z: ParametricSpan(center: 0, length: trunkSide)))
        }
        let leaves = ParametricSpan(from: leavesBottom, to: c.height)
        let mainHeight: Double = leaves.length * 0.8
        let sideHeight: Double = leaves.length * 0.55
        let mainWidth: Double = c.width * 0.85
        let mainDepth: Double = c.depth * 0.85
        let sideWidth: Double = c.width * 0.55
        let sideDepth: Double = c.depth * 0.55
        let shiftX: Double = c.width * 0.2
        let shiftZ: Double = c.depth * 0.15
        parts.append(c.part(.foliage, .ellipsoid, .foliage,
                            x: ParametricSpan(center: 0, length: mainWidth),
                            y: ParametricSpan(from: c.height - mainHeight, to: c.height),
                            z: ParametricSpan(center: 0, length: mainDepth), number: 1))
        parts.append(c.part(.foliage, .ellipsoid, .foliage,
                            x: ParametricSpan(center: -shiftX, length: sideWidth),
                            y: ParametricSpan(start: leaves.lower, length: sideHeight),
                            z: ParametricSpan(center: shiftZ, length: sideDepth), number: 2))
        parts.append(c.part(.foliage, .ellipsoid, .foliage,
                            x: ParametricSpan(center: shiftX, length: sideWidth),
                            y: ParametricSpan(start: leaves.lower + sideHeight * 0.3, length: sideHeight),
                            z: ParametricSpan(center: -shiftZ, length: sideDepth), number: 3))
        return parts
    }
}
