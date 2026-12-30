import CoreGraphics
import Foundation
import Testing
import UIKit
// NOTE: ScanSpaceKit is linked into the host app, not into this bundle (see
// SceneKitFurnitureModelImporterTests); only symbols the app also uses are referenced.
import ScanSpaceKit
@testable import ScanSpace

/// Writes real PDF files and reads them back with Core Graphics.
@Suite("EstimatePDFRenderer")
struct EstimatePDFRendererTests {
    static let styles: [EstimatePDFTextStyle] = [
        .title, .heading, .subheading, .body, .bodyBold, .table, .tableBold, .planLabel,
    ]

    // MARK: Helpers

    /// `furnitureCount` table rows decide how many pages there are.
    private func makeDocument(furnitureCount: Int, plan: FloorPlan) -> EstimatePDFDocument {
        let furniture = (0..<furnitureCount).map { index in
            FurnitureCostRow(id: index, name: "Shelf \(index)", quantity: 1, unitPrice: nil, cost: nil)
        }
        let input = EstimateExportInput(
            scanName: "Küche",
            plan: plan,
            report: PlanSurfaceReport(rooms: []),
            bill: BillOfQuantities(
                rooms: [], shoppingList: [], furniture: furniture,
                materialsTotal: CostSummary(totals: [], missingPriceCount: 0),
                furnitureTotal: CostSummary(totals: [], missingPriceCount: furnitureCount),
                grandTotal: CostSummary(totals: [], missingPriceCount: furnitureCount),
                assumptions: [], notes: []
            ),
            lengthUnit: .cm
        )
        return EstimatePDFContent.makeDocument(
            input, date: Date(timeIntervalSince1970: 1_767_225_600),
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current
        )
    }

    /// A room of 12 x 8 m (landscape at 1:50) with a door, a window and an opening.
    private func makePlan() -> FloorPlan {
        let roomID = UUID()
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: 12, z: 0), PlanPoint(x: 12, z: 8), PlanPoint(x: 0, z: 8),
        ]
        let walls = corners.indices.map { index in
            FloorPlan.Wall(
                id: UUID(), roomID: roomID, start: corners[index], end: corners[(index + 1) % corners.count],
                thickness: 0.1, height: 2.5
            )
        }
        let door = FloorPlan.Door(
            id: UUID(), wallID: walls[0].id, start: PlanPoint(x: 1, z: 0), end: PlanPoint(x: 2, z: 0),
            height: 2, swing: DoorSwing(hinge: .start, side: .right), isOpen: nil
        )
        let window = FloorPlan.Window(
            id: UUID(), wallID: walls[2].id, start: PlanPoint(x: 6, z: 8), end: PlanPoint(x: 4, z: 8),
            height: 1.2, sillHeight: 0.9
        )
        let opening = FloorPlan.Opening(
            id: UUID(), wallID: walls[1].id, start: PlanPoint(x: 12, z: 3), end: PlanPoint(x: 12, z: 5),
            height: 2.1, sillHeight: 0
        )
        return FloorPlan(
            rooms: [FloorPlan.Room(id: roomID, name: "Studio", polygon: corners)],
            walls: walls, doors: [door], windows: [window], openings: [opening], objects: []
        )
    }

    /// Renders on a background queue, like the app does.
    private func render(_ document: EstimatePDFDocument) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceTests-\(UUID().uuidString).pdf", directoryHint: .notDirectory)
        try await BlockingWork.run { try EstimatePDFRenderer().renderPDF(document, to: url) }
        return url
    }

    // MARK: Tests

    @Test("a small estimate gives a readable PDF with the pages of the layout")
    func smallEstimate() async throws {
        let document = makeDocument(furnitureCount: 1, plan: FloorPlan.empty)
        let url = try await render(document)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try Data(contentsOf: url).count > 500)
        let pdf = try #require(CGPDFDocument(url as CFURL))
        #expect(document.pages.count == 1)
        #expect(pdf.numberOfPages == document.pages.count)
    }

    @Test("a long estimate with a plan has all pages, the plan's in landscape")
    func longEstimate() async throws {
        let document = makeDocument(furnitureCount: 150, plan: makePlan())
        let url = try await render(document)
        defer { try? FileManager.default.removeItem(at: url) }

        let pdf = try #require(CGPDFDocument(url as CFURL))
        // 150 rows of 15 pt need three pages of 758 pt, plus the plan.
        #expect(document.pages.count >= 4)
        #expect(pdf.numberOfPages == document.pages.count)
        let first = try #require(pdf.page(at: 1)).getBoxRect(.mediaBox)
        let last = try #require(pdf.page(at: document.pages.count)).getBoxRect(.mediaBox)
        #expect(abs(first.width - 595) < 1)
        #expect(abs(first.height - 842) < 1)
        #expect(abs(last.width - 842) < 1)
        #expect(abs(last.height - 595) < 1)
    }

    // Only that an edited plan renders: the marks themselves are checked on the layout
    // (`PlanSheetChangesTests` in the package), not on the PDF's pixels.
    @Test("a plan with demolished and new walls renders the estimate and the plan page")
    func editedPlan() async throws {
        let plan = makePlan()
        let changes = PlanChangeSet(
            demolishedWalls: [FloorPlan.Wall(
                id: UUID(), start: PlanPoint(x: 3, z: 2), end: PlanPoint(x: 9, z: 2), thickness: 0.1, height: 2.5
            )],
            newWalls: [FloorPlan.Wall(
                id: UUID(), start: PlanPoint(x: 3, z: 5), end: PlanPoint(x: 9, z: 6), thickness: 0.1, height: 2.5
            )]
        )
        let input = EstimateExportInput(
            scanName: "Flat",
            plan: plan,
            report: PlanSurfaceReport(rooms: []),
            bill: BillOfQuantities(
                rooms: [], shoppingList: [], furniture: [],
                materialsTotal: CostSummary(totals: [], missingPriceCount: 0),
                furnitureTotal: CostSummary(totals: [], missingPriceCount: 0),
                grandTotal: CostSummary(totals: [], missingPriceCount: 0),
                assumptions: [], notes: []
            ),
            lengthUnit: .cm,
            planChanges: changes,
            wallWorks: WallWorksSummary.make(changes: changes)
        )
        let document = EstimatePDFContent.makeDocument(
            input, date: Date(timeIntervalSince1970: 1_767_225_600),
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current
        )
        let url = try await render(document)
        defer { try? FileManager.default.removeItem(at: url) }

        #expect(try Data(contentsOf: url).count > 500)
        let pdf = try #require(CGPDFDocument(url as CFURL))
        // The estimate's page and the plan sheet.
        #expect(document.pages.count == 2)
        #expect(pdf.numberOfPages == 2)
    }

    @Test("a character is not wider than the layout assumes", arguments: EstimatePDFRendererTests.styles)
    func characterWidth(_ style: EstimatePDFTextStyle) {
        let width = Double(EstimatePDFTextDrawing.attributedText("0000000000", style: style).size().width) / 10
        // `EstimatePDFTextStyle.characterWidthFactor`.
        #expect(width <= style.fontSize * 0.64)
    }

    @Test("a line of text is not higher than the layout assumes", arguments: EstimatePDFRendererTests.styles)
    func lineHeight(_ style: EstimatePDFTextStyle) {
        let height = Double(EstimatePDFTextDrawing.attributedText("Ägy", style: style).size().height)
        #expect(height <= style.lineHeight)
    }

    @Test("a failed write is reported")
    func failedWrite() async {
        let document = makeDocument(furnitureCount: 1, plan: FloorPlan.empty)
        let url = FileManager.default.temporaryDirectory
            .appending(path: "missing-\(UUID().uuidString)/file.pdf", directoryHint: .notDirectory)
        await #expect(throws: (any Error).self) {
            try await BlockingWork.run { try EstimatePDFRenderer().renderPDF(document, to: url) }
        }
    }
}
