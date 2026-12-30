import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("LayoutPlanOverlay")
struct LayoutPlanOverlayTests {
    typealias Support = LayoutUITestSupport

    /// 50 points per metre, plan origin at (10, 20) in the view.
    let transform = PlanLayout.ViewTransform(scale: 50, offset: CGPoint(x: 10, y: 20))

    private func isClose(_ a: CGPoint, _ b: CGPoint) -> Bool {
        PlanLayoutTestSupport.isClose(a, b)
    }

    @Test("corners, centre and front edge are the plan geometry mapped through the transform")
    func shapeGeometry() throws {
        let sofa = Support.sofa()
        let resolved = Support.resolved(1, item: sofa, at: PlanPoint(x: 2, z: 1), rotation: 30)

        let shapes = LayoutPlanOverlay.shapes(for: [resolved], transform: transform)
        let shape = try #require(shapes.first)

        let footprint = resolved.footprint
        #expect(shape.corners.count == 4)
        for (corner, expected) in zip(shape.corners, footprint.map(transform.viewPoint)) {
            #expect(isClose(corner, expected))
        }
        #expect(isClose(shape.center, transform.viewPoint(PlanPoint(x: 2, z: 1))))
        let edge = try #require(LayoutMath.frontEdge(of: footprint, front: .positiveZ))
        #expect(isClose(shape.frontStart, transform.viewPoint(edge.start)))
        #expect(isClose(shape.frontEnd, transform.viewPoint(edge.end)))
        #expect(shape.id == RoomTestIDs.id(1))
        #expect(shape.itemID == sofa.id)
        #expect(shape.label == "Sofa")
        #expect(shape.color == sofa.color)
    }

    @Test("the front edge follows the item's front side")
    func frontSide() throws {
        let sofa = Support.sofa(front: .negativeX)
        let resolved = Support.resolved(1, item: sofa, at: .zero)
        let shape = try #require(LayoutPlanOverlay.shapes(for: [resolved], transform: transform).first)
        // Unrotated, −X is the left short side: x = −1 m, z from −0.45 to +0.45.
        #expect(isClose(shape.frontStart, transform.viewPoint(PlanPoint(x: -1, z: -0.45))))
        #expect(isClose(shape.frontEnd, transform.viewPoint(PlanPoint(x: -1, z: 0.45))))
    }

    @Test("label room runs along the longer side, in points")
    func labelMetrics() throws {
        let sofa = Support.sofa()
        let shape = try #require(
            LayoutPlanOverlay.shapes(for: [Support.resolved(1, item: sofa, at: .zero)], transform: transform).first
        )
        #expect(Support.isClose(shape.labelLength, 100))
        #expect(Support.isClose(shape.labelThickness, 45))
        #expect(Support.isClose(shape.labelAngle, 0))
    }

    @Test("a deep item labels along its depth axis and stays upright", arguments: [0.0, 90.0, 180.0, 250.0])
    func labelUpright(rotation: Double) throws {
        let wardrobe = FurnitureTestSupport.item(name: "Tall", widthCm: 50, depthCm: 200, heightCm: 200)
        let resolved = Support.resolved(1, item: wardrobe, at: .zero, rotation: rotation)
        let shape = try #require(LayoutPlanOverlay.shapes(for: [resolved], transform: transform).first)
        #expect(shape.labelAngle >= -Double.pi / 2 - 1e-9)
        #expect(shape.labelAngle <= Double.pi / 2 + 1e-9)
        #expect(Support.isClose(shape.labelLength, 100))
        #expect(Support.isClose(shape.labelThickness, 25))
        // The label line is parallel to the depth axis (sin/cos of the angle match up to sign).
        let axis = PlanGeometry.depthAxis(rotationRadians: rotation * .pi / 180)
        let cross = axis.x * sin(shape.labelAngle) - axis.z * cos(shape.labelAngle)
        #expect(abs(cross) < 1e-9)
    }

    @Test("only the selected placement is marked, and drawing order is kept")
    func selectionAndOrder() {
        let sofa = Support.sofa()
        let table = Support.table()
        let placements = [
            Support.resolved(1, item: sofa, at: .zero),
            Support.resolved(2, item: table, at: PlanPoint(x: 1, z: 1)),
        ]
        let shapes = LayoutPlanOverlay.shapes(for: placements, transform: transform, selectedID: RoomTestIDs.id(2))
        #expect(shapes.map(\.id) == [RoomTestIDs.id(1), RoomTestIDs.id(2)])
        #expect(shapes.map(\.isSelected) == [false, true])
        #expect(LayoutPlanOverlay.shapes(for: placements, transform: transform).allSatisfy { !$0.isSelected })
    }

    @Test("placements with unusable geometry are left out")
    func unusableLeftOut() {
        let sofa = Support.sofa()
        var flat = Support.table()
        flat.depthCm = 0
        let placements = [
            Support.resolved(1, item: sofa, at: PlanPoint(x: .nan, z: 0)),
            Support.resolved(2, item: sofa, at: .zero, rotation: .infinity),
            Support.resolved(3, item: flat, at: .zero),
            Support.resolved(4, item: sofa, at: .zero),
        ]
        #expect(LayoutPlanOverlay.shapes(for: placements, transform: transform).map(\.id) == [RoomTestIDs.id(4)])
        #expect(LayoutPlanOverlay.shapes(for: [], transform: transform).isEmpty)
    }

    @Test("shapes land where the floor plan of a fitted layout draws the same box")
    func matchesPlanLayoutObjects() throws {
        // A scanned sofa and a placed sofa with the same pose must overlap exactly.
        let plan = FloorPlan.roomTestStudio()
        let layout = PlanLayout.make(
            plan: plan, size: PlanLayoutTestSupport.phoneSize, unit: .cm, locale: Support.posix
        )
        let planTransform = try #require(layout.transform)
        let scanned = try #require(layout.objects.first)
        let item = FurnitureTestSupport.item(name: "Sofa", widthCm: 200, depthCm: 90, heightCm: 80)
        let resolved = ResolvedPlacement(
            placement: FurniturePlacement(itemID: item.id, position: PlanPoint(x: 2, z: 2.5)),
            item: item
        )
        let shape = try #require(LayoutPlanOverlay.shapes(for: [resolved], transform: planTransform).first)
        for (corner, expected) in zip(shape.corners, scanned.corners) {
            #expect(isClose(corner, expected))
        }
        #expect(Support.isClose(shape.labelAngle, scanned.labelAngle))
    }
}
