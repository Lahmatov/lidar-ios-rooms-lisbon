import Foundation
import simd

/// Bookcases (shelves between two side panels) and cube shelves (a grid of open cells).
enum ParametricShelfBuilder {
    /// One bookcase compartment per this much inner height (metres).
    static let compartmentHeight: Double = 0.36
    static let maximumCompartments = 12
    /// One cube cell per this much width or height (metres).
    static let cubeCell: Double = 0.37
    static let maximumCubeCells = 8

    static func compartmentCount(innerHeight: Double) -> Int {
        ParametricPartKit.count(for: innerHeight, per: compartmentHeight, in: 1...maximumCompartments)
    }

    static func cubeCount(length: Double) -> Int {
        ParametricPartKit.count(for: length, per: cubeCell, in: 1...maximumCubeCells)
    }

    /// Side panels, a back panel, a recessed plinth, one board per compartment (the
    /// bottom one sits on the plinth) and a top.
    static func bookcase(_ c: ParametricBuildContext) -> [ParametricPart] {
        let side: Double = c.length(0.018, maxShare: 0.1, of: c.width)
        let back: Double = c.length(0.005, maxShare: 0.05, of: c.depth)
        let plinth: Double = c.length(0.06, maxShare: 0.1, of: c.height)
        let topThickness: Double = c.length(0.02, maxShare: 0.05, of: c.height)
        let bodyTop: Double = c.height - topThickness
        let innerHeight: Double = bodyTop - plinth
        let compartments = compartmentCount(innerHeight: innerHeight)
        let step: Double = innerHeight / Double(compartments)
        let boardThickness: Double = c.length(0.018, maxShare: 0.25, of: step)
        let innerX = c.xSpan.inset(by: side)
        let recess: Double = c.length(0.01, maxShare: 0.05, of: c.depth)
        let frontZ: Double = c.halfDepth - recess
        let backZ = ParametricSpan(start: -c.halfDepth, length: back)
        let boardZ = ParametricSpan(from: backZ.upper, to: frontZ)
        let sideY = ParametricSpan(from: 0, to: bodyTop)

        var parts: [ParametricPart] = [
            c.part(.sidePanel, .box, .panel, x: ParametricSpan(start: -c.halfWidth, length: side), y: sideY,
                   z: c.zSpan, number: 1),
            c.part(.sidePanel, .box, .panel, x: ParametricSpan(from: c.halfWidth - side, to: c.halfWidth), y: sideY,
                   z: c.zSpan, number: 2),
            c.part(.backPanel, .box, .panel, x: innerX, y: sideY, z: backZ),
            c.part(.plinth, .box, .panel, x: innerX, y: ParametricSpan(from: 0, to: plinth),
                   z: ParametricSpan(from: frontZ - side, to: frontZ)),
            c.part(.top, .box, .panel, x: c.xSpan, y: ParametricSpan(from: bodyTop, to: c.height), z: c.zSpan),
        ]
        parts += (0..<compartments).map { index in
            let bottom: Double = plinth + Double(index) * step
            return c.part(.shelf, .box, .panel, x: innerX, y: ParametricSpan(start: bottom, length: boardThickness),
                          z: boardZ, number: index + 1)
        }
        return parts
    }

    /// Outer side panels and inner dividers (`sidePanel.<n>`), the bottom board and the
    /// boards between rows (`shelf.<n>`) and the top.
    static func cubeShelf(_ c: ParametricBuildContext) -> [ParametricPart] {
        let outer: Double = c.length(0.04, maxShare: 0.1, of: c.footprintSide)
        let outerTop: Double = c.length(0.04, maxShare: 0.1, of: c.height)
        let divider: Double = c.length(0.016, maxShare: 0.05, of: c.width)
        let shelfThickness: Double = c.length(0.016, maxShare: 0.05, of: c.height)
        let columns = cubeCount(length: c.width)
        let rows = cubeCount(length: c.height)
        let innerX = c.xSpan.inset(by: outer)
        let innerY = ParametricSpan(from: outerTop, to: c.height - outerTop)
        let columnStep: Double = innerX.length / Double(columns)
        let rowStep: Double = innerY.length / Double(rows)

        var parts: [ParametricPart] = [
            c.part(.sidePanel, .box, .panel, x: ParametricSpan(start: -c.halfWidth, length: outer), y: c.ySpan,
                   z: c.zSpan, number: 1),
            c.part(.sidePanel, .box, .panel, x: ParametricSpan(from: c.halfWidth - outer, to: c.halfWidth), y: c.ySpan,
                   z: c.zSpan, number: 2),
            c.part(.top, .box, .panel, x: innerX, y: ParametricSpan(from: innerY.upper, to: c.height), z: c.zSpan),
            c.part(.shelf, .box, .panel, x: innerX, y: ParametricSpan(from: 0, to: innerY.lower), z: c.zSpan,
                   number: 1),
        ]
        parts += (1..<Swift.max(columns, 1)).map { index in
            let center: Double = innerX.lower + Double(index) * columnStep
            return c.part(.sidePanel, .box, .panel, x: ParametricSpan(center: center, length: divider), y: innerY,
                          z: c.zSpan, number: index + 2)
        }
        parts += (1..<Swift.max(rows, 1)).map { index in
            let center: Double = innerY.lower + Double(index) * rowStep
            return c.part(.shelf, .box, .panel, x: innerX, y: ParametricSpan(center: center, length: shelfThickness),
                          z: c.zSpan, number: index + 1)
        }
        return parts
    }
}
