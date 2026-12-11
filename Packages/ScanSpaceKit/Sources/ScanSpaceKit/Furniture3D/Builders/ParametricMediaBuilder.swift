import Foundation
import simd

/// TV benches and televisions (screen facing +Z).
enum ParametricMediaBuilder {
    /// One TV bench front per this much width (metres).
    static let benchFrontWidth: Double = 0.6
    static let maximumBenchFronts = 6
    /// Bench bodies lower than this (metres) get drawers instead of doors.
    static let drawerBodyHeight: Double = 0.3
    /// Televisions at least this deep (metres) stand on a foot; thinner ones hang on the wall.
    static let standMinimumDepth: Double = 0.12

    /// A low body on short legs, with doors (or drawers when the body is low) and handles.
    static func tvBench(_ c: ParametricBuildContext) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let legHeight: Double = c.length(0.08, maxShare: 0.2, of: c.height)
        let bodyY = ParametricSpan(from: legHeight, to: c.height)
        let frontY = bodyY.inset(by: c.length(0.01, maxShare: 0.04, of: c.height))
        let count = ParametricPartKit.count(for: c.width, per: benchFrontWidth, in: 1...maximumBenchFronts)
        let useDrawers = bodyY.length < drawerBodyHeight
        let component: ParametricComponent = useDrawers ? .drawer : .door
        let style: ParametricStorageBuilder.HandleStyle = useDrawers ? .horizontal : .vertical
        let legSide: Double = c.length(0.04, maxShare: 0.1, of: c.footprintSide)
        let legInset: Double = c.length(0.03, maxShare: 0.05, of: c.footprintSide)
        return [ParametricStorageBuilder.body(c, depths: depths, y: bodyY)]
            + ParametricStorageBuilder.fronts(
                c, depths: depths, x: c.xSpan, y: frontY, columns: count, rows: 1, component: component, style: style
            )
            + ParametricTableBuilder.cornerLegs(
                c, side: legSide, inset: legInset, height: legHeight, primitive: .cylinder, role: .metal
            )
    }

    /// A thin screen in a frame, on a foot and neck (`stand.1`, `stand.2`) unless the item is
    /// too thin to stand.
    static func television(_ c: ParametricBuildContext) -> [ParametricPart] {
        let hasStand = c.depth >= standMinimumDepth
        let frameDepth: Double = c.length(0.05, maxShare: 0.5, of: c.depth)
        let screenDepth: Double = c.length(0.005, maxShare: 0.2, of: frameDepth)
        let standHeight: Double = hasStand ? c.length(0.08, maxShare: 0.15, of: c.height) : 0
        let frameZ = ParametricSpan(center: 0, length: frameDepth)
        let panelY = ParametricSpan(from: standHeight, to: c.height)
        let bezel: Double = c.length(0.01, maxShare: 0.05, of: Swift.min(c.width, panelY.length))
        var parts: [ParametricPart] = [
            c.part(.frame, .roundedBox(cornerRadius: 0.005), .plastic, x: c.xSpan, y: panelY, z: frameZ),
            c.part(.screen, .box, .screen, x: c.xSpan.inset(by: bezel), y: panelY.inset(by: bezel),
                   z: ParametricSpan(start: frameZ.upper, length: screenDepth)),
        ]
        guard hasStand else { return parts }
        let footWidth: Double = c.length(0.40, maxShare: 0.5, of: c.width)
        let footDepth: Double = c.length(0.22, maxShare: 0.9, of: c.depth)
        let footHeight: Double = c.length(0.02, maxShare: 0.3, of: standHeight)
        let neckWidth: Double = c.length(0.06, maxShare: 0.2, of: c.width)
        let neckDepth: Double = c.length(0.03, maxShare: 0.5, of: frameDepth)
        parts.append(c.part(.stand, .roundedBox(cornerRadius: 0.01), .plastic,
                            x: ParametricSpan(center: 0, length: footWidth),
                            y: ParametricSpan(from: 0, to: footHeight),
                            z: ParametricSpan(center: 0, length: footDepth), number: 1))
        parts.append(c.part(.stand, .box, .plastic,
                            x: ParametricSpan(center: 0, length: neckWidth),
                            y: ParametricSpan(from: footHeight, to: standHeight),
                            z: ParametricSpan(center: 0, length: neckDepth), number: 2))
        return parts
    }
}
