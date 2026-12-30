import Foundation
import simd

/// Appliances (fridges, washing machines, ovens) and bathroom fixtures (washbasins,
/// toilets, bathtubs). The front is at +Z.
enum ParametricFixtureBuilder {
    /// Appliances taller than this (metres) are fridges with two doors.
    static let tallApplianceHeight: Double = 1.2
    static let washerKeywords = ["washing machine", "washer", "dryer", "tumble dryer"]
    static let toiletKeywords = ["toilet", "wc"]
    static let bathtubKeywords = ["bathtub", "bath", "tub"]

    // MARK: Appliances

    /// Body, a control strip (`screen`) at the top of the front, a kick plinth and either
    /// a round glass door (washers and dryers) or one or two flat doors with handles.
    static func appliance(_ c: ParametricBuildContext) -> [ParametricPart] {
        let depths = ParametricCabinetDepths(c)
        let plinth: Double = c.length(0.04, maxShare: 0.06, of: c.height)
        let strip: Double = c.length(0.08, maxShare: 0.12, of: c.height)
        let stripY = ParametricSpan(from: c.height - strip, to: c.height)
        let doorY = ParametricSpan(from: plinth, to: stripY.lower)
        var parts: [ParametricPart] = [
            c.part(.body, .roundedBox(cornerRadius: 0.01), .panel, x: c.xSpan, y: c.ySpan, z: depths.bodyZ),
            ParametricStorageBuilder.plinthPart(c, depths: depths, height: plinth),
            c.part(.screen, .box, .screen, x: c.xSpan.inset(by: c.length(0.02, maxShare: 0.1, of: c.width)),
                   y: stripY.inset(by: c.length(0.01, maxShare: 0.2, of: strip)), z: depths.frontZ),
        ]
        if c.mentions(washerKeywords) {
            parts += roundDoor(c, depths: depths, doorY: doorY)
            return parts
        }
        let rows = c.height > tallApplianceHeight ? 2 : 1
        parts += ParametricStorageBuilder.fronts(
            c, depths: depths, x: c.xSpan, y: doorY, columns: 1, rows: rows, component: .door, style: .vertical
        )
        return parts
    }

    /// A round glass door on a flat front panel; the door is a cylinder tilted to face +Z.
    private static func roundDoor(
        _ c: ParametricBuildContext,
        depths: ParametricCabinetDepths,
        doorY: ParametricSpan
    ) -> [ParametricPart] {
        let diameter: Double = c.length(0.40, maxShare: 0.8, of: Swift.min(c.width, doorY.length))
        let thickness = depths.handleZ.length
        let center = SIMD3<Double>(0, doorY.center, depths.handleZ.center)
        let panel = c.part(.door, .box, .panel, x: c.xSpan, y: doorY, z: depths.frontZ, number: 1)
        // Pitch π/2 turns the cylinder's axis from +Y to +Z.
        let glass = c.part(.door, .cylinder, .glass, center: center,
                           size: SIMD3<Double>(diameter, thickness, diameter), number: 2, pitch: Double.pi / 2)
        return [panel, glass]
    }

    // MARK: Bathroom

    static func bathroomFixture(_ c: ParametricBuildContext) -> [ParametricPart] {
        if c.mentions(toiletKeywords) { return toilet(c) }
        if c.mentions(bathtubKeywords) { return bathtub(c) }
        return washbasin(c)
    }

    /// A ceramic body (vanity or pedestal) with a basin slab on top and a tap at the back.
    private static func washbasin(_ c: ParametricBuildContext) -> [ParametricPart] {
        let basinHeight: Double = c.length(0.15, maxShare: 0.3, of: c.height)
        let basinBottom: Double = c.height - basinHeight
        let bodyInset: Double = c.length(0.03, maxShare: 0.1, of: c.footprintSide)
        let tapSide: Double = c.length(0.03, maxShare: 0.1, of: c.footprintSide)
        let tapHeight: Double = c.length(0.10, maxShare: 0.15, of: c.height)
        let basinTop: Double = c.height - tapHeight
        let backInset: Double = c.length(0.02, maxShare: 0.1, of: c.depth)
        let tapZ: Double = -c.halfDepth + backInset + tapSide / 2
        return [
            c.part(.body, .roundedBox(cornerRadius: 0.02), .ceramic, x: c.xSpan.inset(by: bodyInset),
                   y: ParametricSpan(from: 0, to: basinBottom), z: c.zSpan.inset(by: bodyInset)),
            c.part(.basin, .roundedBox(cornerRadius: 0.04), .ceramic, x: c.xSpan,
                   y: ParametricSpan(from: basinBottom, to: basinTop), z: c.zSpan),
            c.part(.knob, .cylinder, .metal, center: SIMD3<Double>(0, basinTop + tapHeight / 2, tapZ),
                   size: SIMD3<Double>(tapSide, tapHeight, tapSide), number: 1),
        ]
    }

    /// A cistern at the back (`body`), a pedestal (`base`) and a bowl (`basin`) with a seat.
    private static func toilet(_ c: ParametricBuildContext) -> [ParametricPart] {
        let cisternDepth: Double = c.length(0.18, maxShare: 0.35, of: c.depth)
        let seatTop: Double = c.length(0.42, maxShare: 0.6, of: c.height)
        let seatThickness: Double = c.length(0.03, maxShare: 0.1, of: seatTop)
        let bowlTop: Double = seatTop - seatThickness
        let bowlHeight: Double = c.length(0.18, maxShare: 0.5, of: bowlTop)
        let bowlBottom: Double = bowlTop - bowlHeight
        let bowlZ = ParametricSpan(from: -c.halfDepth + cisternDepth, to: c.halfDepth)
        let pedestalWidth: Double = c.width * 0.6
        let pedestalZ = bowlZ.inset(by: bowlZ.length * 0.15)
        return [
            c.part(.body, .roundedBox(cornerRadius: 0.02), .ceramic, x: c.xSpan, y: c.ySpan,
                   z: ParametricSpan(start: -c.halfDepth, length: cisternDepth)),
            c.part(.base, .roundedBox(cornerRadius: 0.03), .ceramic, x: ParametricSpan(center: 0, length: pedestalWidth),
                   y: ParametricSpan(from: 0, to: bowlBottom), z: pedestalZ),
            c.part(.basin, .ellipsoid, .ceramic, x: c.xSpan, y: ParametricSpan(from: bowlBottom, to: bowlTop), z: bowlZ),
            c.part(.seat, .ellipsoid, .plastic, x: c.xSpan.inset(by: c.width * 0.05),
                   y: ParametricSpan(from: bowlTop, to: seatTop), z: bowlZ.inset(by: bowlZ.length * 0.03)),
        ]
    }

    /// An outer tub (`body`) with a slightly lower inner basin and a tap.
    private static func bathtub(_ c: ParametricBuildContext) -> [ParametricPart] {
        let rim: Double = c.length(0.06, maxShare: 0.1, of: c.footprintSide)
        let dip: Double = c.length(0.02, maxShare: 0.1, of: c.height)
        let tapSide: Double = c.length(0.03, maxShare: 0.1, of: c.footprintSide)
        let tapHeight: Double = c.length(0.06, maxShare: 0.1, of: c.height)
        let bodyTop: Double = c.height - tapHeight
        let tapX: Double = -c.halfWidth + rim / 2
        return [
            c.part(.body, .roundedBox(cornerRadius: 0.04), .ceramic, x: c.xSpan,
                   y: ParametricSpan(from: 0, to: bodyTop - dip), z: c.zSpan),
            c.part(.basin, .roundedBox(cornerRadius: 0.08), .ceramic, x: c.xSpan.inset(by: rim),
                   y: ParametricSpan(from: bodyTop - dip, to: bodyTop), z: c.zSpan.inset(by: rim)),
            c.part(.knob, .cylinder, .metal, center: SIMD3<Double>(tapX, bodyTop + tapHeight / 2, 0),
                   size: SIMD3<Double>(tapSide, tapHeight, tapSide), number: 1),
        ]
    }
}
