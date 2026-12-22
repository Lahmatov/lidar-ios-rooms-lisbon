import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("PlanLayout labels")
struct PlanLayoutLabelTests {
    private typealias Support = PlanLayoutTestSupport
    private typealias Kind = PlanLayout.DimensionLabel.Kind

    private func planLabel(_ kind: Kind, for id: UUID, in layout: PlanLayout) -> PlanLayout.DimensionLabel? {
        layout.dimensionLabels.first { $0.kind == kind && $0.elementID == id }
    }

    /// Positive when `anchor` lies on the left of `start → end` in the plan.
    private func planSide(of anchor: PlanPoint, start: PlanPoint, end: PlanPoint) -> Double {
        let direction = end - start
        let left = PlanGeometry.normal(of: direction, side: .left)
        return PlanGeometry.dot(anchor - start, left)
    }

    // MARK: Dimension label text

    @Test("wall labels are formatted in centimetres", arguments: [
        (RoomTestIDs.northWall, "400.0 cm"), (RoomTestIDs.eastWall, "300.0 cm"),
    ])
    func wallLabelCentimetres(id: UUID, text: String) throws {
        let layout = Support.layout(.roomTestStudio(), unit: .cm)

        let label = try #require(planLabel(.wall, for: id, in: layout))

        #expect(label.text == text)
    }

    @Test("wall labels are formatted in millimetres")
    func wallLabelMillimetres() throws {
        let layout = Support.layout(.roomTestStudio(), unit: .mm)

        let label = try #require(planLabel(.wall, for: RoomTestIDs.northWall, in: layout))

        #expect(label.text == "4000 mm")
    }

    @Test("door and window labels show their widths")
    func featureLabelText() throws {
        let layout = Support.layout(.roomTestStudio())

        #expect(planLabel(.door, for: RoomTestIDs.door, in: layout)?.text == "90.0 cm")
        #expect(planLabel(.window, for: RoomTestIDs.window, in: layout)?.text == "150.0 cm")
    }

    @Test("openings get no dimension label")
    func openingsUnlabelled() {
        let plan = FloorPlan(
            walls: [Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))],
            openings: [FloorPlan.Opening(start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0), height: 2)]
        )

        let layout = Support.layout(plan)

        #expect(layout.dimensionLabels.map(\.kind) == [.wall])
    }

    // MARK: Anchors

    @Test("every studio wall label sits outside the room")
    func wallLabelsOutsideRoom() throws {
        let plan = FloorPlan.roomTestStudio()
        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let polygon = try #require(plan.rooms.first?.polygon)

        for wall in plan.walls {
            let label = try #require(planLabel(.wall, for: wall.id, in: layout))
            let anchor = transform.planPoint(label.anchor)
            #expect(!PlanGeometry.contains(anchor, in: polygon), "label of wall \(wall.id) is inside")
            let distance = PlanGeometry.closestPoint(to: anchor, onSegmentFrom: wall.start, to: wall.end).distance
            #expect(distance > wall.thickness / 2)
        }
    }

    @Test("wall labels of a concave room sit outside it")
    func concaveRoomWallLabels() throws {
        let plan = Support.planWithThinLRoom()
        let layout = Support.layout(plan, size: CGSize(width: 800, height: 800))
        let transform = try #require(layout.transform)

        #expect(layout.dimensionLabels.count == plan.walls.count)
        for label in layout.dimensionLabels {
            #expect(!PlanGeometry.contains(transform.planPoint(label.anchor), in: Support.thinLPolygon))
        }
    }

    @Test("door and window labels sit on the other side of the wall from the wall's label")
    func featureLabelsOppositeWallLabel() throws {
        let plan = FloorPlan.roomTestStudio()
        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)
        let pairs: [(feature: UUID, kind: Kind, wall: UUID)] = [
            (RoomTestIDs.door, .door, RoomTestIDs.southWall),
            (RoomTestIDs.window, .window, RoomTestIDs.northWall),
        ]

        for pair in pairs {
            let wall = try #require(plan.wall(id: pair.wall))
            let wallLabel = try #require(planLabel(.wall, for: pair.wall, in: layout))
            let featureLabel = try #require(planLabel(pair.kind, for: pair.feature, in: layout))
            let wallSide = planSide(of: transform.planPoint(wallLabel.anchor), start: wall.start, end: wall.end)
            let featureSide = planSide(of: transform.planPoint(featureLabel.anchor), start: wall.start, end: wall.end)
            #expect(wallSide * featureSide < 0)
        }
    }

    @Test("a wall without a room puts its label on a fixed side (left of start → end)")
    func roomlessWallLabelSide() throws {
        let plan = Support.planWithWalls([Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))])
        let layout = Support.layout(plan)
        let transform = try #require(layout.transform)

        let label = try #require(layout.dimensionLabels.first)

        #expect(transform.planPoint(label.anchor).z < 0)
        #expect(Support.isClose(transform.planPoint(label.anchor).x, 2))
    }

    // MARK: Angles

    @Test(
        "labels stay upright for walls drawn in either direction",
        arguments: [
            (PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), 0.0),
            (PlanPoint(x: 0, z: 0), PlanPoint(x: 0, z: 4), -Double.pi / 2),
            (PlanPoint(x: 0, z: 0), PlanPoint(x: 3, z: 3), Double.pi / 4),
            (PlanPoint(x: 0, z: 3), PlanPoint(x: 3, z: 0), -Double.pi / 4),
        ]
    )
    func uprightAngles(start: PlanPoint, end: PlanPoint, expected: Double) throws {
        let forward = Support.layout(Support.planWithWalls([Support.wall(1, from: start, to: end)]))
        let backward = Support.layout(Support.planWithWalls([Support.wall(1, from: end, to: start)]))

        let forwardLabel = try #require(forward.dimensionLabels.first)
        let backwardLabel = try #require(backward.dimensionLabels.first)

        #expect(Support.isClose(forwardLabel.angle, expected, tolerance: 1e-9))
        #expect(Support.isClose(backwardLabel.angle, expected, tolerance: 1e-9))
        #expect(forwardLabel.angle >= -Double.pi / 2 && forwardLabel.angle <= Double.pi / 2)
    }

    // MARK: Dropping

    @Test("labels of elements that are short on screen are dropped")
    func shortElementsDropLabels() {
        let plan = Support.planWithWalls([
            Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0)),
            Support.wall(2, from: PlanPoint(x: 0, z: 1), to: PlanPoint(x: 0.1, z: 1)),
        ])

        let layout = Support.layout(plan)

        #expect(layout.dimensionLabels.map(\.elementID) == [RoomTestIDs.id(1)])
        #expect(layout.dimensionLabels.allSatisfy { $0.elementLength >= PlanLayout.defaultMinimumLabelLength })
    }

    @Test("a larger minimum label length (bigger text) drops more labels")
    func minimumLabelLengthIsAdjustable() {
        let layout = Support.layout(.roomTestStudio(), minimumLabelLength: 10_000)

        #expect(layout.dimensionLabels.isEmpty)
        #expect(layout.walls.count == 4)
    }

    // MARK: Room labels

    @Test("the studio label shows its name and area at the centroid")
    func studioRoomLabel() throws {
        let layout = Support.layout(.roomTestStudio())
        let transform = try #require(layout.transform)
        let room = try #require(layout.rooms.first)
        let label = try #require(room.label)

        #expect(room.id == RoomTestIDs.room)
        #expect(room.outline.count == 4)
        #expect(label.name == "Studio")
        #expect(label.areaText == "12.0 m²")
        #expect(Support.isClose(transform.planPoint(label.anchor), PlanPoint(x: 2, z: 1.5)))
    }

    @Test("the label of an L-shaped room moves inside when the centroid is outside")
    func concaveRoomLabelInside() throws {
        let plan = Support.planWithThinLRoom()
        let centroid = try #require(PlanGeometry.centroid(of: Support.thinLPolygon))
        try #require(!PlanGeometry.contains(centroid, in: Support.thinLPolygon))

        let layout = Support.layout(plan, size: CGSize(width: 800, height: 800))
        let transform = try #require(layout.transform)
        let label = try #require(layout.rooms.first?.label)

        #expect(PlanGeometry.contains(transform.planPoint(label.anchor), in: Support.thinLPolygon))
        #expect(label.areaText == "3.8 m²")
    }

    @Test("a room without a name is labelled \"Room\"")
    func unnamedRoom() throws {
        let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 3, z: 0), PlanPoint(x: 3, z: 2), PlanPoint(x: 0, z: 2)]
        let plan = FloorPlan(rooms: [FloorPlan.Room(name: "  ", polygon: corners)])

        let label = try #require(Support.layout(plan).rooms.first?.label)

        #expect(label.name == "Room")
        #expect(label.areaText == "6.0 m²")
    }

    @Test("rooms that are tiny on screen keep their outline but lose their label")
    func tinyRoomLabelDropped() throws {
        let corners = [PlanPoint(x: 0, z: 0), PlanPoint(x: 0.2, z: 0), PlanPoint(x: 0.2, z: 0.2), PlanPoint(x: 0, z: 0.2)]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(name: "Cupboard", polygon: corners)],
            walls: [Support.wall(1, from: PlanPoint(x: 0, z: 1), to: PlanPoint(x: 20, z: 1))]
        )

        let room = try #require(Support.layout(plan).rooms.first)

        #expect(room.outline.count == 4)
        #expect(room.label == nil)
    }

    @Test("rooms with fewer than three corners are skipped")
    func degenerateRoomSkipped() {
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(name: "Line", polygon: [PlanPoint(x: 0, z: 0), PlanPoint(x: 2, z: 0)])],
            walls: [Support.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))]
        )

        #expect(Support.layout(plan).rooms.isEmpty)
    }

    // MARK: Accessibility

    @Test("the accessibility summary names rooms with areas and counts the rest")
    func accessibilitySummary() {
        let layout = Support.layout(.roomTestStudio())

        #expect(layout.accessibilitySummary == "Floor plan with 1 room: Studio 12.0 m². 1 door, 1 window, 1 object.")
    }

    @Test("the summary uses plurals, lists openings when present and leaves out hidden objects")
    func accessibilitySummaryPlurals() {
        let first = [PlanPoint(x: 0, z: 0), PlanPoint(x: 4, z: 0), PlanPoint(x: 4, z: 3), PlanPoint(x: 0, z: 3)]
        let second = [PlanPoint(x: 4, z: 0), PlanPoint(x: 6, z: 0), PlanPoint(x: 6, z: 3), PlanPoint(x: 4, z: 3)]
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(name: "Living room", polygon: first), FloorPlan.Room(name: "Bedroom", polygon: second)],
            openings: [
                FloorPlan.Opening(start: PlanPoint(x: 4, z: 1), end: PlanPoint(x: 4, z: 2), height: 2),
                FloorPlan.Opening(start: PlanPoint(x: 1, z: 3), end: PlanPoint(x: 2, z: 3), height: 2),
            ],
            objects: [FloorPlan.ExistingObject(category: "bed", center: PlanPoint(x: 5, z: 1), width: 1, depth: 2, height: 0.5)]
        )

        let layout = Support.layout(plan, showsObjects: false)

        #expect(
            layout.accessibilitySummary
                == "Floor plan with 2 rooms: Living room 12.0 m², Bedroom 6.0 m². 0 doors, 0 windows, 2 openings."
        )
    }

    @Test("an empty plan has a short summary and no items")
    func accessibilityEmpty() {
        let layout = Support.layout(.empty)

        #expect(layout.accessibilitySummary == "Empty floor plan.")
        #expect(layout.accessibilityItems.isEmpty)
    }

    @Test("accessibility items describe every room, wall, door, window and object")
    func accessibilityItems() {
        let layout = Support.layout(.roomTestStudio())

        #expect(layout.accessibilityItems == [
            "Studio, 12.0 m²",
            "Studio wall, 400.0 cm",
            "Studio wall, 300.0 cm",
            "Studio wall, 400.0 cm",
            "Studio wall, 300.0 cm",
            "Door, 90.0 cm wide",
            "Window, 150.0 cm wide, 120.0 cm high",
            "Sofa, 200.0 cm by 90.0 cm",
        ])
    }

    @Test("the sample apartment lays out with labels")
    func sampleApartment() throws {
        let plan = try SampleFloorPlan.apartment()
        #expect(!plan.isEmpty)

        let layout = Support.layout(plan)

        #expect(!layout.isEmpty)
        #expect(!layout.dimensionLabels.isEmpty)
        #expect(layout.rooms.contains { $0.label != nil })
        #expect(layout.rooms.count == plan.rooms.filter { $0.polygon.count >= 3 }.count)
        #expect(layout.accessibilitySummary.hasPrefix("Floor plan with"))
    }
}
