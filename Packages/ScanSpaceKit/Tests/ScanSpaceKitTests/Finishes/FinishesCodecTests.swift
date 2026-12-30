import Foundation
import Testing
@testable import ScanSpaceKit

struct FinishesCodecTests {
    private let roomID = UUID()
    private let wallID = UUID()

    /// Every kind, both sides of a wall, a room edge and prices.
    private func fullDocument() throws -> FinishesDocument {
        let price = try #require(FurniturePrice(amount: Decimal(1299) / Decimal(100), currencyCode: "EUR"))
        var tile = TileParameters(pattern: .diagonal)
        tile.grout = GroutParameters(pricePerKilogram: price)
        let room = RoomFinishes(
            roomID: roomID,
            wallDefault: FinishSpec(product: .paint(PaintParameters()), name: "Matt white", unitPrice: price),
            wallOverrides: [
                WallFaceFinish(face: .wall(id: wallID, side: .left), finish: FinishSpec(product: .wallpaper(WallpaperParameters()))),
                WallFaceFinish(face: .wall(id: wallID, side: .right), finish: FinishSpec(product: .tile(tile))),
                WallFaceFinish(face: .roomEdge(roomID: roomID, index: 2), finish: FinishSpec(kind: .noFinish)),
            ],
            floor: FinishSpec(product: .plank(PlankParameters(pattern: .herringbone))),
            ceiling: FinishSpec(kind: .paint),
            skirting: FinishSpec(product: .skirting(SkirtingParameters()), unitPrice: price)
        )
        return FinishesDocument(rooms: [room], assumedWallHeight: 2.7)
    }

    private func room(with spec: FinishSpec) -> FinishesDocument {
        FinishesDocument(rooms: [RoomFinishes(roomID: roomID, floor: spec)])
    }

    private func decodingError(_ data: Data) -> FinishesError? {
        do {
            _ = try FinishesCodec.decode(data)
            return nil
        } catch {
            return error as? FinishesError
        }
    }

    private func isUnreadable(_ text: String) -> Bool {
        guard case .unreadable = decodingError(Data(text.utf8)) else { return false }
        return true
    }

    private func floorJSON(kind: String) -> String {
        """
        {"schemaVersion":1,"assumedWallHeight":2.5,"rooms":[{"roomID":"\(roomID.uuidString)","wallOverrides":[],\
        "floor":{"kind":"\(kind)","name":"Oak","color":{"red":0.5,"green":0.5,"blue":0.5}}}]}
        """
    }

    private func edgeJSON(index: Int) -> String {
        """
        {"schemaVersion":1,"assumedWallHeight":2.5,"rooms":[{"roomID":"\(roomID.uuidString)","wallOverrides":[\
        {"face":{"roomEdge":{"roomID":"\(roomID.uuidString)","index":\(index)}},\
        "finish":{"kind":"paint","name":"A","color":{"red":0,"green":0,"blue":0}}}]}]}
        """
    }

    @Test func roundTripsAFullDocument() throws {
        let document = try fullDocument()
        let decoded = try FinishesCodec.decode(FinishesCodec.encode(document))
        #expect(decoded == document)
    }

    @Test func writesStablePrettyPrintedSortedJSON() throws {
        let document = try fullDocument()
        let data = try FinishesCodec.encode(document)
        let again = try FinishesCodec.encode(FinishesCodec.decode(data))
        #expect(again == data)

        let text = try #require(String(data: data, encoding: .utf8))
        let isMultiline = text.contains("\n")
        #expect(isMultiline)
        let height = try #require(text.range(of: "\"assumedWallHeight\""))
        let rooms = try #require(text.range(of: "\"rooms\""))
        let version = try #require(text.range(of: "\"schemaVersion\""))
        #expect(height.lowerBound < rooms.lowerBound)
        #expect(rooms.lowerBound < version.lowerBound)
    }

    @Test func alwaysWritesTheCurrentSchemaVersion() throws {
        let data = try FinishesCodec.encode(FinishesDocument(schemaVersion: 0))
        let decoded = try FinishesCodec.decode(data)
        #expect(decoded.schemaVersion == FinishesDocument.currentSchemaVersion)
    }

    @Test func aNewerVersionIsReportedAsSuch() {
        // Also when the rest would not decode as today's document.
        let error = decodingError(Data(#"{"schemaVersion":2,"somethingNew":true}"#.utf8))
        #expect(error == FinishesError.unsupportedSchemaVersion(2))
    }

    @Test func versionZeroAndGarbageAreUnreadable() {
        let zero = isUnreadable(#"{"schemaVersion":0,"assumedWallHeight":2.5,"rooms":[]}"#)
        let garbage = isUnreadable("not json")
        let empty = isUnreadable("")
        let other = isUnreadable(#"{"hello":1}"#)
        #expect(zero)
        #expect(garbage)
        #expect(empty)
        #expect(other)
    }

    @Test func oversizedDataIsRefused() {
        let error = decodingError(Data(count: FinishesLimits.maxFileBytes + 1))
        #expect(error == FinishesError.unreadable("The file is too large."))
    }

    @Test func anUnknownKindIsUnreadable() throws {
        let control = try FinishesCodec.decode(Data(floorJSON(kind: "plank").utf8))
        #expect(control.rooms.count == 1)
        let unknown = isUnreadable(floorJSON(kind: "carpet"))
        #expect(unknown)
    }

    @Test func aNegativeOrImpossibleEdgeIndexIsRefused() throws {
        let control = try FinishesCodec.decode(Data(edgeJSON(index: 0).utf8))
        #expect(control.rooms.count == 1)
        let negative = isUnreadable(edgeJSON(index: -1))
        let huge = isUnreadable(edgeJSON(index: FloorPlanCodec.maxPolygonPoints))
        #expect(negative)
        #expect(huge)
    }

    @Test(arguments: [Double.nan, Double.infinity, 1.4, 6.1])
    func aBadAssumedHeightIsNotWritten(height: Double) {
        let document = FinishesDocument(assumedWallHeight: height)
        #expect(throws: FinishesError.writeFailed("The assumed wall height is out of range.")) {
            try FinishesCodec.encode(document)
        }
    }

    @Test func outOfRangeValuesAreRefusedInBothDirections() {
        var spec = FinishSpec(kind: .plank)
        spec.plank = PlankParameters(areaPerPack: 0)
        #expect(throws: FinishesError.writeFailed("A finish has a value that is out of range.")) {
            try FinishesCodec.encode(room(with: spec))
        }
        let outOfRange = isUnreadable(#"{"schemaVersion":1,"assumedWallHeight":60,"rooms":[]}"#)
        #expect(outOfRange)
    }

    @Test func aNameThatIsTooLongIsRefused() {
        let longest = String(repeating: "a", count: FinishSpec.maxNameLength)
        #expect(room(with: FinishSpec(kind: .plank, name: longest)).validationFailure == nil)
        let tooLong = FinishSpec(kind: .plank, name: longest + "a")
        #expect(room(with: tooLong).validationFailure == "A finish has a value that is out of range.")
    }

    @Test func tooManyRoomsOrWallFinishesAreRefused() {
        let rooms = (0...FinishesLimits.maxRooms).map { _ in RoomFinishes(roomID: UUID()) }
        #expect(FinishesDocument(rooms: rooms).validationFailure == "It has too many rooms.")

        let overrides = (0...FinishesLimits.maxWallOverridesPerRoom).map { index in
            WallFaceFinish(face: .roomEdge(roomID: roomID, index: index), finish: FinishSpec(kind: .paint))
        }
        let crowded = FinishesDocument(rooms: [RoomFinishes(roomID: roomID, wallOverrides: overrides)])
        #expect(crowded.validationFailure == "A room has too many wall finishes.")
    }
}
