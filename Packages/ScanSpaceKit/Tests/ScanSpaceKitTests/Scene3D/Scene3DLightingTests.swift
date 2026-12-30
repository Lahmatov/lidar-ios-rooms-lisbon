import Foundation
import simd
import Testing
@testable import ScanSpaceKit

@Suite("Scene3DLighting")
struct Scene3DLightingTests {
    private let up = SIMD3<Double>(0, 1, 0)

    @Test("no upward surface receives more light than white can show")
    func whiteIsNotClipped() {
        let light = Scene3DLighting.standard.light(onSurfaceFacing: up, isInKeyLight: true)
        #expect(light <= 1.0)
        #expect(light >= 0.9, "Colours would look dull: \(light)")
    }

    @Test("shadows and side faces stay visibly darker than the lit top")
    func shadowsStayVisible() {
        let lighting = Scene3DLighting.standard
        let top = lighting.light(onSurfaceFacing: up, isInKeyLight: true)
        let shaded = lighting.light(onSurfaceFacing: up, isInKeyLight: false)
        let front = lighting.light(onSurfaceFacing: SIMD3<Double>(0, 0, 1), isInKeyLight: true)
        #expect(top - shaded >= 0.3)
        #expect(top - front >= 0.1)
    }

    @Test("a surface turned away from the key light only gets the fill")
    func turnedAway() {
        let lighting = Scene3DLighting.standard
        let below = lighting.light(onSurfaceFacing: SIMD3<Double>(0, -1, 0), isInKeyLight: true)
        let fill = lighting.light(onSurfaceFacing: up, isInKeyLight: false)
        #expect(below == fill)
    }
}
