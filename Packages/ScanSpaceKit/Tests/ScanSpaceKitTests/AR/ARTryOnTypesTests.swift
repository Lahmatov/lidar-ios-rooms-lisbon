import Foundation
import Testing
import simd
@testable import ScanSpaceKit

@Suite("AR try-on value types")
struct ARTryOnTypesTests {
    typealias Options = ARTryOnSessionOptions

    @Test(arguments: [true, false], ARThermalLevel.allCases)
    func withoutLiDAREverythingIsReduced(wantsOcclusion: Bool, thermal: ARThermalLevel) {
        let options = Options.effective(
            wantsOcclusion: wantsOcclusion, supportsSceneReconstruction: false, thermal: thermal
        )

        #expect(options == .reduced)
    }

    @Test(arguments: [ARThermalLevel.serious, ARThermalLevel.critical])
    func heatReducesTheEffects(thermal: ARThermalLevel) {
        let options = Options.effective(wantsOcclusion: true, supportsSceneReconstruction: true, thermal: thermal)

        #expect(options == .reduced)
    }

    @Test(arguments: [ARThermalLevel.nominal, ARThermalLevel.fair])
    func aCoolLiDARDeviceFollowsTheSwitch(thermal: ARThermalLevel) {
        let on = Options.effective(wantsOcclusion: true, supportsSceneReconstruction: true, thermal: thermal)
        let off = Options.effective(wantsOcclusion: false, supportsSceneReconstruction: true, thermal: thermal)

        #expect(on == .full)
        #expect(off == .reduced)
    }

    @Test func thermalLevelsAreOrdered() {
        #expect(ARThermalLevel.allCases == ARThermalLevel.allCases.sorted())
        #expect(ARThermalLevel.nominal < ARThermalLevel.fair)
        #expect(ARThermalLevel.serious < ARThermalLevel.critical)
        #expect(!ARThermalLevel.fair.reducesEffects)
        #expect(ARThermalLevel.serious.reducesEffects)
    }

    @Test func onlyNormalTrackingNeedsNoAdvice() {
        #expect(ARTrackingQuality.normal.coachingText == nil)
        var others: [ARTrackingQuality] = ARTrackingLimitation.allCases.map { .limited($0) }
        others.append(.notAvailable)
        for quality in others {
            let text = quality.coachingText ?? ""
            #expect(!text.isEmpty)
        }
    }

    @Test func itemFromASolidStandsWhereTheSharedMappingPutsIt() {
        let solid = FurniturePose3DTests.solid(centerY: 0.45, height: 0.9)
        let alignment = FurniturePose3DTests.quarter

        let item = ARTryOnItem(solid: solid, alignment: alignment, isMovable: false, name: "Sofa")

        #expect(item.pose == FurniturePose3D(solid: solid).inWorld(alignment))
        #expect(item.id == solid.id)
        #expect(item.itemID == solid.itemID)
        #expect(item.size == solid.size)
        #expect(!item.isMovable)
        #expect(item.name == "Sofa")
    }

    @Test func itemFromACatalogItemHasTrueSize() throws {
        let catalogItem = FurnitureTestSupport.item(name: "Sofa", widthCm: 200, depthCm: 90, heightCm: 80)
        let pose = FurniturePose3D(position: SIMD3<Double>(1, -1, 2), yawRadians: 0.5)

        let made = ARTryOnItem(item: catalogItem, id: RoomTestIDs.id(5), pose: pose)

        let item = try #require(made)
        let sizeMatches = ARTestMath.isClose(item.size, SIMD3<Double>(2, 0.8, 0.9))
        #expect(sizeMatches)
        #expect(item.id == RoomTestIDs.id(5))
        #expect(item.itemID == catalogItem.id)
        #expect(item.pose == pose)
        #expect(item.isMovable)
    }

    @Test func itemIsRefusedForABadPoseOrSize() {
        let catalogItem = FurnitureTestSupport.item()
        let badPose = FurniturePose3D(position: SIMD3<Double>(Double.nan, 0, 0), yawRadians: 0)
        var flat = catalogItem
        flat.heightCm = 0
        let pose = FurniturePose3D(position: SIMD3<Double>(0, 0, 0), yawRadians: 0)

        let fromBadPose = ARTryOnItem(item: catalogItem, id: RoomTestIDs.id(1), pose: badPose)
        let fromFlatItem = ARTryOnItem(item: flat, id: RoomTestIDs.id(1), pose: pose)

        #expect(fromBadPose == nil)
        #expect(fromFlatItem == nil)
    }
}
