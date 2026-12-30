import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanLayout geometry")
struct PlanLayoutTests {
    private typealias Support = PlanLayoutTestSupport
    private typealias Transform = PlanLayout.ViewTransform

    // MARK: Fit transform

    @Test("a wide plan in a tall view is limited by its width and centred vertically")
    func fitWidePlanInTallView() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 10, maxZ: 2)

        let transform = try #require(Transform.fit(bounds: bounds, in: CGSize(width: 300, height: 600), padding: 20))

        #expect(Support.isClose(transform.scale, 26))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 5, z: 1)), CGPoint(x: 150, y: 300)))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 0, z: 0)), CGPoint(x: 20, y: 274)))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 10, z: 2)), CGPoint(x: 280, y: 326)))
    }

    @Test("a tall plan in a wide view is limited by its depth and centred horizontally")
    func fitTallPlanInWideView() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 2, maxZ: 10)

        let transform = try #require(Transform.fit(bounds: bounds, in: CGSize(width: 600, height: 300), padding: 20))

        #expect(Support.isClose(transform.scale, 26))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 1, z: 5)), CGPoint(x: 300, y: 150)))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 0, z: 0)), CGPoint(x: 274, y: 20)))
    }

    @Test("every corner of the bounds lands inside the padded rectangle")
    func fitRespectsPadding() throws {
        let bounds = PlanBounds(minX: -3, minZ: 2, maxX: 5, maxZ: 9)
        let size = CGSize(width: 390, height: 600)
        let padding = 32.0

        let transform = try #require(Transform.fit(bounds: bounds, in: size, padding: padding))

        let corners = [
            PlanPoint(x: bounds.minX, z: bounds.minZ), PlanPoint(x: bounds.maxX, z: bounds.minZ),
            PlanPoint(x: bounds.maxX, z: bounds.maxZ), PlanPoint(x: bounds.minX, z: bounds.maxZ),
        ]
        for corner in corners.map(transform.viewPoint) {
            #expect(Double(corner.x) >= padding - Support.tolerance)
            #expect(Double(corner.x) <= Double(size.width) - padding + Support.tolerance)
            #expect(Double(corner.y) >= padding - Support.tolerance)
            #expect(Double(corner.y) <= Double(size.height) - padding + Support.tolerance)
        }
    }

    @Test("z grows downwards on screen and x to the right (no flip)")
    func fitKeepsAxes() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 3)
        let transform = try #require(Transform.fit(bounds: bounds, in: Support.phoneSize, padding: 10))

        let origin = transform.viewPoint(PlanPoint(x: 0, z: 0))
        let south = transform.viewPoint(PlanPoint(x: 0, z: 1))
        let east = transform.viewPoint(PlanPoint(x: 1, z: 0))

        #expect(south.y > origin.y)
        #expect(Support.isClose(Double(south.x), Double(origin.x)))
        #expect(east.x > origin.x)
        #expect(Support.isClose(Double(east.y), Double(origin.y)))
    }

    @Test("planPoint is the inverse of viewPoint and length scales metres")
    func planPointInvertsViewPoint() throws {
        let bounds = PlanBounds(minX: -1, minZ: -2, maxX: 7, maxZ: 4)
        let transform = try #require(Transform.fit(bounds: bounds, in: Support.phoneSize, padding: 16))
        let point = PlanPoint(x: 2.345, z: -1.25)

        let roundTrip = transform.planPoint(transform.viewPoint(point))

        #expect(Support.isClose(roundTrip, point, tolerance: 1e-9))
        #expect(Support.isClose(transform.length(2), 2 * transform.scale))
    }

    @Test(
        "unusable view sizes give no transform",
        arguments: [
            CGSize.zero,
            CGSize(width: 0, height: 300),
            CGSize(width: 300, height: -1),
            CGSize(width: Double.infinity, height: 300),
            CGSize(width: Double.nan, height: 300),
        ]
    )
    func fitRejectsUnusableSizes(size: CGSize) {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 3)

        #expect(Transform.fit(bounds: bounds, in: size, padding: 10) == nil)
    }

    @Test("non-finite bounds and a single point give no transform")
    func fitRejectsUnusableBounds() {
        let size = Support.phoneSize

        #expect(Transform.fit(bounds: PlanBounds(minX: 0, minZ: 0, maxX: .infinity, maxZ: 3), in: size, padding: 10) == nil)
        #expect(Transform.fit(bounds: PlanBounds(minX: .nan, minZ: 0, maxX: 4, maxZ: 3), in: size, padding: 10) == nil)
        #expect(Transform.fit(bounds: PlanBounds(minX: 1, minZ: 1, maxX: 1, maxZ: 1), in: size, padding: 10) == nil)
    }

    @Test("a single wall (zero depth) still fits and is centred")
    func fitDegenerateBounds() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 0)

        let transform = try #require(Transform.fit(bounds: bounds, in: CGSize(width: 400, height: 300), padding: 20))

        #expect(Support.isClose(transform.scale, 90))
        #expect(Support.isClose(transform.viewPoint(PlanPoint(x: 2, z: 0)), CGPoint(x: 200, y: 150)))
    }

    @Test("padding larger than a tiny view is reduced so the plan stays visible")
    func fitShrinksPaddingForTinyViews() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 4, maxZ: 3)
        let size = CGSize(width: 40, height: 40)

        let transform = try #require(Transform.fit(bounds: bounds, in: size, padding: 32))

        #expect(transform.scale > 0)
        for corner in [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 3)].map(transform.viewPoint) {
            #expect((0...40).contains(Double(corner.x)))
            #expect((0...40).contains(Double(corner.y)))
        }
    }

    // MARK: Empty layouts

    @Test("an empty plan gives an empty layout")
    func emptyPlan() {
        let layout = Support.layout(.empty)

        #expect(layout.isEmpty)
        #expect(layout.transform == nil)
        #expect(layout.dimensionLabels.isEmpty)
    }

    @Test("a zero-size view gives an empty layout")
    func zeroSize() {
        let layout = Support.layout(.roomTestStudio(), size: .zero)

        #expect(layout.isEmpty)
        #expect(layout.walls.isEmpty)
        #expect(layout.rooms.isEmpty)
    }

    @Test("the studio fills a phone-sized view")
    func studioLayoutContents() {
        let layout = Support.layout(.roomTestStudio())

        #expect(!layout.isEmpty)
        #expect(layout.rooms.count == 1)
        #expect(layout.walls.count == 4)
        #expect(layout.doors.count == 1)
        #expect(layout.windows.count == 1)
        #expect(layout.openings.isEmpty)
        #expect(layout.objects.count == 1)
    }

    // MARK: Walls

    @Test("an axis-aligned wall becomes a quad extended by half its thickness at both ends")
    func axisAlignedWallQuad() throws {
        let plan = Support.planWithWalls([
            Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), thickness: 0.2),
        ])

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let wall = try #require(layout.walls.first)

        #expect(wall.id == RoomTestIDs.id(1))
        #expect(Support.hasCorners(
            wall.corners,
            [PlanPoint(x: -0.1, z: -0.1), PlanPoint(x: 4.1, z: -0.1), PlanPoint(x: 4.1, z: 0.1), PlanPoint(x: -0.1, z: 0.1)],
            transform: transform
        ))
    }

    @Test("a 45-degree wall becomes a rotated quad")
    func diagonalWallQuad() throws {
        let plan = Support.planWithWalls([
            Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 1, z: 1), thickness: 0.2),
        ])
        let diagonal = 0.1 * 2.0.squareRoot()

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let wall = try #require(layout.walls.first)

        #expect(Support.hasCorners(
            wall.corners,
            [
                PlanPoint(x: 0, z: -diagonal), PlanPoint(x: 1 + diagonal, z: 1),
                PlanPoint(x: 1, z: 1 + diagonal), PlanPoint(x: -diagonal, z: 0),
            ],
            transform: transform
        ))
    }

    @Test("zero-length walls are skipped")
    func zeroLengthWall() {
        let plan = Support.planWithWalls([
            Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0)),
            Support.wall(2, from: PlanPoint(x: 1, z: 1), to: PlanPoint(x: 1, z: 1)),
        ])

        let layout = Support.layout(plan)

        #expect(layout.walls.map(\.id) == [RoomTestIDs.id(1)])
    }

    @Test("a wall without a usable thickness is drawn with the default thickness")
    func invalidThickness() throws {
        let plan = Support.planWithWalls([
            Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0), thickness: -1),
        ])
        let half = FloorPlanMapper.defaultWallThickness / 2

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let wall = try #require(layout.walls.first)

        #expect(Support.hasCorners(
            wall.corners,
            [
                PlanPoint(x: -half, z: -half), PlanPoint(x: 4 + half, z: -half),
                PlanPoint(x: 4 + half, z: half), PlanPoint(x: -half, z: half),
            ],
            transform: transform
        ))
    }

    // MARK: Doors

    @Test(
        "door arc for every hinge and side",
        arguments: DoorSwing.Hinge.allCases, DoorSwing.Side.allCases
    )
    func doorArc(hinge: DoorSwing.Hinge, side: DoorSwing.Side) throws {
        // Door from (0, 0) to (1, 0): start→end is +x, so .left is −z and .right is +z.
        let plan = Support.planWithDoor(swing: DoorSwing(hinge: hinge, side: side))
        let hingePoint = hinge == .start ? PlanPoint(x: 0, z: 0) : PlanPoint(x: 1, z: 0)
        let closedTip = hinge == .start ? PlanPoint(x: 1, z: 0) : PlanPoint(x: 0, z: 0)
        let normal = side == .left ? PlanPoint(x: 0, z: -1) : PlanPoint(x: 0, z: 1)
        let openTip = hingePoint + normal
        let closedDirection = closedTip - hingePoint
        let halfway = hingePoint + (closedDirection + normal) * (1 / 2.0.squareRoot())

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let door = try #require(layout.doors.first)
        let arc = try #require(door.arc)
        let (sweep, midAngle) = Support.sweep(of: arc)

        #expect(Support.isClose(door.leafStart, transform.viewPoint(hingePoint)))
        #expect(Support.isClose(door.leafEnd, transform.viewPoint(openTip)))
        #expect(Support.isClose(arc.center, transform.viewPoint(hingePoint)))
        #expect(Support.isClose(arc.radius, transform.length(1)))
        #expect(Support.isClose(Support.point(onArc: arc, at: arc.startAngle), transform.viewPoint(closedTip)))
        #expect(Support.isClose(Support.point(onArc: arc, at: arc.endAngle), transform.viewPoint(openTip)))
        #expect(Support.isClose(sweep, .pi / 2, tolerance: 1e-9))
        #expect(Support.isClose(Support.point(onArc: arc, at: midAngle), transform.viewPoint(halfway)))
    }

    @Test("the studio door swings into the room")
    func studioDoorSwingsInward() throws {
        let layout = Support.layout(.roomTestStudio())
        let transform = try #require(layout.transform)
        let door = try #require(layout.doors.first)

        #expect(Support.isClose(transform.planPoint(door.leafEnd), PlanPoint(x: 0.5, z: 2.1)))
    }

    @Test("a door without a swing has a closed leaf and no arc")
    func doorWithoutSwing() throws {
        let layout = Support.layout(Support.planWithDoor(swing: nil))
        let transform = try #require(layout.transform)
        let door = try #require(layout.doors.first)

        #expect(door.arc == nil)
        #expect(Support.isClose(door.leafStart, transform.viewPoint(PlanPoint(x: 0, z: 0))))
        #expect(Support.isClose(door.leafEnd, transform.viewPoint(PlanPoint(x: 1, z: 0))))
    }

    @Test("the door gap covers the door's span and the full wall thickness")
    func doorGap() throws {
        let layout = Support.layout(Support.planWithDoor(swing: nil))
        let transform = try #require(layout.transform)
        let door = try #require(layout.doors.first)
        let gap = door.gap.map(transform.planPoint)

        #expect(gap.count == 4)
        #expect(gap.allSatisfy { Support.isClose($0.x, 0) || Support.isClose($0.x, 1) })
        #expect(gap.allSatisfy { abs($0.z) >= 0.1 - Support.tolerance && abs($0.z) < 0.15 })
    }

    // MARK: Windows and openings

    @Test("a window becomes a quad with its wall's thickness")
    func windowQuad() throws {
        let layout = Support.layout(.roomTestStudio())
        let transform = try #require(layout.transform)
        let window = try #require(layout.windows.first)

        #expect(window.id == RoomTestIDs.window)
        #expect(window.kind == .window)
        #expect(Support.hasCorners(
            window.corners,
            [PlanPoint(x: 1, z: -0.05), PlanPoint(x: 2.5, z: -0.05), PlanPoint(x: 2.5, z: 0.05), PlanPoint(x: 1, z: 0.05)],
            transform: transform
        ))
        #expect(Support.isClose(window.start, transform.viewPoint(PlanPoint(x: 1, z: 0))))
        #expect(Support.isClose(window.end, transform.viewPoint(PlanPoint(x: 2.5, z: 0))))
    }

    @Test("an opening becomes a quad; without a wall it uses the default thickness")
    func openingQuads() throws {
        let hostWall = Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 0, z: 4), thickness: 0.2)
        let hosted = FloorPlan.Opening(
            id: RoomTestIDs.id(2), wallID: hostWall.id,
            start: PlanPoint(x: 0, z: 1), end: PlanPoint(x: 0, z: 2), height: 2.1
        )
        let loose = FloorPlan.Opening(
            id: RoomTestIDs.id(3), wallID: nil,
            start: PlanPoint(x: 2, z: 3), end: PlanPoint(x: 3, z: 3), height: 2.1
        )
        let half = FloorPlanMapper.defaultWallThickness / 2

        let layout = Support.layout(FloorPlan(walls: [hostWall], openings: [hosted, loose]))
        let transform = try #require(layout.transform)

        #expect(layout.openings.count == 2)
        let first = try #require(layout.openings.first { $0.id == hosted.id })
        let second = try #require(layout.openings.first { $0.id == loose.id })
        #expect(first.kind == .opening)
        #expect(Support.hasCorners(
            first.corners,
            [PlanPoint(x: -0.1, z: 1), PlanPoint(x: 0.1, z: 1), PlanPoint(x: 0.1, z: 2), PlanPoint(x: -0.1, z: 2)],
            transform: transform
        ))
        #expect(Support.hasCorners(
            second.corners,
            [
                PlanPoint(x: 2, z: 3 - half), PlanPoint(x: 3, z: 3 - half),
                PlanPoint(x: 3, z: 3 + half), PlanPoint(x: 2, z: 3 + half),
            ],
            transform: transform
        ))
    }

    // MARK: Objects

    @Test("a rotated object's footprint, label and label axis")
    func rotatedObject() throws {
        let object = FloorPlan.ExistingObject(
            id: RoomTestIDs.id(5), category: PlanObjectCategory.sofa,
            center: PlanPoint(x: 2, z: 2), width: 2, depth: 1, height: 0.8, rotationDegrees: 90
        )
        let plan = FloorPlan(
            walls: [Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))],
            objects: [object]
        )

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let shape = try #require(layout.objects.first)

        #expect(shape.id == object.id)
        #expect(shape.label == "Sofa")
        #expect(Support.hasCorners(
            shape.corners,
            [PlanPoint(x: 1.5, z: 3), PlanPoint(x: 1.5, z: 1), PlanPoint(x: 2.5, z: 1), PlanPoint(x: 2.5, z: 3)],
            transform: transform
        ))
        #expect(Support.isClose(shape.center, transform.viewPoint(PlanPoint(x: 2, z: 2))))
        #expect(Support.isClose(shape.labelLength, transform.length(2)))
        #expect(Support.isClose(shape.labelThickness, transform.length(1)))
        // The width axis points up the screen, so the label runs vertically, upright.
        #expect(Support.isClose(cos(shape.labelAngle), 0, tolerance: 1e-9))
        #expect(shape.labelAngle >= -Double.pi / 2 && shape.labelAngle <= Double.pi / 2)
    }

    @Test("objects deeper than wide label along their depth")
    func deepObjectLabelAxis() throws {
        let object = FloorPlan.ExistingObject(
            id: RoomTestIDs.id(5), category: PlanObjectCategory.bed,
            center: PlanPoint(x: 2, z: 2), width: 1, depth: 2, height: 0.5
        )
        let plan = FloorPlan(
            walls: [Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))],
            objects: [object]
        )

        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let shape = try #require(layout.objects.first)

        #expect(Support.isClose(shape.labelLength, transform.length(2)))
        #expect(Support.isClose(shape.labelThickness, transform.length(1)))
        #expect(Support.isClose(cos(shape.labelAngle), 0, tolerance: 1e-9))
    }

    @Test("objects are left out when showsObjects is false")
    func hiddenObjects() {
        let layout = Support.layout(.roomTestStudio(), showsObjects: false)

        #expect(layout.objects.isEmpty)
        #expect(layout.walls.count == 4)
    }

    @Test("an object-only plan with hidden objects is empty")
    func objectOnlyPlanHidden() {
        let plan = FloorPlan(objects: [
            FloorPlan.ExistingObject(category: "lamp", center: .zero, width: 0.4, depth: 0.4, height: 1.5),
        ])

        #expect(Support.layout(plan, showsObjects: false).isEmpty)
        #expect(Support.layout(plan).objects.first?.label == "lamp")
    }

    // MARK: Robustness

    @Test("non-finite points are skipped instead of breaking the whole layout")
    func nonFinitePoints() {
        var plan = FloorPlan.roomTestStudio()
        plan.walls.append(Support.wall(99, from: PlanPoint(x: .nan, z: 0), to: PlanPoint(x: 1, z: .infinity)))

        let layout = Support.layout(plan)

        #expect(layout.walls.count == 4)
        #expect(layout.transform != nil)
    }

    @Test("a large plan lays out every wall")
    func largePlan() {
        let walls = (0..<2_000).map { index in
            FloorPlan.Wall(
                start: PlanPoint(x: Double(index), z: 0),
                end: PlanPoint(x: Double(index), z: 3),
                thickness: 0.1,
                height: 2.5
            )
        }

        let layout = Support.layout(FloorPlan(walls: walls))

        #expect(layout.walls.count == 2_000)
    }
}
