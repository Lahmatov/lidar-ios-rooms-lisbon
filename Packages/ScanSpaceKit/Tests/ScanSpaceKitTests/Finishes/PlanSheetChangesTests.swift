import Foundation
import Testing
@testable import ScanSpaceKit

/// A 4 x 3 m room; the marks of an edited plan on its sheet.
@Suite("PlanSheetLayout changes")
struct PlanSheetChangesTests {
    typealias Support = EstimateExportTestSupport

    private static let plan = Support.rectanglePlan(width: 4, depth: 3)

    private static func wall(_ number: UInt8, from start: PlanPoint, to end: PlanPoint) -> FloorPlan.Wall {
        FloorPlan.Wall(id: RoomTestIDs.id(number), start: start, end: end, thickness: 0.1, height: 2.5)
    }

    private static let inside = PlanChangeSet(
        demolishedWalls: [wall(1, from: PlanPoint(x: 1, z: 1), to: PlanPoint(x: 3, z: 1))],
        newWalls: [wall(2, from: PlanPoint(x: 1, z: 2), to: PlanPoint(x: 3, z: 2))]
    )

    private func makeSheet(_ plan: FloorPlan, _ changes: PlanChangeSet) -> PlanSheetLayout? {
        PlanSheetLayout.make(
            plan: plan, changes: changes, report: .empty, title: "Flat", dateText: "Today",
            lengthUnit: .cm, locale: Support.posix
        )
    }

    @Test("an unedited or only corrected plan is laid out as before")
    func unedited() throws {
        let plain = try #require(PlanSheetLayout.make(
            plan: Self.plan, report: .empty, title: "Flat", dateText: "Today", lengthUnit: .cm, locale: Support.posix
        ))
        let corrected = try #require(makeSheet(Self.plan, PlanChangeSet(correctedWallIDs: [RoomTestIDs.id(201)])))
        #expect(corrected == plain)
        #expect(plain.changes == nil)
        // Centre of the whole plan area, without space for a legend: 36 + 744 / 2.
        let center = plain.transform.viewPoint(PlanPoint(x: 2, z: 1.5))
        #expect(PlanLayoutTestSupport.isClose(center, CGPoint(x: 297.5, y: 408)))
    }

    @Test("marks use the plan's transform")
    func marks() throws {
        let sheet = try #require(makeSheet(Self.plan, Self.inside))
        #expect(sheet.scale.label == "SCALE 1:50")
        let changes = try #require(sheet.changes)
        let demolished = try #require(changes.demolished.first)
        let isOnPlan = PlanLayoutTestSupport.hasCorners(
            demolished.corners,
            [
                PlanPoint(x: 0.95, z: 0.95), PlanPoint(x: 3.05, z: 0.95),
                PlanPoint(x: 3.05, z: 1.05), PlanPoint(x: 0.95, z: 1.05),
            ],
            transform: sheet.transform
        )
        #expect(isOnPlan)
        // The two diagonals.
        #expect(demolished.strokes.count == 2)
        #expect(demolished.strokes.first?.start == demolished.corners.first)
        #expect(changes.added.map { $0.id } == [RoomTestIDs.id(2)])
        #expect((changes.added.first?.strokes.count ?? 0) > 2)
    }

    @Test("a demolished wall beyond the plan counts for the scale and stays on the page")
    func demolishedOutside() throws {
        let far = Self.wall(1, from: PlanPoint(x: 4, z: 0), to: PlanPoint(x: 16, z: 0))
        let sheet = try #require(makeSheet(Self.plan, PlanChangeSet(demolishedWalls: [far])))
        // 16.1 m are too wide for 1:50 even turned (913 of 770 pt).
        #expect(sheet.scale.label == "SCALE 1:100")
        let corners = sheet.changes?.demolished.first?.corners ?? []
        let pageWidth = sheet.orientation.pageWidth
        let isInside = corners.allSatisfy { corner in
            corner.x >= 36 && Double(corner.x) <= pageWidth - 36
        }
        #expect(corners.count == 4)
        #expect(isInside)
    }

    @Test("a plan with every wall demolished still has a sheet")
    func everythingDemolished() {
        let sheet = makeSheet(.empty, PlanChangeSet(demolishedWalls: Self.plan.walls))
        #expect(sheet?.changes?.demolished.count == 4)
    }

    @Test("the legend has both words and the note between the plan and the title block")
    func legend() throws {
        let sheet = try #require(makeSheet(Self.plan, Self.inside))
        let runs = sheet.changes?.legend.runs ?? []
        let texts = runs.map { $0.text }
        let words = Array(texts.prefix(2))
        #expect(words == ["Demolished", "New"])
        #expect(texts.dropFirst(2).joined(separator: " ") == PlanEditText.safetyNote)
        let area = PlanSheetLayout.planArea(sheet.orientation, reserving: PlanSheetLayout.Changes.legendHeight)
        let areaBottom = Double(area.origin.y + area.size.height)
        let blockTop = Double(sheet.titleBlock.origin.y)
        let isBetween = runs.allSatisfy { run in
            run.y >= areaBottom && run.y + run.style.lineHeight <= blockTop
        }
        #expect(isBetween)

        let document = EstimatePDFLayout.makeDocument(title: "Test", blocks: [.planSheet(sheet)])
        let footer = document.pages.first?.footer.map { $0.text } ?? []
        #expect(footer.contains("Demolished"))
    }

    @Test("hatching runs at 45 degrees inside the outline")
    func hatching() {
        let corners = [
            CGPoint(x: 0, y: 0), CGPoint(x: 28, y: 0), CGPoint(x: 28, y: 8), CGPoint(x: 0, y: 8),
        ]
        let lines = PlanSheetLayout.Changes.hatching(corners)
        // Projections on the normal span 25.46 pt: a line every 3 pt, from 1.5 pt in.
        #expect(lines.count == 8)
        let isDiagonal = lines.allSatisfy { line in
            let dx = Double(line.end.x - line.start.x)
            let dy = Double(line.end.y - line.start.y)
            return abs(abs(dx) - abs(dy)) < 0.001
        }
        // A named region keeps the type checker fast.
        let region = CGRect(x: -0.001, y: -0.001, width: 28.002, height: 8.002)
        let points: [CGPoint] = lines.map { $0.start } + lines.map { $0.end }
        let isInside = points.allSatisfy { (point: CGPoint) -> Bool in region.contains(point) }
        #expect(isDiagonal)
        #expect(isInside)
    }
}
