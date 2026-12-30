import Foundation
import Testing
@testable import ScanSpaceKit

/// Hand-built estimates for the export tests: they do not run the area engine or the
/// estimator, so the expected numbers are the ones written here.
enum EstimateExportTestSupport {
    static let posix = Locale(identifier: "en_US_POSIX")
    static let utc = TimeZone(secondsFromGMT: 0) ?? .current

    static func price(_ amount: String, _ currency: String = "EUR") throws -> FurniturePrice {
        let decimal = try #require(Decimal(string: amount, locale: posix))
        return try #require(FurniturePrice(amount: decimal, currencyCode: currency))
    }

    static func total(_ amount: String, _ currency: String) throws -> MoneyTotal {
        MoneyTotal(currencyCode: currency, amount: try #require(Decimal(string: amount, locale: posix)))
    }

    static func productKey(_ name: String = "matt white") -> FinishProductKey {
        FinishProductKey(kind: .paint, name: name, color: FinishSpec.defaultColor(for: .paint), unitPrice: nil, pack: [5])
    }

    /// Wall paint: 24 m² need 4 L net and 0.4 L waste.
    static func line(
        product: String = "Matt white",
        need: MaterialNeed? = MaterialNeed(unit: .litre, net: 4, waste: 0.4),
        issue: FinishCalculationError? = nil,
        assumptions: [String] = []
    ) -> EstimateLine {
        EstimateLine(
            id: "line-\(product)", material: .paint, surfaceTitle: "Walls", productName: product,
            productKey: productKey(), basis: 24, basisUnit: .squareMeter, need: need,
            issue: issue, assumptions: assumptions
        )
    }

    static func room(
        _ name: String = "Kitchen",
        lines: [EstimateLine] = [EstimateExportTestSupport.line()],
        usesAssumedHeight: Bool = false,
        subtotal: CostSummary = .zero
    ) -> EstimateRoomSection {
        EstimateRoomSection(
            id: name, roomID: nil, name: name, floorArea: 12, wallArea: 24, perimeter: 14,
            ceilingHeight: 2.5, usesAssumedHeight: usesAssumedHeight, lines: lines, subtotal: subtotal
        )
    }

    /// 4.4 L of paint, bought as `packs`.
    static func item(
        _ name: String = "Matt white",
        packs: [PackCount] = [PackCount(size: 5, count: 1)],
        unitPrice: FurniturePrice? = nil,
        cost: FurniturePrice? = nil
    ) -> ShoppingItem {
        ShoppingItem(
            id: name, material: .paint, productName: name, color: FinishSpec.defaultColor(for: .paint),
            need: MaterialNeed(unit: .litre, net: 4, waste: 0.4),
            purchase: PurchaseQuantity(packUnit: .can, packs: packs),
            unitPrice: unitPrice, unitPriceLabel: "per litre", cost: cost, roomCount: 1
        )
    }

    static func input(
        name: String = "Flat",
        plan: FloorPlan = .empty,
        report: PlanSurfaceReport = .empty,
        bill: BillOfQuantities = .empty,
        unit: LengthUnit = .cm,
        changes: PlanChangeSet = .none
    ) -> EstimateExportInput {
        EstimateExportInput(
            scanName: name, plan: plan, report: report, bill: bill, lengthUnit: unit,
            planChanges: changes, wallWorks: WallWorksSummary.make(changes: changes)
        )
    }

    // MARK: Plans

    static let roomID = RoomTestIDs.id(200)

    /// One rectangular room from the origin, with walls 0.1 m thick on its outline.
    static func rectanglePlan(width: Double, depth: Double) -> FloorPlan {
        let corners = [
            PlanPoint(x: 0, z: 0), PlanPoint(x: width, z: 0),
            PlanPoint(x: width, z: depth), PlanPoint(x: 0, z: depth),
        ]
        let walls = corners.indices.map { index in
            FloorPlan.Wall(
                id: RoomTestIDs.id(UInt8(201 + index)), roomID: roomID,
                start: corners[index], end: corners[(index + 1) % corners.count],
                thickness: 0.1, height: 2.5
            )
        }
        return FloorPlan(rooms: [FloorPlan.Room(id: roomID, name: "Studio", polygon: corners)], walls: walls)
    }

    /// What the area engine would report for `rectanglePlan`, with a door of 0.9 x 2 m in
    /// the first wall.
    static func rectangleReport(width: Double, depth: Double, isAssumed: Bool = false) -> PlanSurfaceReport {
        let door = FaceOpening(
            id: RoomTestIDs.id(210), kind: .door, rect: SurfaceRect(minX: 1, maxX: 1.9, minY: 0, maxY: 2)
        )
        let face = WallFaceMeasurement(
            face: .wall(id: RoomTestIDs.id(201), side: .right), roomID: roomID,
            start: PlanPoint(x: 0, z: 0), end: PlanPoint(x: width, z: 0),
            length: width, height: 2.5, isHeightAssumed: isAssumed, openings: [door]
        )
        let room = RoomSurfaceMeasurement(
            roomID: roomID, name: "Studio", floorArea: width * depth, perimeter: 2 * (width + depth),
            faces: [face], usesAssumedHeight: isAssumed
        )
        return PlanSurfaceReport(rooms: [room])
    }

    // MARK: CSV

    /// The rows of an RFC 4180 file. Works on scalars, because "\r\n" is one `Character`.
    static func parseCSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = String.UnicodeScalarView()
        var isQuoted = false
        let scalars = Array(text.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            let next: Unicode.Scalar? = index + 1 < scalars.count ? scalars[index + 1] : nil
            if isQuoted {
                if scalar == "\"", next == "\"" {
                    field.append(scalar)
                    index += 1
                } else if scalar == "\"" {
                    isQuoted = false
                } else {
                    field.append(scalar)
                }
            } else if scalar == "\"" {
                isQuoted = true
            } else if scalar == "," {
                row.append(String(field))
                field = String.UnicodeScalarView()
            } else if scalar == "\r", next == "\n" {
                row.append(String(field))
                field = String.UnicodeScalarView()
                rows.append(row)
                row = []
                index += 1
            } else {
                field.append(scalar)
            }
            index += 1
        }
        return rows
    }

    /// The data rows as column title → value.
    static func csvRows(_ input: EstimateExportInput) throws -> [[String: String]] {
        let data = EstimateCSVWriter.makeCSV(input, includesByteOrderMark: false)
        let rows = parseCSV(String(decoding: data, as: UTF8.self))
        let header = try #require(rows.first)
        return rows.dropFirst().map { Dictionary(zip(header, $0), uniquingKeysWith: { first, _ in first }) }
    }
}
