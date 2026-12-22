import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutSolidBuilder")
struct LayoutSolidBuilderTests {
    typealias Support = LayoutUITestSupport

    @Test("a placement becomes a floor-standing box of the item's size in metres")
    func solidGeometry() throws {
        let sofa = Support.sofa()
        let resolved = Support.resolved(1, item: sofa, at: PlanPoint(x: 2, z: -1), rotation: 90)

        let solid = try #require(LayoutSolidBuilder.solids(for: [resolved]).first)

        #expect(solid.id == RoomTestIDs.id(1))
        #expect(solid.itemID == sofa.id)
        #expect(Support.isClose(solid.center.x, 2))
        #expect(Support.isClose(solid.center.y, 0.4))
        #expect(Support.isClose(solid.center.z, -1))
        #expect(Support.isClose(solid.size.x, 2))
        #expect(Support.isClose(solid.size.y, 0.8))
        #expect(Support.isClose(solid.size.z, 0.9))
        #expect(Support.isClose(solid.rotationRadians, Double.pi / 2))
        #expect(solid.color == sofa.color)
        #expect(solid.modelPath == nil)
    }

    @Test("the model path is passed through for the 3D view")
    func modelPath() throws {
        let item = FurnitureTestSupport.item(modelPath: "abc/model.usdz")
        let solid = try #require(LayoutSolidBuilder.solids(for: [Support.resolved(1, item: item, at: .zero)]).first)
        #expect(solid.modelPath == "abc/model.usdz")
    }

    @Test("solids use the same rotation convention as scanned objects")
    func matchesPlanSolids() throws {
        let object = FloorPlan.ExistingObject(
            category: PlanObjectCategory.sofa, center: PlanPoint(x: 1, z: 2), width: 2, depth: 0.9, height: 0.8,
            rotationDegrees: 30
        )
        let shell = PlanSolidBuilder.makeShell(for: FloorPlan(objects: [object]))
        let scanned = try #require(shell.solids.first { $0.kind == .object })
        let resolved = Support.resolved(1, item: Support.sofa(), at: PlanPoint(x: 1, z: 2), rotation: 30)
        let placed = try #require(LayoutSolidBuilder.solids(for: [resolved]).first)
        #expect(Support.isClose(placed.rotationRadians, scanned.rotationRadians))
        #expect(Support.isClose(placed.center.x, scanned.center.x))
        #expect(Support.isClose(placed.center.z, scanned.center.z))
    }

    @Test("placements with unusable geometry are left out, the rest keep their order")
    func unusableLeftOut() {
        let sofa = Support.sofa()
        let table = Support.table()
        var flat = Support.table()
        flat.heightCm = 0
        let placements = [
            Support.resolved(1, item: table, at: .zero),
            Support.resolved(2, item: sofa, at: PlanPoint(x: 0, z: .infinity)),
            Support.resolved(3, item: flat, at: .zero),
            Support.resolved(4, item: sofa, at: .zero, rotation: .nan),
            Support.resolved(5, item: sofa, at: .zero),
        ]
        #expect(LayoutSolidBuilder.solids(for: placements).map(\.id) == [RoomTestIDs.id(1), RoomTestIDs.id(5)])
        #expect(LayoutSolidBuilder.solids(for: []).isEmpty)
    }

    // MARK: Standing on another item

    @Test("a television on a TV unit stands on its top, beside it on the floor", arguments: [(1.0, 0.5), (3.0, 0.0)])
    func televisionStandsOnItsUnit(televisionX: Double, expectedBase: Double) throws {
        let unit = FurnitureTestSupport.item(name: "Unit", category: .tvUnit, widthCm: 160, depthCm: 40, heightCm: 50)
        let television = FurnitureTestSupport.item(
            name: "TV", category: .television, widthCm: 120, depthCm: 6, heightCm: 70
        )
        let placements = [
            Support.resolved(1, item: television, at: PlanPoint(x: televisionX, z: 2)),
            Support.resolved(2, item: unit, at: PlanPoint(x: 1, z: 2)),
        ]

        let solids = LayoutSolidBuilder.solids(for: placements)

        let shownTelevision = try #require(solids.first { $0.id == RoomTestIDs.id(1) })
        let shownUnit = try #require(solids.first { $0.id == RoomTestIDs.id(2) })
        #expect(Support.isClose(shownTelevision.baseElevation, expectedBase))
        #expect(Support.isClose(shownTelevision.center.y, expectedBase + 0.35))
        #expect(Support.isClose(shownUnit.baseElevation, 0))
    }

    @Test("only items that may stand on another one are raised")
    func otherItemsStayOnTheFloor() {
        let placements = [
            Support.resolved(1, item: Support.table(), at: .zero),
            Support.resolved(2, item: Support.sofa(), at: .zero),
        ]
        let bases = LayoutSolidBuilder.solids(for: placements).map(\.baseElevation)
        #expect(bases.count == 2)
        #expect(bases.allSatisfy { abs($0) < 1e-9 })
    }
}
