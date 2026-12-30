import Foundation

/// Builds the PDF of the estimate: what is on it and in which order. The placing on
/// pages is done by `EstimatePDFLayout`, the drawing by the app.
public enum EstimatePDFContent {
    /// The finished document.
    ///
    /// - Parameter date: printed on the first page and in the plan's title block.
    public static func makeDocument(
        _ input: EstimateExportInput,
        date: Date,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> EstimatePDFDocument {
        EstimatePDFLayout.makeDocument(
            title: documentTitle(input),
            blocks: blocks(for: input, date: date, locale: locale, timeZone: timeZone)
        )
    }

    /// The blocks in reading order, the plan sheet last. Sections without content are
    /// left out.
    public static func blocks(
        for input: EstimateExportInput,
        date: Date,
        locale: Locale = .current,
        timeZone: TimeZone = .current
    ) -> [EstimatePDFBlock] {
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, timeZone: timeZone)
        let builder = EstimatePDFContentBuilder(input: input, dateText: date.formatted(style), locale: locale)
        var blocks: [EstimatePDFBlock] = []
        blocks.append(contentsOf: builder.introduction(title: documentTitle(input)))
        blocks.append(contentsOf: builder.roomSummary())
        blocks.append(contentsOf: builder.roomEstimates())
        blocks.append(contentsOf: builder.shoppingList())
        blocks.append(contentsOf: builder.furniture())
        blocks.append(contentsOf: builder.totals())
        blocks.append(contentsOf: builder.wallWorks())
        blocks.append(contentsOf: builder.texts("Assumptions", input.bill.exportAssumptions))
        blocks.append(contentsOf: builder.texts("Notes", input.bill.exportNotes))
        blocks.append(contentsOf: builder.wallMeasurements())
        blocks.append(contentsOf: builder.openingMeasurements())
        blocks.append(contentsOf: builder.planSheet(title: documentTitle(input)))
        return blocks
    }

    static func documentTitle(_ input: EstimateExportInput) -> String {
        let name = input.scanName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Material estimate" : "Material estimate: \(name)"
    }
}

/// One method per section; each returns its heading and content, or nothing. The wall
/// works section is in `EstimatePDFContent+WallWorks.swift`.
struct EstimatePDFContentBuilder {
    let input: EstimateExportInput
    let dateText: String
    let locale: Locale

    // MARK: Columns (fractions add up to 1)

    private static let roomColumns = [
        EstimatePDFColumn("Room", fraction: 0.30),
        EstimatePDFColumn("Floor", fraction: 0.14, isTrailing: true),
        EstimatePDFColumn("Walls (net)", fraction: 0.15, isTrailing: true),
        EstimatePDFColumn("Perimeter", fraction: 0.16, isTrailing: true),
        EstimatePDFColumn("Ceiling height", fraction: 0.25, isTrailing: true),
    ]
    private static let needColumns = [
        EstimatePDFColumn("Surface", fraction: 0.18),
        EstimatePDFColumn("Product", fraction: 0.24),
        EstimatePDFColumn("Measured", fraction: 0.12, isTrailing: true),
        EstimatePDFColumn("Net", fraction: 0.11, isTrailing: true),
        EstimatePDFColumn("Waste", fraction: 0.11, isTrailing: true),
        EstimatePDFColumn("Total", fraction: 0.11, isTrailing: true),
        EstimatePDFColumn("Cost", fraction: 0.13, isTrailing: true),
    ]
    private static let shoppingColumns = [
        EstimatePDFColumn("Product", fraction: 0.28),
        EstimatePDFColumn("Needed", fraction: 0.13, isTrailing: true),
        EstimatePDFColumn("Buy", fraction: 0.25),
        EstimatePDFColumn("Unit price", fraction: 0.20, isTrailing: true),
        EstimatePDFColumn("Cost", fraction: 0.14, isTrailing: true),
    ]
    private static let furnitureColumns = [
        EstimatePDFColumn("Item", fraction: 0.52),
        EstimatePDFColumn("Quantity", fraction: 0.12, isTrailing: true),
        EstimatePDFColumn("Unit price", fraction: 0.18, isTrailing: true),
        EstimatePDFColumn("Cost", fraction: 0.18, isTrailing: true),
    ]
    private static let wallColumns = [
        EstimatePDFColumn("Room", fraction: 0.34),
        EstimatePDFColumn("Wall", fraction: 0.12),
        EstimatePDFColumn("Length", fraction: 0.16, isTrailing: true),
        EstimatePDFColumn("Height", fraction: 0.22, isTrailing: true),
        EstimatePDFColumn("Openings", fraction: 0.16, isTrailing: true),
    ]
    private static let openingColumns = [
        EstimatePDFColumn("Room", fraction: 0.30),
        EstimatePDFColumn("Wall", fraction: 0.12),
        EstimatePDFColumn("Type", fraction: 0.14),
        EstimatePDFColumn("Width", fraction: 0.15, isTrailing: true),
        EstimatePDFColumn("Height", fraction: 0.15, isTrailing: true),
        EstimatePDFColumn("Area", fraction: 0.14, isTrailing: true),
    ]

    // MARK: Formatting

    func length(_ metres: Double) -> String {
        guard metres.isFinite else { return FinishNumberFormat.placeholder }
        return input.lengthUnit.format(meters: metres, locale: locale)
    }

    func area(_ squareMetres: Double) -> String {
        quantity(squareMetres, .squareMeter)
    }

    private func quantity(_ value: Double, _ unit: QuantityUnit) -> String {
        FinishNumberFormat.quantity(value, unit: unit, locale: locale)
    }

    private func money(_ price: FurniturePrice) -> String {
        FinishNumberFormat.money(price, locale: locale)
    }

    private func height(_ metres: Double, isAssumed: Bool) -> String {
        isAssumed ? "\(length(metres)) (assumed)" : length(metres)
    }

    /// "Paint: Matt white", or only "Paint" for a product with the default name.
    private func product(_ name: String, _ material: EstimateMaterial) -> String {
        name == material.displayName ? name : "\(material.displayName): \(name)"
    }

    func table(_ columns: [EstimatePDFColumn], rows: [[String]]) -> [EstimatePDFBlock] {
        guard !rows.isEmpty else { return [] }
        let header: [EstimatePDFBlock] = [.tableHeader(columns)]
        return header + rows.map { EstimatePDFBlock.tableRow(columns: columns, cells: $0) }
    }

    func section(_ title: String, _ content: [EstimatePDFBlock]) -> [EstimatePDFBlock] {
        guard !content.isEmpty else { return [] }
        let heading: [EstimatePDFBlock] = [.heading(title)]
        return heading + content
    }

    // MARK: Sections

    func introduction(title: String) -> [EstimatePDFBlock] {
        [
            .title(title),
            .keyValue(label: "Date", value: dateText, isEmphasized: false),
            .paragraph(FinishEstimateText.approximateNote),
        ]
    }

    func roomSummary() -> [EstimatePDFBlock] {
        let rooms = input.report.rooms
        let rows = rooms.map { room -> [String] in
            let ceiling = room.ceilingHeight.map { height($0, isAssumed: room.usesAssumedHeight) }
            return [
                room.name,
                area(room.floorArea),
                area(room.wallNetArea(policy: .deductAll)),
                length(room.perimeter),
                ceiling ?? FinishNumberFormat.placeholder,
            ]
        }
        var content = table(Self.roomColumns, rows: rows)
        if rooms.contains(where: { $0.usesAssumedHeight }) {
            content.append(.paragraph("(assumed): \(FinishEstimateText.assumedHeightNote)"))
        }
        for room in rooms {
            guard let note = FinishEstimateText.missingWallsNote(
                metres: room.missingWallLength, unit: input.lengthUnit, locale: locale
            ) else { continue }
            content.append(.paragraph("\(room.name). \(note)"))
        }
        return section("Rooms", content)
    }

    func roomEstimates() -> [EstimatePDFBlock] {
        let content = input.bill.rooms.flatMap { roomEstimate($0) }
        return section("Need by room, before rounding to packs", content)
    }

    private func roomEstimate(_ room: EstimateRoomSection) -> [EstimatePDFBlock] {
        var blocks: [EstimatePDFBlock] = [.subheading(room.name)]
        blocks.append(contentsOf: table(Self.needColumns, rows: room.lines.map { needCells($0) }))
        for line in room.lines {
            guard let issue = line.issue?.errorDescription else { continue }
            blocks.append(.paragraph("\(line.surfaceTitle), \(line.productName): \(issue)"))
        }
        if room.usesAssumedHeight {
            blocks.append(.paragraph(FinishEstimateText.assumedHeightNote))
        }
        let hasWallRow = room.lines.contains { $0.surface == .wall }
        if hasWallRow, let note = room.missingWallsNote(unit: input.lengthUnit, locale: locale) {
            blocks.append(.paragraph(note))
        }
        blocks.append(contentsOf: summary("Subtotal", room.subtotal, isEmphasized: false))
        return blocks
    }

    private func needCells(_ line: EstimateLine) -> [String] {
        let none = FinishNumberFormat.placeholder
        let need = line.need
        let cost = line.cost.map { money($0) } ?? (line.isPriceMissing ? FinishEstimateText.missingPrice : none)
        return [
            line.surfaceTitle,
            product(line.productName, line.material),
            quantity(line.basis, line.basisUnit),
            need.map { quantity($0.net, $0.unit) } ?? none,
            need.map { quantity($0.waste, $0.unit) } ?? none,
            need.map { quantity($0.total, $0.unit) } ?? none,
            cost,
        ]
    }

    func shoppingList() -> [EstimatePDFBlock] {
        let items = input.bill.shoppingList
        var content = table(Self.shoppingColumns, rows: items.map { shoppingCells($0) })
        for item in items {
            guard let issue = item.issue?.errorDescription else { continue }
            content.append(.paragraph("\(item.productName): \(issue)"))
        }
        return section("Shopping list", content)
    }

    private func shoppingCells(_ item: ShoppingItem) -> [String] {
        let none = FinishNumberFormat.placeholder
        let unitPrice = item.unitPrice.map { "\(money($0)) \(item.unitPriceLabel)" }
        return [
            product(item.productName, item.material),
            item.issue == nil ? quantity(item.need.total, item.need.unit) : none,
            item.purchase.map { purchaseText($0, unit: item.need.unit) } ?? none,
            unitPrice ?? FinishEstimateText.missingPrice,
            item.cost.map { money($0) } ?? none,
        ]
    }

    /// "2 cans of 5 L + 1 can of 2.5 L"; kilograms as "3 kg".
    private func purchaseText(_ purchase: PurchaseQuantity, unit: QuantityUnit) -> String {
        guard purchase.packUnit != .kilogram else { return quantity(purchase.bought, .kilogram) }
        let parts = purchase.packs.map { pack in
            "\(pack.count) \(purchase.packUnit.label(count: pack.count)) of \(quantity(pack.size, unit))"
        }
        return parts.isEmpty ? FinishNumberFormat.placeholder : parts.joined(separator: " + ")
    }

    func furniture() -> [EstimatePDFBlock] {
        let rows = input.bill.furniture.map { row -> [String] in
            [
                row.name,
                "\(row.quantity)",
                row.unitPrice.map { money($0) } ?? FinishEstimateText.missingPrice,
                row.cost.map { money($0) } ?? FinishNumberFormat.placeholder,
            ]
        }
        return section("Furniture", table(Self.furnitureColumns, rows: rows))
    }

    func totals() -> [EstimatePDFBlock] {
        let entries = input.bill.exportTotals
        let content = entries.flatMap { entry in
            summary(entry.title, entry.summary, isEmphasized: entry == entries.last)
        }
        return section("Totals", content)
    }

    /// One line per currency (never added up), then a line when prices are missing.
    private func summary(_ title: String, _ summary: CostSummary, isEmphasized: Bool) -> [EstimatePDFBlock] {
        let lines = summary.totals.map { total in
            EstimatePDFBlock.keyValue(
                label: "\(title) (\(total.currencyCode))",
                value: FinishNumberFormat.money(total, locale: locale),
                isEmphasized: isEmphasized
            )
        }
        guard !summary.isComplete else { return lines }
        let incomplete: [EstimatePDFBlock] = [.paragraph("\(title). \(FinishEstimateText.incompleteTotal).")]
        return lines + incomplete
    }

    func texts(_ title: String, _ texts: [String]) -> [EstimatePDFBlock] {
        section(title, texts.map { EstimatePDFBlock.paragraph($0) })
    }

    // MARK: Measurements

    func wallMeasurements() -> [EstimatePDFBlock] {
        let rows = input.report.rooms.flatMap { room -> [[String]] in
            let names = wallNames(in: room)
            return room.faces.map { face -> [String] in
                [
                    room.name,
                    names[face.face] ?? FinishNumberFormat.placeholder,
                    length(face.length),
                    height(face.height, isAssumed: face.isHeightAssumed),
                    area(face.allOpeningsArea),
                ]
            }
        }
        return section("Measurements: walls", table(Self.wallColumns, rows: rows))
    }

    /// An opening in a partition is listed for both rooms, as it cuts both faces.
    func openingMeasurements() -> [EstimatePDFBlock] {
        var rows: [[String]] = []
        for room in input.report.rooms {
            let names = wallNames(in: room)
            for face in room.faces {
                for opening in face.openings {
                    rows.append([
                        room.name,
                        names[face.face] ?? FinishNumberFormat.placeholder,
                        typeName(opening.kind),
                        length(opening.rect.width),
                        length(opening.rect.height),
                        area(opening.area),
                    ])
                }
            }
        }
        return section("Measurements: doors, windows and openings", table(Self.openingColumns, rows: rows))
    }

    /// "Wall 1", … as in the finishes editor. A wall side the room passes twice has two
    /// rows with the same name.
    private func wallNames(in room: RoomSurfaceMeasurement) -> [WallFaceRef: String] {
        var names: [WallFaceRef: String] = [:]
        for (index, side) in room.wallSides.enumerated() { names[side] = "Wall \(index + 1)" }
        return names
    }

    private func typeName(_ kind: FloorPlan.WallFeature.Kind) -> String {
        switch kind {
        case .door: "Door"
        case .window: "Window"
        case .opening: "Opening"
        }
    }

    func planSheet(title: String) -> [EstimatePDFBlock] {
        let sheet = PlanSheetLayout.make(
            plan: input.plan, changes: input.planChanges, report: input.report, title: title, dateText: dateText,
            lengthUnit: input.lengthUnit, locale: locale
        )
        return sheet.map { [EstimatePDFBlock.planSheet($0)] } ?? []
    }
}
