import Foundation
import Testing
@testable import ScanSpaceKit

/// One 3 x 2.5 m wall demolished, one 2 x 2.5 m wall built.
@Suite("Estimate wall works")
struct EstimateWallWorksExportTests {
    typealias Support = EstimateExportTestSupport

    private static let changes = PlanChangeSet(
        demolishedWalls: [FloorPlan.Wall(
            id: RoomTestIDs.id(1), start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: 3, z: 0),
            thickness: 0.1, height: 2.5
        )],
        newWalls: [FloorPlan.Wall(
            id: RoomTestIDs.id(2), start: PlanPoint(x: 0, z: 2), end: PlanPoint(x: 2, z: 2),
            thickness: 0.1, height: 2.5
        )]
    )

    private func content(_ input: EstimateExportInput) -> [EstimatePDFBlock] {
        EstimatePDFContent.blocks(for: input, date: TestDates.jan1, locale: Support.posix, timeZone: Support.utc)
    }

    @Test("rows in centimetres with a comma locale")
    func rowsInCentimetres() {
        let rows = FinishEstimateRows(lengthUnit: .cm, locale: Locale(identifier: "de_DE"))
            .wallWorksRows(WallWorksSummary.make(changes: Self.changes))
        #expect(rows.map { $0.title } == ["Demolished", "Built"])
        #expect(rows.map { $0.subtitle } == ["1 wall", "1 wall"])
        #expect(rows.first?.values.map { $0.value } == ["300,0 cm", "7,5 m²"])
        #expect(rows.last?.values.map { $0.value } == ["200,0 cm", "5 m²"])
        let spoken = "Demolished: 1 wall. Length 300,0 cm. Wall area 7,5 square metres."
        #expect(rows.first?.spokenText == spoken)
    }

    @Test("rows in millimetres with a comma locale, and none without wall works")
    func rowsInMillimetres() {
        let builder = FinishEstimateRows(lengthUnit: .mm, locale: Locale(identifier: "de_DE"))
        let rows = builder.wallWorksRows(WallWorksSummary.make(changes: Self.changes))
        #expect(rows.first?.values.map { $0.value } == ["3000 mm", "7,5 m²"])
        #expect(builder.wallWorksRows(.none).isEmpty)
    }

    @Test("the CSV has one row per quantity and the notes")
    func csvRows() throws {
        let rows = try Support.csvRows(Support.input(changes: Self.changes))
        let works = rows.filter { $0["Section"] == "Wall works" }
        #expect(works.map { $0["Item"] } == ["Demolished length", "Demolished area", "Built length", "Built area"])
        #expect(works.map { $0["Quantity"] } == ["3", "7.5", "2", "5"])
        #expect(works.map { $0["Quantity unit"] } == ["m", "m²", "m", "m²"])
        let notes = rows.filter { $0["Section"] == "Note" }.map { $0["Note"] }
        #expect(notes.contains(PlanEditText.safetyNote))
        #expect(notes.contains(PlanEditText.correctionNote))
    }

    @Test("the CSV of an unedited plan is unchanged")
    func unchangedCSV() {
        let plain = EstimateCSVWriter.makeCSV(Support.input())
        let corrected = PlanChangeSet(correctedWallIDs: [RoomTestIDs.id(1)])
        #expect(EstimateCSVWriter.makeCSV(Support.input(changes: corrected)) == plain)
        let text = String(decoding: plain, as: UTF8.self)
        #expect(!text.contains("Wall works"))
    }

    @Test("the PDF has the block with its table and notes")
    func pdfBlock() throws {
        let blocks = content(Support.input(changes: Self.changes))
        let start = try #require(blocks.firstIndex(of: .heading("Wall works")))
        let section = Array(blocks[start...].prefix(7))
        let cells = section.compactMap { block -> [String]? in
            if case .tableRow(_, let cells) = block { return cells }
            return nil
        }
        #expect(cells == [["Demolished", "1", "300.0 cm", "7.5 m²"], ["Built", "1", "200.0 cm", "5 m²"]])
        let paragraphs = section.compactMap { block -> String? in
            if case .paragraph(let text) = block { return text }
            return nil
        }
        #expect(paragraphs == [WallWorksSummary.areaNote, PlanEditText.correctionNote, PlanEditText.safetyNote])
    }

    @Test("an unedited plan has no such block")
    func noPDFBlock() {
        let blocks = content(Support.input())
        #expect(!blocks.contains(.heading("Wall works")))
    }
}
