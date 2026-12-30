import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("EstimateCSVWriter")
struct EstimateCSVWriterTests {
    typealias Support = EstimateExportTestSupport

    private func rows(_ section: String, in input: EstimateExportInput) throws -> [[String: String]] {
        try Support.csvRows(input).filter { $0["Section"] == section }
    }

    // MARK: Format

    struct FieldCase: Sendable {
        var text: String
        var expected: String
    }

    @Test("fields are quoted only when needed, with doubled quotes", arguments: [
        FieldCase(text: "Matt white", expected: "Matt white"),
        FieldCase(text: "", expected: ""),
        FieldCase(text: "white, matt", expected: "\"white, matt\""),
        FieldCase(text: "12\" tile", expected: "\"12\"\" tile\""),
        FieldCase(text: "two\nlines", expected: "\"two\nlines\""),
        // One Character in Swift, two scalars in the file.
        FieldCase(text: "two\r\nlines", expected: "\"two\r\nlines\""),
        FieldCase(text: "a\rb", expected: "\"a\rb\""),
        // The separators of other locales and of TSV: quoted, so that a spreadsheet that
        // splits at them cannot start a new cell, and a formula, inside a name.
        FieldCase(text: "x;=1+1", expected: "\"x;=1+1\""),
        FieldCase(text: "a\t=1+1", expected: "\"a\t=1+1\""),
    ])
    func quotesFields(_ testCase: FieldCase) {
        #expect(EstimateCSVWriter.field(testCase.text) == testCase.expected)
    }

    @Test("every row has all columns and names with separators survive a round trip")
    func equalColumnCounts() throws {
        let room = Support.room("Kitchen, \"old\"\r\npart", lines: [Support.line(product: "White, matt")])
        let furniture = FurnitureCostRow(id: 0, name: "Shelf; 80\" wide", quantity: 2, unitPrice: nil, cost: nil)
        let bill = BillOfQuantities(rooms: [room], shoppingList: [Support.item("White, matt")], furniture: [furniture])

        let data = EstimateCSVWriter.makeCSV(Support.input(bill: bill), includesByteOrderMark: false)
        let parsed = Support.parseCSV(String(decoding: data, as: UTF8.self))

        let counts = Set(parsed.map { $0.count })
        #expect(counts == Set([EstimateCSVWriter.Column.allCases.count]))
        let needs = try rows("Room need", in: Support.input(bill: bill))
        #expect(needs.first?["Room"] == "Kitchen, \"old\"\r\npart")
        #expect(needs.first?["Product"] == "White, matt")
    }

    @Test("every line ends with CR LF, also the last one")
    func lineEnds() {
        let bill = BillOfQuantities(rooms: [Support.room()], shoppingList: [Support.item()])
        let scalars = Array(String(decoding: EstimateCSVWriter.makeCSV(Support.input(bill: bill)), as: UTF8.self).unicodeScalars)
        let lineFeeds = scalars.indices.filter { scalars[$0] == "\n" }
        let bareLineFeeds = lineFeeds.filter { $0 == 0 || scalars[$0 - 1] != "\r" }
        #expect(!lineFeeds.isEmpty)
        #expect(bareLineFeeds.isEmpty)
        #expect(scalars.last == "\n")
    }

    @Test("the byte order mark is on by default and can be left out")
    func byteOrderMark() {
        let input = Support.input(name: "Küche 日本 🛋")
        let withMark = EstimateCSVWriter.makeCSV(input)
        let withoutMark = EstimateCSVWriter.makeCSV(input, includesByteOrderMark: false)
        #expect(Array(withMark.prefix(3)) == [0xEF, 0xBB, 0xBF])
        #expect(Data(withMark.dropFirst(3)) == withoutMark)
        let text = String(data: withoutMark, encoding: .utf8)
        #expect(text?.hasPrefix("Section,Room,Item") == true)
        #expect(text?.contains("Küche 日本 🛋") == true)
    }

    // MARK: Formula guard

    @Test("text a spreadsheet would run as a formula gets an apostrophe", arguments: [
        "=SUM(A1:A9)", "+1", "-1", "@cmd", "\tx", "\rx", "\r\nx",
    ])
    func guardsFormulas(_ text: String) {
        #expect(EstimateCSVWriter.guardingFormula(text) == "'" + text)
    }

    @Test("ordinary text stays as it is", arguments: ["Kitchen", "", "a=b", "1 - 2", "'quoted", "Küche"])
    func keepsOrdinaryText(_ text: String) {
        #expect(EstimateCSVWriter.guardingFormula(text) == text)
    }

    @Test("scan, room, product and furniture names are guarded in the file")
    func guardsUserText() throws {
        let bad = "=HYPERLINK(\"x\")"
        let furniture = FurnitureCostRow(id: 0, name: bad, quantity: 1, unitPrice: nil, cost: nil)
        let bill = BillOfQuantities(
            rooms: [Support.room(bad, lines: [Support.line(product: bad)])],
            shoppingList: [Support.item(bad)],
            furniture: [furniture],
            notes: [bad]
        )
        let input = Support.input(name: bad, bill: bill)
        let guarded = "'" + bad
        #expect(try rows("Estimate", in: input).first?["Item"] == guarded)
        #expect(try rows("Room need", in: input).first?["Room"] == guarded)
        #expect(try rows("Room need", in: input).first?["Product"] == guarded)
        #expect(try rows("Shopping list", in: input).first?["Product"] == guarded)
        #expect(try rows("Furniture", in: input).first?["Item"] == guarded)
        #expect(try rows("Note", in: input).first?["Note"] == guarded)
    }

    @Test("a name with a semicolon is one quoted field in the file")
    func quotesOtherSeparatorsInTheFile() throws {
        // No comma and no quote in the name: only the semicolon makes it a quoted field.
        let name = "Oak;=1+1"
        let bill = BillOfQuantities(shoppingList: [Support.item(name)])
        let data = EstimateCSVWriter.makeCSV(Support.input(bill: bill), includesByteOrderMark: false)
        let text = String(decoding: data, as: UTF8.self)

        let isQuoted = text.contains(",\"Oak;=1+1\",")
        #expect(isQuoted)
        #expect(try rows("Shopping list", in: Support.input(bill: bill)).first?["Product"] == name)
    }

    // MARK: Numbers

    struct NumberCase: Sendable {
        var value: Double
        var expected: String
    }

    // The writer takes no locale at all, so a comma locale on the phone cannot change this.
    @Test("numbers have a dot, no grouping and no trailing zeros", arguments: [
        NumberCase(value: 0, expected: "0"),
        NumberCase(value: 2, expected: "2"),
        NumberCase(value: 100, expected: "100"),
        NumberCase(value: 12_345.5, expected: "12345.5"),
        NumberCase(value: 0.1 + 0.2, expected: "0.3"),
        NumberCase(value: 1.23456, expected: "1.2346"),
        NumberCase(value: -0.00001, expected: "0"),
        NumberCase(value: Double.nan, expected: ""),
        NumberCase(value: Double.infinity, expected: ""),
    ])
    func formatsNumbers(_ testCase: NumberCase) {
        #expect(EstimateCSVWriter.decimalText(testCase.value) == testCase.expected)
    }

    @Test("money is a plain decimal, at most four digits after the dot")
    func formatsMoney() throws {
        let amount = try #require(Decimal(string: "12345.67891", locale: Support.posix))
        #expect(EstimateCSVWriter.Cell.money(amount).text == "12345.6789")
    }

    // MARK: Rows

    @Test("a room row has the need before rounding and no cost")
    func roomRow() throws {
        let bill = BillOfQuantities(rooms: [Support.room(lines: [Support.line(assumptions: ["2 coats."])])])
        let row = try #require(try rows("Room need", in: Support.input(bill: bill)).first)
        #expect(row["Room"] == "Kitchen")
        #expect(row["Item"] == "Walls")
        #expect(row["Basis"] == "24")
        #expect(row["Basis unit"] == "m²")
        #expect(row["Net"] == "4")
        #expect(row["Waste"] == "0.4")
        #expect(row["Total need"] == "4.4") // 4 + 0.4
        #expect(row["Need unit"] == "L")
        #expect(row["Cost"] == "")
        #expect(row["Note"] == "2 coats.")
    }

    @Test("a row that could not be calculated says why and has no quantities")
    func issueRow() throws {
        let line = Support.line(need: nil, issue: .invalidMeasurement)
        let bill = BillOfQuantities(rooms: [Support.room(lines: [line], usesAssumedHeight: true)])
        let row = try #require(try rows("Room need", in: Support.input(bill: bill)).first)
        #expect(row["Net"] == "")
        #expect(row["Total need"] == "")
        #expect(row["Note"] == "The surface could not be measured. " + FinishEstimateText.assumedHeightNote)
    }

    @Test("a shopping row has packs, unit price and cost")
    func shoppingRow() throws {
        let item = Support.item(unitPrice: try Support.price("12.50"), cost: try Support.price("62.50"))
        let bill = BillOfQuantities(shoppingList: [item])
        let row = try #require(try rows("Shopping list", in: Support.input(bill: bill)).first)
        #expect(row["Quantity"] == "1")
        #expect(row["Pack size"] == "5")
        #expect(row["Quantity unit"] == "can")
        #expect(row["Bought"] == "5")
        #expect(row["Unit price"] == "12.5")
        #expect(row["Unit price label"] == "per litre")
        #expect(row["Cost"] == "62.5")
        #expect(row["Currency"] == "EUR")
    }

    @Test("several can sizes stay on one row, so the cost is there once")
    func mixedPacks() throws {
        let packs = [PackCount(size: 5, count: 2), PackCount(size: 2.5, count: 1)]
        let bill = BillOfQuantities(shoppingList: [Support.item(packs: packs)])
        let found = try rows("Shopping list", in: Support.input(bill: bill))
        #expect(found.count == 1)
        #expect(found.first?["Quantity"] == "3") // 2 + 1
        #expect(found.first?["Pack size"] == "2 x 5 + 1 x 2.5")
        #expect(found.first?["Bought"] == "12.5") // 2 * 5 + 2.5
    }

    @Test("a missing price is an empty cell with a note, and the total is incomplete")
    func missingPrice() throws {
        let bill = BillOfQuantities(
            shoppingList: [Support.item()],
            materialsTotal: CostSummary(missingPriceCount: 1),
            grandTotal: CostSummary(missingPriceCount: 1)
        )
        let input = Support.input(bill: bill)
        let row = try #require(try rows("Shopping list", in: input).first)
        #expect(row["Unit price"] == "")
        #expect(row["Cost"] == "")
        #expect(row["Note"] == FinishEstimateText.missingPrice)
        let totals = try rows("Total", in: input)
        #expect(totals.count == 1)
        #expect(totals.first?["Cost"] == "")
        #expect(totals.first?["Note"] == FinishEstimateText.incompleteTotal)
    }

    @Test("two currencies give two total rows that are not added up")
    func twoCurrencies() throws {
        let summary = CostSummary(totals: [try Support.total("10", "EUR"), try Support.total("20.5", "USD")])
        let bill = BillOfQuantities(shoppingList: [Support.item()], grandTotal: summary)
        let totals = try rows("Total", in: Support.input(bill: bill))
        #expect(totals.compactMap { $0["Cost"] } == ["10", "20.5"])
        #expect(totals.compactMap { $0["Currency"] } == ["EUR", "USD"])
        #expect(totals.compactMap { $0["Note"] } == ["", ""])
    }

    @Test("with furniture the parts are listed before the total")
    func furnitureTotals() throws {
        let price = try Support.price("49.99")
        let cost = try Support.price("99.98")
        let bill = BillOfQuantities(
            furniture: [FurnitureCostRow(id: 0, name: "Shelf", quantity: 2, unitPrice: price, cost: cost)],
            materialsTotal: CostSummary(totals: [try Support.total("10", "EUR")]),
            furnitureTotal: CostSummary(totals: [try Support.total("99.98", "EUR")]),
            grandTotal: CostSummary(totals: [try Support.total("109.98", "EUR")])
        )
        let input = Support.input(bill: bill)
        #expect(try rows("Total", in: input).compactMap { $0["Item"] } == ["Materials", "Furniture", "Total"])
        #expect(try rows("Furniture", in: input).first?["Quantity"] == "2")
        #expect(try rows("Furniture", in: input).first?["Cost"] == "99.98")
    }

    @Test("the aggregation and the approximate note are always in the file, once")
    func notes() throws {
        let expected = [FinishEstimateText.aggregationNote, FinishEstimateText.approximateNote]
        let standard = try rows("Note", in: Support.input())
        #expect(standard.compactMap { $0["Note"] } == expected)
        let withoutNotes = try rows("Note", in: Support.input(bill: BillOfQuantities(notes: [])))
        #expect(withoutNotes.compactMap { $0["Note"] } == expected)
    }

    @Test("assumptions are listed once per product")
    func assumptions() throws {
        let line = Support.line(assumptions: ["2 coats."])
        let bill = BillOfQuantities(
            rooms: [Support.room("A", lines: [line]), Support.room("B", lines: [line])],
            assumptions: ["Ceilings are flat."]
        )
        let found = try rows("Assumption", in: Support.input(bill: bill))
        #expect(found.compactMap { $0["Note"] } == ["Ceilings are flat.", "Matt white: 2 coats."])
    }
}
