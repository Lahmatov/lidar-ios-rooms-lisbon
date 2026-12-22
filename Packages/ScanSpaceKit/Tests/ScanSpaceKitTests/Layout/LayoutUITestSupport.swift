import Foundation
@testable import ScanSpaceKit

/// Fixtures shared by the manual-layout tests (package layout-ui). Geometry is compared
/// with `PlanLayoutTestSupport.isClose`, never exactly.
enum LayoutUITestSupport {
    static let tolerance = 1e-9
    static let posix = Locale(identifier: "en_US_POSIX")

    static func isClose(_ a: Double, _ b: Double, tolerance: Double = LayoutUITestSupport.tolerance) -> Bool {
        abs(a - b) <= tolerance
    }

    static func isClose(_ a: PlanPoint, _ b: PlanPoint, tolerance: Double = LayoutUITestSupport.tolerance) -> Bool {
        isClose(a.x, b.x, tolerance: tolerance) && isClose(a.z, b.z, tolerance: tolerance)
    }

    static func isClose(_ a: [PlanPoint], _ b: [PlanPoint], tolerance: Double = LayoutUITestSupport.tolerance) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { isClose($0, $1, tolerance: tolerance) }
    }

    /// A 200 × 90 × 80 cm sofa (front +Z) with a fixed id.
    static let sofaID = RoomTestIDs.id(101)
    /// A 100 × 100 × 75 cm table with a fixed id.
    static let tableID = RoomTestIDs.id(102)

    static func sofa(front: FurnitureFront = .positiveZ) -> FurnitureItem {
        FurnitureTestSupport.item(id: sofaID, name: "Sofa", widthCm: 200, depthCm: 90, heightCm: 80, front: front)
    }

    static func table() -> FurnitureItem {
        FurnitureTestSupport.item(
            id: tableID, name: "Table", category: .table, widthCm: 100, depthCm: 100, heightCm: 75
        )
    }

    static func placement(
        _ number: UInt8,
        item: FurnitureItem,
        at position: PlanPoint,
        rotation: Double = 0
    ) -> FurniturePlacement {
        FurniturePlacement(
            id: RoomTestIDs.id(number),
            itemID: item.id,
            position: position,
            rotationDegrees: rotation
        )
    }

    static func resolved(
        _ number: UInt8,
        item: FurnitureItem,
        at position: PlanPoint,
        rotation: Double = 0
    ) -> ResolvedPlacement {
        ResolvedPlacement(placement: placement(number, item: item, at: position, rotation: rotation), item: item)
    }

    /// A decimal from a POSIX string; NaN (never equal to anything) for a typo.
    static func decimal(_ text: String) -> Decimal {
        Decimal(string: text, locale: posix) ?? .nan
    }

    static func price(_ amount: String, _ currency: String) -> FurniturePrice? {
        guard let decimal = Decimal(string: amount, locale: posix) else { return nil }
        return FurniturePrice(amount: decimal, currencyCode: currency)
    }

    /// Two side-by-side rooms: "Studio" (0…4 × 0…3, `RoomTestIDs.room`) and "Bedroom"
    /// (4…7 × 0…3, `RoomTestIDs.id(2)`), with the studio's sofa.
    static func twoRoomPlan() -> FloorPlan {
        var plan = FloorPlan.roomTestStudio()
        plan.rooms.append(FloorPlan.Room(
            id: RoomTestIDs.id(2),
            name: "Bedroom",
            polygon: [
                PlanPoint(x: 4, z: 0), PlanPoint(x: 7, z: 0), PlanPoint(x: 7, z: 3), PlanPoint(x: 4, z: 3),
            ]
        ))
        return plan
    }
}
