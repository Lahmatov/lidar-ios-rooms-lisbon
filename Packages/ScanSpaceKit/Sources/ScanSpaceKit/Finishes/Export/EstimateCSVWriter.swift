import Foundation

/// Writes the estimate as CSV (RFC 4180) for a spreadsheet.
///
/// One table with one header: every row has the same columns, and the first column says
/// what the row is ("Room need", "Shopping list", "Furniture", "Total", …), so the file
/// can be filtered. Numbers have a dot decimal and no grouping in every locale; money is
/// a plain number with its currency in a column of its own. A missing price is an empty
/// cell with a note, never 0.
public enum EstimateCSVWriter {
    /// - Parameter includesByteOrderMark: starts the file with the UTF-8 byte order mark,
    ///   which spreadsheets need to recognise the encoding.
    public static func makeCSV(_ input: EstimateExportInput, includesByteOrderMark: Bool = true) -> Data {
        let header = Column.allCases.map { field($0.rawValue) }.joined(separator: ",")
        let body = rows(for: input).map { row in
            Column.allCases.map { field((row[$0] ?? .empty).text) }.joined(separator: ",")
        }
        let text = ([header] + body).map { $0 + lineEnd }.joined()
        let mark = includesByteOrderMark ? byteOrderMark : Data()
        return mark + Data(text.utf8)
    }

    static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])
    static let lineEnd = "\r\n"
    /// Numbers inside notes are written the same in every region, like the number cells.
    private static let fileLocale = Locale(identifier: "en_US_POSIX")

    // MARK: Columns

    /// In file order; the raw value is the header text.
    enum Column: String, CaseIterable {
        case section = "Section"
        case room = "Room"
        case item = "Item"
        case material = "Material"
        case product = "Product"
        case basis = "Basis"
        case basisUnit = "Basis unit"
        case net = "Net"
        case waste = "Waste"
        case total = "Total need"
        case needUnit = "Need unit"
        case quantity = "Quantity"
        case packSize = "Pack size"
        case quantityUnit = "Quantity unit"
        case bought = "Bought"
        case unitPrice = "Unit price"
        case unitPriceLabel = "Unit price label"
        case cost = "Cost"
        case currency = "Currency"
        case note = "Note"
    }

    enum Cell {
        case empty
        case string(String)
        case number(Double)
        case count(Int)
        case money(Decimal)

        /// The cell's text before quoting. Only strings can carry user text, so only they
        /// go through the formula guard.
        var text: String {
            switch self {
            case .empty: return ""
            case .string(let value): return EstimateCSVWriter.guardingFormula(value)
            case .number(let value): return EstimateCSVWriter.decimalText(value)
            case .count(let value): return "\(value)"
            // `Decimal`'s description always has a dot decimal and no exponent.
            case .money(let value): return value.isNaN ? "" : "\(FurniturePrice.rounded(value))"
            }
        }
    }

    typealias Row = [Column: Cell]

    // MARK: Encoding

    /// A cell starting with one of these is run as a formula by spreadsheets.
    private static let formulaStarts: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r"]
    /// A field with one of these is quoted. `;` and tab are the separators of other
    /// locales and of TSV imports: quoted, they cannot start a new cell (and so a
    /// formula) when the file is read with one of them.
    private static let quotedScalars: Set<Unicode.Scalar> = [",", ";", "\t", "\"", "\r", "\n"]

    /// `value` with an apostrophe in front when a spreadsheet would read it as a formula.
    // Looks at scalars, not characters: "\r\n" and "=" with a combining mark are each one
    // `Character` and would slip through.
    static func guardingFormula(_ value: String) -> String {
        guard let first = value.unicodeScalars.first, formulaStarts.contains(first) else { return value }
        return "'" + value
    }

    /// `text` as an RFC 4180 field: quoted when needed (see `quotedScalars`), with quotes
    /// doubled.
    static func field(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { quotedScalars.contains($0) }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// Up to four decimals (a tenth of a millilitre), dot decimal, no grouping and no
    /// trailing zeros; empty for a value that is not finite.
    static func decimalText(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        // `String(format:)` without a locale is the same everywhere.
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    // MARK: Rows

    static func rows(for input: EstimateExportInput) -> [Row] {
        let bill = input.bill
        var rows: [Row] = [[.section: .string("Estimate"), .item: .string(input.scanName)]]
        for room in bill.rooms {
            rows.append(contentsOf: room.lines.map { needRow($0, in: room, lengthUnit: input.lengthUnit) })
        }
        rows.append(contentsOf: bill.shoppingList.map { shoppingRow($0) })
        rows.append(contentsOf: bill.furniture.map { furnitureRow($0) })
        for entry in bill.exportTotals {
            rows.append(contentsOf: totalRows(title: entry.title, summary: entry.summary))
        }
        rows.append(contentsOf: wallWorksRows(input.wallWorks))
        rows.append(contentsOf: bill.exportAssumptions.map { textRow("Assumption", $0) })
        rows.append(contentsOf: bill.exportNotes.map { textRow("Note", $0) })
        rows.append(contentsOf: wallWorksNotes(input.wallWorks).map { textRow("Note", $0) })
        return rows
    }

    /// One row per quantity; nothing for an unedited plan.
    private static func wallWorksRows(_ works: WallWorksSummary) -> [Row] {
        guard !works.isEmpty else { return [] }
        let metre = QuantityUnit.meter.symbol
        let squareMetre = QuantityUnit.squareMeter.symbol
        let entries: [(item: String, value: Double, unit: String)] = [
            ("Demolished length", works.demolishedLengthMeters, metre),
            ("Demolished area", works.demolishedAreaSquareMeters, squareMetre),
            ("Built length", works.builtLengthMeters, metre),
            ("Built area", works.builtAreaSquareMeters, squareMetre),
        ]
        return entries.map { entry in
            [
                .section: .string("Wall works"),
                .item: .string(entry.item),
                .quantity: .number(entry.value),
                .quantityUnit: .string(entry.unit),
            ]
        }
    }

    private static func wallWorksNotes(_ works: WallWorksSummary) -> [String] {
        guard !works.isEmpty else { return [] }
        return [WallWorksSummary.areaNote, PlanEditText.correctionNote, PlanEditText.safetyNote]
    }

    private static func textRow(_ section: String, _ text: String) -> Row {
        [.section: .string(section), .note: .string(text)]
    }

    /// A room's need before rounding to packs. It has no cost: what is paid is in the
    /// shopping list, so the cost column never counts a product twice.
    private static func needRow(_ line: EstimateLine, in room: EstimateRoomSection, lengthUnit: LengthUnit) -> Row {
        var notes: [String] = []
        if let issue = line.issue?.errorDescription { notes.append(issue) }
        if room.usesAssumedHeight { notes.append(FinishEstimateText.assumedHeightNote) }
        if line.surface == .wall, let missing = room.missingWallsNote(unit: lengthUnit, locale: fileLocale) {
            notes.append(missing)
        }
        var row: Row = [
            .section: .string("Room need"),
            .room: .string(room.name),
            .item: .string(line.surfaceTitle),
            .material: .string(line.material.displayName),
            .product: .string(line.productName),
            .basis: .number(line.basis),
            .basisUnit: .string(line.basisUnit.symbol),
            .note: .string((notes + line.assumptions).joined(separator: " ")),
        ]
        if let need = line.need {
            row.merge(needCells(need)) { _, new in new }
        }
        return row
    }

    private static func needCells(_ need: MaterialNeed) -> Row {
        [
            .net: .number(need.net),
            .waste: .number(need.waste),
            .total: .number(need.total),
            .needUnit: .string(need.unit.symbol),
        ]
    }

    private static func shoppingRow(_ item: ShoppingItem) -> Row {
        var notes: [String] = []
        if let issue = item.issue?.errorDescription { notes.append(issue) }
        if item.unitPrice == nil { notes.append(FinishEstimateText.missingPrice) }
        var row: Row = [
            .section: .string("Shopping list"),
            .material: .string(item.material.displayName),
            .product: .string(item.productName),
            .unitPriceLabel: .string(item.unitPriceLabel),
            .note: .string(notes.joined(separator: " ")),
        ]
        if item.issue == nil {
            row.merge(needCells(item.need)) { _, new in new }
        }
        if let purchase = item.purchase {
            row[.quantity] = .count(purchase.packCount)
            row[.packSize] = packSizeCell(purchase.packs)
            row[.quantityUnit] = .string(purchase.packUnit.label(count: purchase.packCount))
            row[.bought] = .number(purchase.bought)
        }
        row.merge(priceCells(unitPrice: item.unitPrice, cost: item.cost)) { _, new in new }
        return row
    }

    /// The size as a number, or "2 x 5 + 1 x 2.5" for paint bought in several can sizes.
    private static func packSizeCell(_ packs: [PackCount]) -> Cell {
        if packs.count == 1, let pack = packs.first { return .number(pack.size) }
        return .string(packs.map { "\($0.count) x \(decimalText($0.size))" }.joined(separator: " + "))
    }

    private static func furnitureRow(_ furniture: FurnitureCostRow) -> Row {
        var row: Row = [
            .section: .string("Furniture"),
            .item: .string(furniture.name),
            .quantity: .count(furniture.quantity),
            .quantityUnit: .string(furniture.quantity == 1 ? "piece" : "pieces"),
            .unitPriceLabel: .string("per piece"),
            .note: .string(furniture.unitPrice == nil ? FinishEstimateText.missingPrice : ""),
        ]
        row.merge(priceCells(unitPrice: furniture.unitPrice, cost: furniture.cost)) { _, new in new }
        return row
    }

    private static func priceCells(unitPrice: FurniturePrice?, cost: FurniturePrice?) -> Row {
        var row: Row = [:]
        if let unitPrice { row[.unitPrice] = .money(unitPrice.amount) }
        if let cost { row[.cost] = .money(cost.amount) }
        if let code = cost?.currencyCode ?? unitPrice?.currencyCode { row[.currency] = .string(code) }
        return row
    }

    /// One row per currency; currencies are never added up. Without any price there is
    /// still one row, with an empty cost, when prices are missing.
    private static func totalRows(title: String, summary: CostSummary) -> [Row] {
        let base: Row = [
            .section: .string("Total"),
            .item: .string(title),
            .note: .string(summary.isComplete ? "" : FinishEstimateText.incompleteTotal),
        ]
        guard !summary.totals.isEmpty else { return summary.isComplete ? [] : [base] }
        return summary.totals.map { total in
            var row = base
            row[.cost] = .money(total.amount)
            row[.currency] = .string(total.currencyCode)
            return row
        }
    }
}

// MARK: - What both exports take from the bill

/// One line of the exports' totals.
struct EstimateExportTotal: Equatable {
    var title: String
    var summary: CostSummary
}

extension BillOfQuantities {
    /// The grand total, preceded by its two parts when furniture is included.
    var exportTotals: [EstimateExportTotal] {
        let total = EstimateExportTotal(title: "Total", summary: grandTotal)
        guard !furniture.isEmpty else { return [total] }
        return [
            EstimateExportTotal(title: "Materials", summary: materialsTotal),
            EstimateExportTotal(title: "Furniture", summary: furnitureTotal),
            total,
        ]
    }

    /// `notes`, with the two notes every export must carry added when they are missing.
    var exportNotes: [String] {
        let required = [FinishEstimateText.aggregationNote, FinishEstimateText.approximateNote]
        return notes + required.filter { !notes.contains($0) }
    }

    /// The bill's assumptions, then the ones of each product ("Matt white: 2 coats."),
    /// each once.
    var exportAssumptions: [String] {
        let fromRooms = rooms.flatMap { $0.lines }.flatMap { line in
            line.assumptions.map { "\(line.productName): \($0)" }
        }
        let fromItems = shoppingList.flatMap { item in
            item.assumptions.map { "\(item.productName): \($0)" }
        }
        var seen = Set<String>()
        return (assumptions + fromRooms + fromItems).filter { seen.insert($0).inserted }
    }
}
