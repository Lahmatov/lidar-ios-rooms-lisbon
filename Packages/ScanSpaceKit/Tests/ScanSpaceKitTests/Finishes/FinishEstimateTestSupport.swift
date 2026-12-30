import Foundation
@testable import ScanSpaceKit

/// Hand-built measurements for the material estimate tests: nothing here goes through
/// `SurfaceAreaEngine`.
enum FinishEstimateTestSupport {
    static func isClose(_ first: Double, _ second: Double, tolerance: Double = 1e-9) -> Bool {
        abs(first - second) <= tolerance
    }

    static func id(_ number: UInt8) -> UUID {
        UUID(uuid: (0xE5, 0, 0, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
    }

    static func price(_ amount: String, _ currency: String = "EUR") -> FurniturePrice? {
        guard let decimal = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return FurniturePrice(amount: decimal, currencyCode: currency)
    }

    static func total(_ amount: String, _ currency: String = "EUR") -> MoneyTotal {
        MoneyTotal(currencyCode: currency, amount: price(amount, currency)?.amount ?? Decimal(-1))
    }

    /// The left side of wall `number`.
    static func ref(_ number: UInt8) -> WallFaceRef {
        .wall(id: id(number), side: .left)
    }

    static func face(
        _ reference: WallFaceRef,
        length: Double,
        height: Double = 2.5,
        isHeightAssumed: Bool = false,
        openings: [FaceOpening] = []
    ) -> WallFaceMeasurement {
        WallFaceMeasurement(
            face: reference,
            roomID: nil,
            start: PlanPoint(x: 0, z: 0),
            end: PlanPoint(x: length, z: 0),
            length: length,
            height: height,
            isHeightAssumed: isHeightAssumed,
            openings: openings
        )
    }

    /// A door 1 m wide and 2 m high: 2 m².
    static func door(_ number: UInt8 = 200) -> FaceOpening {
        FaceOpening(id: id(number), kind: .door, rect: SurfaceRect(minX: 0.5, maxX: 1.5, minY: 0, maxY: 2))
    }

    /// A window 1 m wide and 0.8 m high, 1 m above the floor: 0.8 m².
    static func window(_ number: UInt8 = 201) -> FaceOpening {
        FaceOpening(id: id(number), kind: .window, rect: SurfaceRect(minX: 1.5, maxX: 2.5, minY: 1, maxY: 1.8))
    }

    /// A 4 x 3 m room, 2.5 m high, with a door in its first wall (walls 11 to 14):
    /// floor 12 m², perimeter 14 m, walls 35 m² gross and 33 m² without the door,
    /// skirting run 13 m.
    static func kitchen(name: String = "Kitchen") -> RoomSurfaceMeasurement {
        RoomSurfaceMeasurement(
            roomID: id(1),
            name: name,
            floorArea: 12,
            perimeter: 14,
            faces: [
                face(ref(11), length: 4, openings: [door()]),
                face(ref(12), length: 3),
                face(ref(13), length: 4),
                face(ref(14), length: 3),
            ]
        )
    }

    /// A room with one wall `length` x `height` and nothing else that has a size.
    static func oneWallRoom(_ number: UInt8, length: Double, height: Double = 2.5) -> RoomSurfaceMeasurement {
        RoomSurfaceMeasurement(
            roomID: id(number),
            name: "Room \(number)",
            floorArea: 0,
            perimeter: 0,
            faces: [face(ref(number + 100), length: length, height: height)]
        )
    }

    /// A room with a floor only.
    static func floorRoom(_ number: UInt8, area: Double) -> RoomSurfaceMeasurement {
        RoomSurfaceMeasurement(roomID: id(number), name: "Room \(number)", floorArea: area, perimeter: 0, faces: [])
    }

    /// One coat, 10 m² per litre and no waste: a tenth of a litre per square metre.
    static func plainPaint(canSizes: [Double] = PaintParameters.defaultCanSizes) -> PaintParameters {
        PaintParameters(coverage: 10, coats: 1, wasteFraction: 0, canSizes: canSizes)
    }
}
