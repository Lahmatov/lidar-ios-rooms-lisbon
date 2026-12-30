import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("Outline without walls in the scan")
struct MissingWallsTests {
    private typealias Fixtures = AreaPlanFixtures
    private typealias Support = FinishEstimateTestSupport
    private typealias Export = EstimateExportTestSupport

    private let note = "About 240 cm of this room's outline has no wall in the scan. "
        + "If there is a wall, the wall quantities are too low."

    private func missingLength(_ plan: FloorPlan) -> Double? {
        SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomA)?.missingWallLength
    }

    // MARK: Measuring

    @Test("a missing wall is reported, not invented")
    func missingWall() throws {
        // 4 x 3 m without the 3 m west wall.
        var plan = Fixtures.rectangle()
        plan.walls.removeLast()

        let room = try #require(SurfaceAreaEngine.measure(plan).room(id: Fixtures.roomA))

        #expect(Fixtures.isClose(room.missingWallLength, 3))
        // (4 + 3 + 4) x 2.5 = 27.5; the skirting follows the outline, 14 m.
        #expect(Fixtures.isClose(room.wallGrossArea, 27.5))
        #expect(Fixtures.isClose(room.skirtingRun, 14))
        #expect(!room.usesAssumedHeight)
    }

    @Test("a wall inside the room does not stand in for a missing one")
    func innerWall() {
        var plan = Fixtures.rectangle()
        plan.walls.removeLast()
        plan.walls.append(Fixtures.wall(Fixtures.extraWall, room: Fixtures.roomA, from: (2, 1), to: (2, 2)))

        #expect(Fixtures.isClose(missingLength(plan), 3))
    }

    @Test("an open-plan boundary is reported as an outline without a wall, not as a mistake")
    func openPlan() {
        // Two rooms with their outer walls; nothing stands on their 3 m boundary.
        var plan = Fixtures.sharedPartition()
        plan.walls.removeAll { $0.id == Fixtures.partition }
        plan.doors = []

        #expect(Fixtures.isClose(missingLength(plan), 3))
        #expect(note.contains("If there is a wall"))
    }

    @Test("complete rooms and rooms without walls report nothing")
    func nothingMissing() {
        #expect(missingLength(Fixtures.rectangle()) == Double(0))
        #expect(missingLength(Fixtures.sharedPartition()) == Double(0))
        #expect(missingLength(Fixtures.twoCopies()) == Double(0))
        #expect(missingLength(Fixtures.rectangleWithoutWalls()) == Double(0))
    }

    @Test("walls that end early at the corners are not missing")
    func cornerThickness() {
        // Every wall ends 0.2 m before its corners: 4 gaps of 0.4 m.
        let plan = FloorPlan(
            rooms: Fixtures.rectangle().rooms,
            walls: [
                Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0.2, 0), to: (3.8, 0)),
                Fixtures.wall(Fixtures.eastA, room: Fixtures.roomA, from: (4, 0.2), to: (4, 2.8)),
                Fixtures.wall(Fixtures.southA, room: Fixtures.roomA, from: (3.8, 3), to: (0.2, 3)),
                Fixtures.wall(Fixtures.westA, room: Fixtures.roomA, from: (0, 2.8), to: (0, 0.2)),
            ]
        )

        #expect(missingLength(plan) == Double(0))
    }

    @Test("a gap below a tenth of the perimeter is not significant")
    func smallShare() {
        // 20 x 10 m: 60 m around. The north wall ends 3 m early; 3 < 6.
        let plan = FloorPlan(
            rooms: [FloorPlan.Room(id: Fixtures.roomA, name: "Loft", polygon: Fixtures.outline(x: 0...20, z: 0...10))],
            walls: [
                Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, 0), to: (17, 0)),
                Fixtures.wall(Fixtures.eastA, room: Fixtures.roomA, from: (20, 0), to: (20, 10)),
                Fixtures.wall(Fixtures.southA, room: Fixtures.roomA, from: (20, 10), to: (0, 10)),
                Fixtures.wall(Fixtures.westA, room: Fixtures.roomA, from: (0, 10), to: (0, 0)),
            ]
        )

        #expect(missingLength(plan) == Double(0))
    }

    @Test("a wall that names the room but lies far outside is counted, so it is not missing")
    func distantWall() {
        var plan = Fixtures.rectangle()
        plan.walls[0] = Fixtures.wall(Fixtures.northA, room: Fixtures.roomA, from: (0, -1), to: (4, -1))

        #expect(missingLength(plan) == Double(0))
    }

    // MARK: Text

    @Test("the note follows the length unit and is rounded to 10 cm")
    func noteText() {
        let millimetres = FinishEstimateText.missingWallsNote(metres: 2.42, unit: .mm, locale: Export.posix)

        #expect(FinishEstimateText.missingWallsNote(metres: 2.42, unit: .cm, locale: Export.posix) == note)
        #expect(millimetres == note.replacingOccurrences(of: "240 cm", with: "2400 mm"))
        #expect(FinishEstimateText.missingWallsNote(metres: 0, unit: .cm) == nil)
        #expect(FinishEstimateText.missingWallsNote(metres: Double.nan, unit: .cm) == nil)
    }

    // MARK: Estimate

    /// The kitchen with 2.4 m of outline without a wall, wall paint and a plank floor.
    private func makeBill() -> BillOfQuantities {
        var kitchen = Support.kitchen()
        kitchen.missingWallLength = 2.4
        let finishes = RoomFinishes(
            roomID: Support.id(1), wallDefault: FinishSpec(kind: .paint), floor: FinishSpec(kind: .plank)
        )
        return FinishEstimator.makeBill(
            document: FinishesDocument(rooms: [finishes]), report: PlanSurfaceReport(rooms: [kitchen])
        )
    }

    @Test("the bill carries the missing length and says so")
    func billStatement() throws {
        let bill = makeBill()
        let section = try #require(bill.rooms.first)
        let surfaces = section.lines.map { $0.surface }
        let expectedSurfaces: [FinishSurfaceKind?] = [.wall, .floor]
        let mentionsWalls = bill.assumptions.contains { $0.contains("outline has no wall in the scan") }

        #expect(section.missingWallLength == 2.4)
        #expect(surfaces == expectedSurfaces)
        #expect(mentionsWalls)
    }

    @Test("the estimate screen shows the note and reads it with the wall rows")
    func estimateRows() throws {
        let content = FinishEstimateRows(lengthUnit: .cm, locale: Export.posix).content(for: makeBill())
        let room = try #require(content.rooms.first)
        try #require(room.rows.count == 2)
        let wallText = room.rows[0].spokenText
        let floorText = room.rows[1].spokenText

        #expect(room.missingWallsNote == note)
        #expect(room.assumedHeightNote == nil)
        #expect(wallText.contains(note))
        #expect(!floorText.contains(note))
    }

    @Test("the CSV has the note on the wall rows")
    func csv() throws {
        let rows = try Export.csvRows(Export.input(bill: makeBill())).filter { $0["Section"] == "Room need" }
        try #require(rows.count == 2)
        let wallNote = rows[0]["Note"] ?? ""
        let floorNote = rows[1]["Note"] ?? ""

        #expect(wallNote.contains(note))
        #expect(!floorNote.contains(note))
    }

    @Test("the PDF has the note under the room summary and under the room's rows")
    func pdf() {
        var kitchen = Support.kitchen()
        kitchen.missingWallLength = 2.4
        let blocks = EstimatePDFContent.blocks(
            for: Export.input(report: PlanSurfaceReport(rooms: [kitchen]), bill: makeBill()),
            date: TestDates.jan1, locale: Export.posix, timeZone: Export.utc
        )

        #expect(blocks.contains(.paragraph("Kitchen. \(note)")))
        #expect(blocks.contains(.paragraph(note)))
    }

    @Test("with walls all around nothing is said")
    func silent() throws {
        let section = Export.room()
        let content = FinishEstimateRows(lengthUnit: .cm, locale: Export.posix)
            .content(for: BillOfQuantities(rooms: [section]))

        #expect(section.missingWallsNote(unit: .cm) == nil)
        #expect(content.rooms.first?.missingWallsNote == nil)
    }

    @MainActor
    @Test("the editor shows the note for the selected room only")
    func editor() async {
        let harness = FinishesHarness()
        let model = harness.model(measure: { _, options in
            var report = FinishesHarness.report(height: options.assumedWallHeight)
            report.rooms[0].missingWallLength = 2.4
            return report
        })
        await model.load()
        let expected = FinishEstimateText.missingWallsNote(metres: 2.4, unit: model.lengthUnit, locale: Export.posix)

        #expect(expected != nil)
        #expect(model.missingWallsNote == expected)

        model.selectRoom(FinishesHarness.roomB)

        #expect(model.missingWallsNote == nil)
        await harness.finish(model)
    }
}
