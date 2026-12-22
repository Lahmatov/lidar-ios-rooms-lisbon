import Foundation
import Testing
@testable import ScanSpaceKit

private func scene3DAppearanceID(_ value: UInt8) -> UUID {
    UUID(uuid: (value, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}

private let scene3DAppearanceRed = FurnitureColor(red: 0.8, green: 0.1, blue: 0.1)

@Suite("Scene3DAppearance")
struct Scene3DAppearanceTests {
    @Test("walls and floors use their defaults when there is no override")
    func defaultsWithoutOverrides() {
        let appearance = Scene3DAppearance.standard
        #expect(appearance.overrides.isEmpty)
        #expect(appearance.finish(for: .wall(scene3DAppearanceID(1))) == appearance.wallDefault)
        #expect(appearance.finish(for: .floor(scene3DAppearanceID(1))) == appearance.floorDefault)
    }

    @Test("an override applies to its own surface only")
    func overrideAppliesToOneSurface() {
        let finish = SurfaceFinish(color: scene3DAppearanceRed, roughness: 0.3)
        let appearance = Scene3DAppearance.standard.setting(finish, for: .wall(scene3DAppearanceID(1)))
        #expect(appearance.finish(for: .wall(scene3DAppearanceID(1))) == finish)
        #expect(appearance.finish(for: .wall(scene3DAppearanceID(2))) == appearance.wallDefault)
        // A floor with the same id is a different surface.
        #expect(appearance.finish(for: .floor(scene3DAppearanceID(1))) == appearance.floorDefault)
    }

    @Test("setting returns a copy and leaves the original unchanged")
    func settingIsImmutable() {
        let original = Scene3DAppearance.standard
        let changed = original.setting(
            SurfaceFinish(color: scene3DAppearanceRed, roughness: 0.5), for: .floor(scene3DAppearanceID(3))
        )
        #expect(original.overrides.isEmpty)
        #expect(changed.overrides.count == 1)
        #expect(changed != original)
    }

    @Test("removing an override goes back to the default")
    func removingOverride() {
        let surface = PlanSurfaceRef.floor(scene3DAppearanceID(4))
        let appearance = Scene3DAppearance.standard
            .setting(SurfaceFinish(color: scene3DAppearanceRed, roughness: 0.2), for: surface)
            .removingOverride(for: surface)
        #expect(appearance == Scene3DAppearance.standard)
        #expect(appearance.finish(for: surface) == appearance.floorDefault)
    }

    @Test("roughness is clamped to 0...1", arguments: [
        (-0.5, 0.0), (0.0, 0.0), (0.42, 0.42), (1.0, 1.0), (3.0, 1.0),
    ])
    func roughnessClamped(input: Double, expected: Double) {
        #expect(SurfaceFinish(color: .neutral, roughness: input).roughness == expected)
    }

    @Test("a non-finite roughness becomes fully rough", arguments: [Double.nan, Double.infinity, -Double.infinity])
    func roughnessNonFinite(input: Double) {
        #expect(SurfaceFinish(color: .neutral, roughness: input).roughness == 1)
    }

    @Test("the standard defaults are distinct and in range")
    func standardDefaultsInRange() {
        let appearance = Scene3DAppearance.standard
        let finishes = [appearance.wallDefault, appearance.floorDefault, appearance.doorDefault, appearance.objectDefault]
        #expect(Set(finishes).count == finishes.count)
        for finish in finishes {
            #expect((0...1).contains(finish.roughness))
        }
    }
}
