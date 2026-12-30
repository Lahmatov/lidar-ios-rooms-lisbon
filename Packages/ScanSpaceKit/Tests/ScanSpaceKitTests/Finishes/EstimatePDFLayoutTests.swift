import Foundation
import Testing
@testable import ScanSpaceKit

/// Heights in points, from the styles: a table header is 2 + 11 + 3 = 16, a row
/// 2 + 11 + 2 = 15, a one-line paragraph 12 + 4 = 16, a one-line heading 14 + 16 + 4 = 34.
@Suite("EstimatePDFLayout")
struct EstimatePDFLayoutTests {
    typealias Support = EstimateExportTestSupport

    private static let columns = [
        EstimatePDFColumn("Item", fraction: 0.7), EstimatePDFColumn("Cost", fraction: 0.3, isTrailing: true),
    ]

    private static let header = EstimatePDFBlock.tableHeader(columns)

    private static func row(_ number: Int) -> EstimatePDFBlock {
        .tableRow(columns: columns, cells: ["Item \(number)", "\(number)"])
    }

    private func paginate(_ blocks: [EstimatePDFBlock], height: Double) -> [[EstimatePDFBlock]] {
        EstimatePDFLayout.makeDocument(title: "Test", blocks: blocks, contentHeight: height)
            .pages.map { page in page.blocks.map { $0.block } }
    }

    // MARK: Pagination

    @Test("block heights are the ones the pagination tests count with")
    func heights() {
        #expect(EstimatePDFLayout.height(of: Self.header) == 16)
        #expect(EstimatePDFLayout.height(of: Self.row(1)) == 15)
        #expect(EstimatePDFLayout.height(of: .paragraph("Short")) == 16)
        #expect(EstimatePDFLayout.height(of: .heading("Short")) == 34)
    }

    @Test("rows that fit exactly stay on one page")
    func exactFit() {
        let blocks = [Self.header] + (1...3).map(Self.row)
        // 16 + 3 * 15 = 61
        #expect(paginate(blocks, height: 61) == [blocks])
    }

    @Test("one row more goes to a second page under a repeated header")
    func oneRowOver() {
        let blocks = [Self.header] + (1...4).map(Self.row)
        let expected = [
            [Self.header, Self.row(1), Self.row(2), Self.row(3)],
            [Self.header, Self.row(4)],
        ]
        #expect(paginate(blocks, height: 61) == expected)
    }

    @Test("a heading moves to the next page together with what follows it")
    func headingIsKeptWithNext() {
        let blocks: [EstimatePDFBlock] = [.paragraph("One"), .heading("Two"), .paragraph("Three")]
        // 16 + 34 = 50 fit into 60, 16 + 34 + 16 = 66 do not.
        #expect(paginate(blocks, height: 60) == [[blocks[0]], [blocks[1], blocks[2]]])
        #expect(paginate(blocks, height: 66) == [blocks])
    }

    @Test("a heading, its table header and the first row stay together")
    func headingAndTableAreKeptTogether() {
        let blocks: [EstimatePDFBlock] = [.paragraph("One"), .heading("Two"), Self.header, Self.row(1)]
        // 16 + 34 + 16 = 66 would fit into 70 without the row (81).
        #expect(paginate(blocks, height: 70) == [[blocks[0]], [blocks[1], blocks[2], blocks[3]]])
    }

    @Test("a paragraph after a table does not get the table's header")
    func headerIsOnlyRepeatedForRows() {
        let blocks: [EstimatePDFBlock] = [Self.header, Self.row(1), .paragraph("After")]
        // 16 + 15 = 31; the paragraph needs 47.
        #expect(paginate(blocks, height: 40) == [[Self.header, Self.row(1)], [.paragraph("After")]])
    }

    @Test("headings and table headers without content are dropped")
    func dropsEmptySections() {
        let blocks: [EstimatePDFBlock] = [.paragraph("One"), Self.header, .subheading("Two"), .heading("Three")]
        #expect(paginate(blocks, height: 500) == [[.paragraph("One")]])
    }

    @Test("an empty document still has a page")
    func emptyDocument() {
        let document = EstimatePDFLayout.makeDocument(title: "Empty", blocks: [])
        #expect(document.pages.count == 1)
        #expect(document.pages.first?.label == "Page 1 of 1")
    }

    @Test("every page has its number in the footer")
    func pageNumbers() {
        let blocks = [Self.header] + (1...7).map(Self.row)
        // 3 rows per page: 3 + 3 + 1.
        let document = EstimatePDFLayout.makeDocument(title: "Test", blocks: blocks, contentHeight: 61)
        #expect(document.pages.map { $0.label } == ["Page 1 of 3", "Page 2 of 3", "Page 3 of 3"])
        let isInFooter = document.pages.allSatisfy { page in page.footer.contains { $0.text == page.label } }
        #expect(isInFooter)
    }

    @Test("a plan sheet has a page of its own in its own orientation")
    func planSheetPage() throws {
        let sheet = try #require(PlanSheetLayout.make(
            plan: Support.rectanglePlan(width: 12, depth: 8), report: .empty, title: "Flat", dateText: "Today",
            lengthUnit: .cm, locale: Support.posix
        ))
        let blocks: [EstimatePDFBlock] = [.paragraph("Before"), .planSheet(sheet), .paragraph("After")]
        let document = EstimatePDFLayout.makeDocument(title: "Test", blocks: blocks)
        #expect(document.pages.map { $0.width } == [595.0, 842.0, 595.0])
        #expect(document.pages.map { $0.height } == [842.0, 595.0, 842.0])
        let sheetPage = try #require(document.pages.dropFirst().first)
        #expect(sheetPage.blocks.map { $0.block } == [blocks[1]])
        let footerTexts = sheetPage.footer.map { $0.text }
        #expect(footerTexts.contains("SCALE 1:50"))
        #expect(footerTexts.contains("Page 2 of 3"))
    }

    @Test("a very long paragraph continues on the next pages without losing words")
    func longParagraph() {
        let words = (1...3_000).map { "word\($0)" }
        let document = EstimatePDFLayout.makeDocument(
            title: "Test", blocks: [.heading("Long"), .paragraph(words.joined(separator: " "))]
        )
        let lines = document.pages.flatMap { $0.blocks }.flatMap { $0.runs }.filter { $0.style == .body }.map { $0.text }
        #expect(document.pages.count > 1)
        #expect(lines.joined(separator: " ") == words.joined(separator: " "))
    }

    @Test("nothing leaves the content area and no page ends with a heading or a table header")
    func staysInsideThePage() {
        var blocks: [EstimatePDFBlock] = [.title(String(repeating: "Name ", count: 60))]
        for section in 1...40 {
            blocks.append(.heading("Section \(section)"))
            blocks.append(Self.header)
            blocks.append(contentsOf: (0...(section % 7)).map(Self.row))
            blocks.append(.tableRow(columns: Self.columns, cells: [String(repeating: "x", count: 900), "1"]))
            blocks.append(.keyValue(label: "Total", value: "\(section)", isEmphasized: true))
        }
        let document = EstimatePDFLayout.makeDocument(title: "Test", blocks: blocks)
        let bottom = EstimatePDFLayout.margin + EstimatePDFLayout.contentHeight + 0.001

        let placed = document.pages.flatMap { $0.blocks }
        #expect(placed.filter { $0.y < EstimatePDFLayout.margin || $0.y + $0.height > bottom }.isEmpty)
        let tooWide = placed.flatMap { $0.runs }.filter { run in
            Double(EstimatePDFText.width(run.text)) * run.style.characterWidth > run.width
        }
        #expect(tooWide.isEmpty)
        let badEndings = document.pages.compactMap { $0.blocks.last?.block }.filter { block in
            switch block {
            case .heading, .subheading, .tableHeader: true
            default: false
            }
        }
        #expect(badEndings.isEmpty)
    }

    // MARK: Text

    struct WrapCase: Sendable {
        var text: String
        var width: Int
        var lines: [String]
    }

    @Test("text wraps at spaces, long words are cut", arguments: [
        WrapCase(text: "aaa bbb ccc", width: 7, lines: ["aaa bbb", "ccc"]),
        WrapCase(text: "aaa bbb", width: 6, lines: ["aaa", "bbb"]),
        WrapCase(text: "abcdefghij", width: 4, lines: ["abcd", "efgh", "ij"]),
        WrapCase(text: "ab cdefgh", width: 4, lines: ["ab", "cdef", "gh"]),
        WrapCase(text: "one\ntwo\r\nthree", width: 20, lines: ["one", "two", "three"]),
        WrapCase(text: "", width: 5, lines: [""]),
        // Wide characters take two cells.
        WrapCase(text: "日本語", width: 4, lines: ["日本", "語"]),
        // A non-breaking space keeps an amount and its currency together.
        WrapCase(text: "a 12\u{00A0}EUR", width: 7, lines: ["a", "12\u{00A0}EUR"]),
    ])
    func wraps(_ testCase: WrapCase) {
        #expect(EstimatePDFText.wrap(testCase.text, maxWidth: testCase.width) == testCase.lines)
    }

    @Test("cut texts end in three dots and keep to the width")
    func truncates() {
        #expect(EstimatePDFText.truncate("abcdefgh", maxWidth: 6) == "abc...")
        #expect(EstimatePDFText.truncate("abcdef", maxWidth: 6) == "abcdef")
        #expect(EstimatePDFText.cap(["abcdef", "ghi", "j"], count: 2, maxWidth: 6) == ["abcdef", "ghi..."])
        #expect(EstimatePDFText.cap(["abcdef", "g"], count: 2, maxWidth: 6) == ["abcdef", "g"])
    }

    // MARK: Content

    private func content(_ input: EstimateExportInput) -> [EstimatePDFBlock] {
        EstimatePDFContent.blocks(for: input, date: TestDates.jan1, locale: Support.posix, timeZone: Support.utc)
    }

    private func headings(_ blocks: [EstimatePDFBlock]) -> [String] {
        blocks.compactMap { block in
            if case .heading(let text) = block { return text }
            return nil
        }
    }

    /// The cells of the table rows after the heading `title`, up to the next heading.
    private func rows(under title: String, in blocks: [EstimatePDFBlock]) -> [[String]] {
        var result: [[String]] = []
        var isInside = false
        for block in blocks {
            switch block {
            case .heading(let text): isInside = text == title
            case .tableRow(_, let cells) where isInside: result.append(cells)
            default: break
            }
        }
        return result
    }

    @Test("the sections come in reading order, the plan last")
    func sectionOrder() throws {
        let bill = BillOfQuantities(
            rooms: [Support.room("Studio")],
            shoppingList: [Support.item()],
            furniture: [FurnitureCostRow(id: 0, name: "Shelf", quantity: 1, unitPrice: nil, cost: nil)],
            grandTotal: CostSummary(missingPriceCount: 2),
            assumptions: ["Ceilings are flat."]
        )
        let blocks = content(Support.input(
            plan: Support.rectanglePlan(width: 9, depth: 13),
            report: Support.rectangleReport(width: 9, depth: 13),
            bill: bill
        ))
        #expect(blocks.first == EstimatePDFBlock.title("Material estimate: Flat"))
        #expect(headings(blocks) == [
            "Rooms", "Need by room, before rounding to packs", "Shopping list", "Furniture", "Totals",
            "Assumptions", "Notes", "Measurements: walls", "Measurements: doors, windows and openings",
        ])
        var isPlanLast = false
        if case .planSheet? = blocks.last { isPlanLast = true }
        #expect(isPlanLast)
        #expect(blocks.contains(.paragraph(FinishEstimateText.aggregationNote)))
        #expect(blocks.contains(.paragraph(FinishEstimateText.approximateNote)))
        #expect(blocks.contains(.paragraph("Total. \(FinishEstimateText.incompleteTotal).")))
    }

    @Test("an empty estimate has only the title, the date and the notes")
    func emptyEstimate() {
        let blocks = content(Support.input(name: "  "))
        #expect(blocks.first == EstimatePDFBlock.title("Material estimate"))
        #expect(headings(blocks) == ["Notes"])
    }

    @Test("lengths use the chosen unit, areas are square metres")
    func measurementTables() {
        let input = Support.input(report: Support.rectangleReport(width: 4, depth: 3, isAssumed: true), unit: .mm)
        let blocks = content(input)
        // Wall: 4 * 2.5 = 10 m², door 0.9 * 2 = 1.8 m², net 8.2 m². Perimeter 2 * (4 + 3) = 14 m.
        #expect(rows(under: "Rooms", in: blocks) == [["Studio", "12 m²", "8.2 m²", "14000 mm", "2500 mm (assumed)"]])
        #expect(rows(under: "Measurements: walls", in: blocks) == [
            ["Studio", "Wall 1", "4000 mm", "2500 mm (assumed)", "1.8 m²"],
        ])
        #expect(rows(under: "Measurements: doors, windows and openings", in: blocks) == [
            ["Studio", "Wall 1", "Door", "900 mm", "2000 mm", "1.8 m²"],
        ])
    }

    @Test("the shopping list shows packs; a missing price is said, not shown as zero")
    func shoppingTable() {
        let packs = [PackCount(size: 5, count: 2), PackCount(size: 2.5, count: 1)]
        let blocks = content(Support.input(bill: BillOfQuantities(shoppingList: [Support.item(packs: packs)])))
        #expect(rows(under: "Shopping list", in: blocks) == [[
            "Paint: Matt white", "4.4 L", "2 cans of 5 L + 1 can of 2.5 L",
            FinishEstimateText.missingPrice, FinishNumberFormat.placeholder,
        ]])
    }

    @Test("totals have one line per currency")
    func totalsPerCurrency() throws {
        let eur = try Support.total("10", "EUR")
        let usd = try Support.total("20", "USD")
        let bill = BillOfQuantities(shoppingList: [Support.item()], grandTotal: CostSummary(totals: [eur, usd]))
        let blocks = content(Support.input(bill: bill))
        let labels = blocks.compactMap { block -> String? in
            if case .keyValue(let label, _, _) = block { return label }
            return nil
        }
        #expect(labels == ["Date", "Total (EUR)", "Total (USD)"])
    }
}
