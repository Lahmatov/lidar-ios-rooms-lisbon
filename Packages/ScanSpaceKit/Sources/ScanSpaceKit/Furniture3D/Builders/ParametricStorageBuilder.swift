import Foundation
import simd

/// Depth layers of a cabinet with fronts: the body at the back, door or drawer fronts in
/// front of it, handles in front of those. The front is at +Z.
struct ParametricCabinetDepths: Sendable {
    let bodyZ: ParametricSpan
    let frontZ: ParametricSpan
    let handleZ: ParametricSpan

    init(_ c: ParametricBuildContext) {
        let handleDepth: Double = c.length(0.025, maxShare: 0.06, of: c.depth)
        let frontThickness: Double = c.length(0.02, maxShare: 0.06, of: c.depth)
        let frontFace: Double = c.halfDepth - handleDepth
        let backOfFront: Double = frontFace - frontThickness
        handleZ = ParametricSpan(from: frontFace, to: c.halfDepth)
        frontZ = ParametricSpan(from: backOfFront, to: frontFace)
        bodyZ = ParametricSpan(from: -c.halfDepth, to: backOfFront)
    }
}

/// Wardrobes, chests of drawers, nightstands, sideboards and kitchen cabinets.
enum ParametricStorageBuilder {
    /// One wardrobe door per this much width (metres).
    static let wardrobeDoorWidth: Double = 0.5
    static let maximumWardrobeDoors = 8
    /// One drawer row per this much height (metres), rounded down.
    static let drawerRowHeight: Double = 0.2
    static let maximumDrawerRows = 8
    /// Chests at least this wide (metres) have two drawer columns.
    static let twoColumnWidth: Double = 1.4
    /// One sideboard or kitchen door per this much width (metres).
    static let cabinetDoorWidth: Double = 0.6
    static let maximumCabinetDoors = 6
    /// Kitchen cabinets up to this height (metres) get a worktop.
    static let worktopMaximumHeight: Double = 1.2

    /// How a handle sits on its front.
    enum HandleStyle {
        /// A vertical bar near the free edge (doors).
        case vertical
        /// A horizontal bar near the top (drawers).
        case horizontal
    }

    static func wardrobeDoorCount(width: Double) -> Int {
        ParametricPartKit.count(for: width, per: wardrobeDoorWidth, in: 1...maximumWardrobeDoors)
    }

    static func drawerRows(height: Double) -> Int {
        ParametricPartKit.count(for: height, per: drawerRowHeight, in: 1...maximumDrawerRows, rounding: .down)
    }

    static func wardrobe(_ c: ParametricBuildContext) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let plinth: Double = c.length(0.06, maxShare: 0.08, of: c.height)
        let bodyY = ParametricSpan(from: plinth, to: c.height)
        let frontY = bodyY.inset(by: c.length(0.005, maxShare: 0.02, of: c.height))
        let doors = wardrobeDoorCount(width: c.width)
        return [plinthPart(c, depths: depths, height: plinth), body(c, depths: depths, y: bodyY)]
            + fronts(c, depths: depths, x: c.xSpan, y: frontY, columns: doors, rows: 1, component: .door, style: .vertical)
    }

    static func chestOfDrawers(_ c: ParametricBuildContext) -> [ParametricPart] {
        let columns = c.width >= twoColumnWidth ? 2 : 1
        return drawerUnit(c, columns: columns, rows: drawerRows(height: c.height))
    }

    static func nightstand(_ c: ParametricBuildContext) -> [ParametricPart] {
        let rows = ParametricPartKit.count(for: c.height, per: 0.25, in: 1...3, rounding: .down)
        return drawerUnit(c, columns: 1, rows: rows)
    }

    static func sideboard(_ c: ParametricBuildContext) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let legHeight: Double = c.length(0.10, maxShare: 0.15, of: c.height)
        let bodyY = ParametricSpan(from: legHeight, to: c.height)
        let frontY = bodyY.inset(by: c.length(0.01, maxShare: 0.03, of: c.height))
        let doors = ParametricPartKit.count(for: c.width, per: cabinetDoorWidth, in: 1...maximumCabinetDoors)
        let legSide: Double = c.length(0.04, maxShare: 0.1, of: c.footprintSide)
        let legInset: Double = c.length(0.03, maxShare: 0.05, of: c.footprintSide)
        return [body(c, depths: depths, y: bodyY)]
            + fronts(c, depths: depths, x: c.xSpan, y: frontY, columns: doors, rows: 1, component: .door, style: .vertical)
            + ParametricTableBuilder.cornerLegs(
                c, side: legSide, inset: legInset, height: legHeight, primitive: .cylinder, role: .metal
            )
    }

    static func kitchenCabinet(_ c: ParametricBuildContext) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let plinth: Double = c.length(0.10, maxShare: 0.12, of: c.height)
        let hasWorktop = c.height <= worktopMaximumHeight
        let worktop: Double = hasWorktop ? c.length(0.04, maxShare: 0.06, of: c.height) : 0
        let bodyTop: Double = c.height - worktop
        let bodyY = ParametricSpan(from: plinth, to: bodyTop)
        let frontY = bodyY.inset(by: c.length(0.003, maxShare: 0.01, of: c.height))
        let doors = ParametricPartKit.count(for: c.width, per: cabinetDoorWidth, in: 1...maximumCabinetDoors)
        var parts: [ParametricPart] = [plinthPart(c, depths: depths, height: plinth), body(c, depths: depths, y: bodyY)]
        if hasWorktop {
            parts.append(c.part(.top, .box, .wood, x: c.xSpan, y: ParametricSpan(from: bodyTop, to: c.height),
                                z: c.zSpan))
        }
        parts += fronts(c, depths: depths, x: c.xSpan, y: frontY, columns: doors, rows: 1, component: .door,
                        style: .vertical)
        return parts
    }

    /// Plinth, body and a grid of drawer fronts with handles.
    private static func drawerUnit(_ c: ParametricBuildContext, columns: Int, rows: Int) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let plinth: Double = c.length(0.05, maxShare: 0.08, of: c.height)
        let bodyY = ParametricSpan(from: plinth, to: c.height)
        let frontY = bodyY.inset(by: c.length(0.01, maxShare: 0.03, of: c.height))
        return [plinthPart(c, depths: depths, height: plinth), body(c, depths: depths, y: bodyY)]
            + fronts(c, depths: depths, x: c.xSpan, y: frontY, columns: columns, rows: rows, component: .drawer,
                     style: .horizontal)
    }

    // MARK: Shared pieces

    static func body(_ c: ParametricBuildContext, depths: ParametricCabinetDepths, y: ParametricSpan) -> ParametricPart {
        c.part(.body, .box, .panel, x: c.xSpan, y: y, z: depths.bodyZ)
    }

    /// A recessed kick board under the body.
    static func plinthPart(
        _ c: ParametricBuildContext,
        depths: ParametricCabinetDepths,
        height: Double
    ) -> ParametricPart {
        let recess: Double = c.length(0.03, maxShare: 0.1, of: c.depth)
        let plinthZ = ParametricSpan(from: depths.bodyZ.lower, to: depths.bodyZ.upper - recess)
        let plinthX = c.xSpan.inset(by: c.length(0.01, maxShare: 0.05, of: c.width))
        return c.part(.plinth, .box, .panel, x: plinthX, y: ParametricSpan(from: 0, to: height), z: plinthZ)
    }

    /// A `columns` × `rows` grid of fronts over `x` × `y`, numbered from the top left,
    /// each with a handle.
    static func fronts(
        _ c: ParametricBuildContext,
        depths: ParametricCabinetDepths,
        x: ParametricSpan,
        y: ParametricSpan,
        columns: Int,
        rows: Int,
        component: ParametricComponent,
        style: HandleStyle
    ) -> [ParametricPart] {
        let gapX: Double = c.length(0.004, maxShare: 0.02, of: c.width)
        let gapY: Double = c.length(0.004, maxShare: 0.02, of: c.height)
        let columnSlots = ParametricPartKit.evenSlots(count: columns, in: x, gap: gapX)
        let rowSlots = Array(ParametricPartKit.evenSlots(count: rows, in: y, gap: gapY).reversed())
        var frontParts: [ParametricPart] = []
        var handles: [ParametricPart] = []
        for rowSlot in rowSlots {
            for (columnIndex, columnSlot) in columnSlots.enumerated() {
                let number = frontParts.count + 1
                frontParts.append(c.part(component, .box, .panel, x: columnSlot, y: rowSlot, z: depths.frontZ,
                                     number: number))
                let handleOnRight = columnIndex % 2 == 0
                handles.append(handle(c, depths: depths, x: columnSlot, y: rowSlot, style: style,
                                      onRight: handleOnRight, number: number))
            }
        }
        return frontParts + handles
    }

    private static func handle(
        _ c: ParametricBuildContext,
        depths: ParametricCabinetDepths,
        x: ParametricSpan,
        y: ParametricSpan,
        style: HandleStyle,
        onRight: Bool,
        number: Int
    ) -> ParametricPart {
        let handleX: ParametricSpan
        let handleY: ParametricSpan
        switch style {
        case .vertical:
            let width: Double = c.length(0.015, maxShare: 0.15, of: x.length)
            let height: Double = c.length(0.30, maxShare: 0.3, of: y.length)
            let inset: Double = c.length(0.04, maxShare: 0.15, of: x.length)
            let edgeOffset: Double = inset + width / 2
            let centerX: Double = onRight ? x.upper - edgeOffset : x.lower + edgeOffset
            handleX = ParametricSpan(center: centerX, length: width)
            handleY = ParametricSpan(center: y.center, length: height)
        case .horizontal:
            let width: Double = c.length(0.14, maxShare: 0.4, of: x.length)
            let height: Double = c.length(0.015, maxShare: 0.2, of: y.length)
            let fromTop: Double = y.length * 0.3
            handleX = ParametricSpan(center: x.center, length: width)
            handleY = ParametricSpan(center: y.upper - fromTop, length: height)
        }
        return c.part(.handle, .roundedBox(cornerRadius: 0.004), .metal, x: handleX, y: handleY, z: depths.handleZ,
                      number: number)
    }
}
