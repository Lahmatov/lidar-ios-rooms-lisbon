import Foundation
import Testing
@testable import ScanSpaceKit

/// The page is A4 (595 x 842 pt). The plan may cover 523 x 744 pt upright
/// (595 - 2 * 36, 842 - 36 - 18 - 28 - 16) and 770 x 497 pt turned.
@Suite("PlanSheetLayout")
struct PlanSheetLayoutTests {
    typealias Support = EstimateExportTestSupport

    private static func bounds(_ width: Double, _ depth: Double) -> PlanBounds {
        PlanBounds(minX: 0, minZ: 0, maxX: width, maxZ: depth)
    }

    private func makeSheet(_ plan: FloorPlan, report: PlanSurfaceReport = .empty, unit: LengthUnit = .cm) -> PlanSheetLayout? {
        PlanSheetLayout.make(
            plan: plan, report: report, title: "Material estimate: Flat", dateText: "Jan 1, 2026",
            lengthUnit: unit, locale: Support.posix
        )
    }

    // MARK: Scale

    struct ScaleCase: Sendable {
        var width: Double
        var depth: Double
        var orientation: PlanSheetLayout.Orientation
        var label: String
        var pointsPerMetre: Double
    }

    // 1 m at 1:1 is 72 / 0.0254 = 2834.6457 pt.
    @Test("scale, orientation and points per metre", arguments: [
        // 13 m * 56.693 = 737 pt fit into 744 pt.
        ScaleCase(width: 9, depth: 13, orientation: .portrait, label: "SCALE 1:50", pointsPerMetre: 56.6929),
        ScaleCase(width: 4, depth: 3, orientation: .portrait, label: "SCALE 1:50", pointsPerMetre: 56.6929),
        // 13 m are too wide upright, 737 pt fit into 770 pt turned.
        ScaleCase(width: 13, depth: 8, orientation: .landscape, label: "SCALE 1:50", pointsPerMetre: 56.6929),
        // 20 m * 28.346 = 567 pt.
        ScaleCase(width: 15, depth: 20, orientation: .portrait, label: "SCALE 1:100", pointsPerMetre: 28.3465),
        // 25 m * 28.346 = 709 pt.
        ScaleCase(width: 25, depth: 12, orientation: .landscape, label: "SCALE 1:100", pointsPerMetre: 28.3465),
        // Upright: 60 m * 2834.6457 / 744 pt = 228.6, rounded up; 2834.6457 / 229 = 12.3784.
        ScaleCase(
            width: 40, depth: 60, orientation: .portrait,
            label: "SCALE 1:229 (fit to page)", pointsPerMetre: 12.3784
        ),
    ])
    func choosesScale(_ testCase: ScaleCase) throws {
        let scale = try #require(PlanSheetLayout.chooseScale(for: Self.bounds(testCase.width, testCase.depth)))
        #expect(scale.orientation == testCase.orientation)
        #expect(scale.label == testCase.label)
        #expect(abs(scale.pointsPerMetre - testCase.pointsPerMetre) < 0.001)
    }

    @Test("unusable bounds have no scale", arguments: [
        PlanBounds(minX: 1, minZ: 1, maxX: 1, maxZ: 1),
        PlanBounds(minX: 0, minZ: 0, maxX: Double.nan, maxZ: 4),
        PlanBounds(minX: 0, minZ: 0, maxX: Double.infinity, maxZ: 4),
        PlanBounds(minX: 0, minZ: 0, maxX: 1_000_000, maxZ: 4),
    ])
    func rejectsUnusableBounds(_ bounds: PlanBounds) {
        #expect(PlanSheetLayout.chooseScale(for: bounds) == nil)
    }

    @Test("a plan without walls and rooms gives no sheet")
    func emptyPlan() {
        #expect(makeSheet(.empty) == nil)
        let point = PlanPoint(x: 2, z: 2)
        let degenerate = FloorPlan(rooms: [FloorPlan.Room(name: "Dot", polygon: [point, point, point])])
        #expect(makeSheet(degenerate) == nil)
        // Something to measure, but nothing to draw as a plan.
        let onlyADoor = FloorPlan(doors: [
            FloorPlan.Door(start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 1, z: 0), height: 2),
        ])
        #expect(makeSheet(onlyADoor) == nil)
    }

    // MARK: Geometry

    @Test("the plan is centred in its area and stays inside it")
    func placesPlan() throws {
        let sheet = try #require(makeSheet(Support.rectanglePlan(width: 9, depth: 13)))
        #expect(sheet.scale.label == "SCALE 1:50")
        // Centre of the area: x = 36 + 523 / 2 = 297.5, y = 36 + 744 / 2 = 408.
        let center = sheet.transform.viewPoint(PlanPoint(x: 4.5, z: 6.5))
        #expect(PlanLayoutTestSupport.isClose(center, CGPoint(x: 297.5, y: 408)))
        // One metre on paper is 20 mm.
        let left = sheet.transform.viewPoint(PlanPoint(x: 0, z: 0))
        let right = sheet.transform.viewPoint(PlanPoint(x: 1, z: 0))
        #expect(abs(Double(right.x - left.x) - 56.6929) < 0.001)

        let corners = sheet.drawing.walls.flatMap { $0.corners }
        let isInside = corners.allSatisfy { corner in
            corner.x >= 36 && corner.x <= 559 && corner.y >= 36 && corner.y <= 780
        }
        #expect(sheet.drawing.walls.count == 4)
        #expect(isInside)
    }

    @Test("the title block does not overlap the plan's area", arguments: PlanSheetLayout.Orientation.allCases)
    func titleBlockIsFree(_ orientation: PlanSheetLayout.Orientation) throws {
        let isPortrait = orientation == .portrait
        let sheet = try #require(makeSheet(
            isPortrait ? Support.rectanglePlan(width: 8, depth: 12) : Support.rectanglePlan(width: 12, depth: 8)
        ))
        #expect(sheet.orientation == orientation)
        let area = PlanSheetLayout.planArea(orientation)
        let areaBottom = Double(area.origin.y + area.size.height)
        let block = sheet.titleBlock
        #expect(areaBottom <= Double(block.origin.y))
        #expect(Double(block.origin.y + block.size.height) <= orientation.pageHeight)
    }

    // MARK: Labels

    @Test("every wall has its length at its middle, outside the room")
    func wallLabels() throws {
        let sheet = try #require(makeSheet(Support.rectanglePlan(width: 9, depth: 13)))
        #expect(sheet.wallLabels.map { $0.text } == ["900.0 cm", "1300.0 cm", "900.0 cm", "1300.0 cm"])
        let top = try #require(sheet.wallLabels.first)
        let middle = sheet.transform.viewPoint(PlanPoint(x: 4.5, z: 0))
        // Half the wall (0.05 m = 2.8346 pt) plus the gap of 8 pt above the wall's line.
        #expect(PlanLayoutTestSupport.isClose(top.anchor, CGPoint(x: middle.x, y: middle.y - 10.8346)))
    }

    @Test("a wall shorter than its text has no label")
    func shortWall() throws {
        let long = PlanLayoutTestSupport.wall(1, from: PlanPoint(x: 0, z: 0), to: PlanPoint(x: 4, z: 0))
        // 0.3 m at 1:50 are 17 pt; "30.0 cm" needs 7 * 4.48 = 31 pt.
        let short = PlanLayoutTestSupport.wall(2, from: PlanPoint(x: 4, z: 0), to: PlanPoint(x: 4, z: 0.3))
        let sheet = try #require(makeSheet(PlanLayoutTestSupport.planWithWalls([long, short])))
        #expect(sheet.wallLabels.map { $0.elementID } == [long.id])
        #expect(sheet.roomLabels.isEmpty)
    }

    @Test("a room label has name, area and ceiling height at the centroid")
    func roomLabel() throws {
        let sheet = try #require(makeSheet(
            Support.rectanglePlan(width: 9, depth: 13), report: Support.rectangleReport(width: 9, depth: 13), unit: .mm
        ))
        let label = try #require(sheet.roomLabels.first)
        #expect(label.lines == ["Studio", "117.0 m²", "Ceiling 2500 mm"]) // 9 * 13 = 117
        #expect(PlanLayoutTestSupport.isClose(label.center, sheet.transform.viewPoint(PlanPoint(x: 4.5, z: 6.5))))
    }

    @Test("an assumed ceiling height is marked")
    func assumedHeight() throws {
        let sheet = try #require(makeSheet(
            Support.rectanglePlan(width: 9, depth: 13),
            report: Support.rectangleReport(width: 9, depth: 13, isAssumed: true)
        ))
        #expect(sheet.roomLabels.first?.lines.last == "Ceiling 250.0 cm (assumed)")
    }

    @Test("lines that are wider than the room are left out")
    func narrowRoom() throws {
        // 0.8 m at 1:50 are 45 pt: 10 characters of 4.48 pt. The ceiling line has 16.
        let sheet = try #require(makeSheet(
            Support.rectanglePlan(width: 0.8, depth: 3), report: Support.rectangleReport(width: 0.8, depth: 3)
        ))
        #expect(sheet.roomLabels.first?.lines == ["Studio", "2.4 m²"]) // 0.8 * 3 = 2.4
    }

    @Test("the title block states title, date, scale and page")
    func titleBlockTexts() throws {
        let sheet = try #require(makeSheet(Support.rectanglePlan(width: 9, depth: 13)))
        let texts = sheet.titleBlockRuns(pageLabel: "Page 3 of 3").map { $0.text }
        #expect(texts == [
            "Material estimate: Flat", "Jan 1, 2026", "SCALE 1:50", PlanSheetLayout.printNote, "Page 3 of 3",
        ])
    }

    @Test("the title block's texts fit into their boxes", arguments: PlanSheetLayout.Orientation.allCases)
    func titleBlockFits(_ orientation: PlanSheetLayout.Orientation) throws {
        var sheet = try #require(makeSheet(Support.rectanglePlan(width: 9, depth: 13)))
        sheet.scale = PlanSheetLayout.Scale(orientation: orientation, denominator: 1_234, isFitToPage: true)
        sheet.title = String(repeating: "Long name ", count: 40)
        let overflowing = sheet.titleBlockRuns(pageLabel: "Page 10 of 100").filter { run in
            Double(EstimatePDFText.width(run.text)) * run.style.characterWidth > run.width
        }
        #expect(overflowing.isEmpty)
    }
}
