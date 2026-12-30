import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FinishEstimator rows and shopping list")
struct FinishEstimatorTests {
    typealias Support = FinishEstimateTestSupport

    private func report(_ rooms: RoomSurfaceMeasurement...) -> PlanSurfaceReport {
        PlanSurfaceReport(rooms: rooms)
    }

    private func document(_ rooms: RoomFinishes...) -> FinishesDocument {
        FinishesDocument(rooms: rooms)
    }

    private func paint(_ name: String = "White", canSizes: [Double] = PaintParameters.defaultCanSizes) -> FinishSpec {
        FinishSpec(product: .paint(Support.plainPaint(canSizes: canSizes)), name: name)
    }

    // MARK: Rows

    @Test("nothing chosen gives the empty bill")
    func emptyDocument() {
        let bill = FinishEstimator.makeBill(document: .empty, report: report(Support.kitchen()))
        #expect(bill == BillOfQuantities.empty)
        #expect(bill.isEmpty)
        #expect(bill.notes == [FinishEstimateText.aggregationNote, FinishEstimateText.approximateNote])
    }

    @Test("every surface of a room gets a row with its measured basis and unrounded need")
    func allSurfaces() throws {
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            wallDefault: FinishSpec(kind: .paint),
            floor: FinishSpec(kind: .plank),
            ceiling: FinishSpec(kind: .paint, name: "Ceiling white"),
            skirting: FinishSpec(kind: .skirting)
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))

        let section = try #require(bill.rooms.first)
        #expect(bill.rooms.count == 1)
        #expect(section.name == "Kitchen")
        #expect(section.roomID == Support.id(1))
        #expect(Support.isClose(section.wallArea, 33))
        #expect(!section.usesAssumedHeight)
        #expect(section.lines.map { $0.surfaceTitle } == ["Walls", "Floor", "Ceiling", "Skirting"])
        #expect(section.lines.map { $0.material } == [.paint, .plank, .paint, .skirting])
        #expect(section.lines.map { $0.basisUnit } == [.squareMeter, .squareMeter, .squareMeter, .meter])
        // Walls 35 - 2 = 33 m², floor and ceiling 12 m², skirting 14 - 1 = 13 m.
        // Needs: 33 x 2 / 12 x 1.1 = 6.05 L; 12 x 1.1 = 13.2 m²; 12 x 2 / 12 x 1.1 = 2.2 L;
        // 13 x 1.1 = 14.3 m.
        let expectedBases: [Double] = [33, 12, 12, 13]
        let expectedNeeds: [Double] = [6.05, 13.2, 2.2, 14.3]
        for (index, line) in section.lines.enumerated() {
            let need = try #require(line.need)
            #expect(Support.isClose(line.basis, expectedBases[index]), "\(line.surfaceTitle)")
            #expect(Support.isClose(need.total, expectedNeeds[index]), "\(line.surfaceTitle)")
            #expect(!line.assumptions.isEmpty, "\(line.surfaceTitle)")
            #expect(line.issue == nil)
        }
        #expect(Set(section.lines.map { $0.id }).count == 4)
        let again = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))
        #expect(bill == again)
    }

    @Test("walls are grouped by finish: the default and an override in tile with its grout")
    func wallOverride() throws {
        let tile = FinishSpec(kind: .tile, name: "Metro")
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            wallDefault: FinishSpec(kind: .paint),
            wallOverrides: [WallFaceFinish(face: Support.ref(12), finish: tile)]
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))

        let lines = try #require(bill.rooms.first).lines
        try #require(lines.count == 3)
        #expect(lines.map { $0.surfaceTitle } == ["Walls (3 of 4)", "Walls (1 of 4)", "Walls (1 of 4)"])
        #expect(lines.map { $0.material } == [.paint, .tile, .grout])
        // Tiled wall 3 x 2.5 = 7.5 m², the others 33 - 7.5 = 25.5 m².
        #expect(Support.isClose(lines[0].basis, 25.5))
        #expect(Support.isClose(lines[1].basis, 7.5))
        // 7.5 m² x 0.216 kg = 1.62 kg, + 10 % = 1.782 kg.
        let grout = try #require(lines[2].need)
        #expect(Support.isClose(grout.total, 1.782))
        #expect(lines[2].productName == "Metro")
        #expect(Set(lines.map { $0.id }).count == 3)
        #expect(bill.shoppingList.map { $0.material } == [.paint, .tile, .grout])
        // 1.782 kg -> 2 kg.
        #expect(bill.shoppingList.last?.purchase?.packCount == 2)
    }

    @Test("a tile without grout has no grout row")
    func tileWithoutGrout() {
        let tile = FinishSpec(product: .tile(TileParameters(grout: nil)))
        let bill = FinishEstimator.makeBill(
            document: document(RoomFinishes(roomID: Support.id(1), floor: tile)),
            report: report(Support.kitchen())
        )
        #expect(bill.shoppingList.map { $0.material } == [.tile])
    }

    @Test("a face switched off with the no-finish kind is not painted")
    func deliberateNoFinish() throws {
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            wallDefault: paint(),
            wallOverrides: [WallFaceFinish(face: Support.ref(11), finish: FinishSpec(kind: .noFinish))],
            floor: FinishSpec(kind: .noFinish)
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))
        let lines = try #require(bill.rooms.first).lines
        // Without wall 11 (4 m): 3 + 4 + 3 = 10 m x 2.5 m = 25 m².
        #expect(lines.map { $0.surfaceTitle } == ["Walls (3 of 4)"])
        #expect(Support.isClose(lines.first?.basis ?? -1, 25))
    }

    @Test("parameters left over from another kind do not split the walls")
    func leftoverParameters() throws {
        var edited = paint()
        edited.tile = TileParameters(piecesPerBox: 3)
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            wallDefault: paint(),
            wallOverrides: [WallFaceFinish(face: Support.ref(12), finish: edited)]
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))
        let section = try #require(bill.rooms.first)
        #expect(section.lines.map { $0.surfaceTitle } == ["Walls"])
    }

    @Test("a small window stays in the area when the policy ignores small openings")
    func smallOpenings() throws {
        // Wall 4 x 2.5 = 10 m² with a 2 m² door and a 0.8 m² window: 8 m² when openings
        // under 1 m² are ignored, 7.2 m² when all are deducted.
        var room = Support.oneWallRoom(2, length: 4)
        room.faces[0].openings = [Support.door(), Support.window()]
        var parameters = Support.plainPaint()
        for (policy, expected) in [(OpeningsPolicy(mode: .ignoreSmall), 8.0), (OpeningsPolicy.deductAll, 7.2)] {
            parameters.openings = policy
            let finishes = RoomFinishes(roomID: Support.id(2), wallDefault: FinishSpec(product: .paint(parameters)))
            let bill = FinishEstimator.makeBill(document: document(finishes), report: report(room))
            let line = try #require(bill.rooms.first?.lines.first)
            #expect(Support.isClose(line.basis, expected))
        }
    }

    @Test("rooms and faces that are not in the plan, and walls without a room, are ignored")
    func danglingReferences() {
        let gone = RoomFinishes(roomID: Support.id(99), wallDefault: paint(), floor: FinishSpec(kind: .plank))
        let kitchen = RoomFinishes(
            roomID: Support.id(1),
            wallOverrides: [WallFaceFinish(face: Support.ref(250), finish: paint())]
        )
        var loose = Support.oneWallRoom(3, length: 4)
        loose.roomID = nil
        let bill = FinishEstimator.makeBill(document: document(gone, kitchen), report: report(Support.kitchen(), loose))
        #expect(bill == BillOfQuantities.empty)
    }

    @Test("a surface without a size, or a finish that does not belong on it, has no row")
    func skippedSurfaces() {
        // The one-wall room has no floor area; plank flooring does not go on walls.
        let finishes = RoomFinishes(
            roomID: Support.id(2),
            wallDefault: FinishSpec(kind: .plank),
            floor: FinishSpec(kind: .plank),
            skirting: FinishSpec(kind: .skirting)
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.oneWallRoom(2, length: 4)))
        #expect(bill.isEmpty)
    }

    @Test("a room without walls is flagged on its wall rows and in the bill")
    func assumedHeight() throws {
        // A 4 m edge with the assumed 2.4 m: 9.6 m².
        let edge = Support.face(.roomEdge(roomID: Support.id(4), index: 0), length: 4, height: 2.4, isHeightAssumed: true)
        let room = RoomSurfaceMeasurement(
            roomID: Support.id(4), name: "Hall", floorArea: 5, perimeter: 9, faces: [edge], usesAssumedHeight: true
        )
        let finishes = RoomFinishes(roomID: Support.id(4), wallDefault: paint(), floor: FinishSpec(kind: .plank))
        var doc = document(finishes)
        doc.assumedWallHeight = 2.4
        let bill = FinishEstimator.makeBill(document: doc, report: report(room))

        let section = try #require(bill.rooms.first)
        try #require(section.lines.count == 2)
        #expect(section.usesAssumedHeight)
        #expect(Support.isClose(section.lines[0].basis, 9.6))
        #expect(section.lines[0].assumptions.contains(FinishEstimateText.assumedHeightNote))
        #expect(!section.lines[1].assumptions.contains(FinishEstimateText.assumedHeightNote))
        let mentionsHeight = bill.assumptions.contains { $0.contains("assumed wall height") }
        #expect(mentionsHeight)
    }

    // MARK: Errors in rows

    @Test("a wall taller than a roll becomes an issue, not a number")
    func tallWall() throws {
        let finishes = RoomFinishes(roomID: Support.id(2), wallDefault: FinishSpec(kind: .wallpaper))
        let bill = FinishEstimator.makeBill(
            document: document(finishes),
            report: report(Support.oneWallRoom(2, length: 2, height: 10))
        )
        // 10 + 0.1 m of trim on a roll of 10.05 m.
        let expected = FinishCalculationError.wallTallerThanRoll(cutLength: 10.0 + 0.1, rollLength: 10.05)
        let line = try #require(bill.rooms.first?.lines.first)
        #expect(line.issue == expected)
        #expect(line.need == nil)
        #expect(!line.isPriceMissing)
        let item = try #require(bill.shoppingList.first)
        #expect(item.issue == expected)
        #expect(item.purchase == nil)
        #expect(item.need.unit == .meter)
        #expect(!bill.materialsTotal.isComplete)
    }

    @Test("a face or floor that is not finite is an issue, and the numbers stay finite")
    func unusableMeasurement() throws {
        var room = Support.floorRoom(2, area: Double.nan)
        room.faces = [Support.face(Support.ref(1), length: Double.nan)]
        let finishes = RoomFinishes(roomID: Support.id(2), wallDefault: paint(), floor: FinishSpec(kind: .plank))
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(room))
        let lines = try #require(bill.rooms.first).lines
        #expect(lines.count == 2)
        for line in lines {
            #expect(line.issue == .invalidMeasurement)
            #expect(line.basis == 0.0)
        }
    }

    @Test("tile values that cannot be used are reported once, without a grout row")
    func invalidTile() throws {
        let tile = FinishSpec(product: .tile(TileParameters(piecesPerBox: 0)))
        let bill = FinishEstimator.makeBill(
            document: document(RoomFinishes(roomID: Support.id(1), floor: tile)),
            report: report(Support.kitchen())
        )
        let lines = try #require(bill.rooms.first).lines
        #expect(lines.map { $0.material } == [.tile])
        #expect(lines.first?.issue != nil)
        #expect(bill.shoppingList.first?.purchase == nil)
    }

    // MARK: Aggregation before rounding

    @Test("two rooms with the same paint share one can")
    func paintAcrossRooms() throws {
        // 23 m² -> 2.3 L and 19 m² -> 1.9 L. Alone each room takes a 2.5 L can; together
        // 4.2 L take one 5 L can.
        let spec = FinishSpec(product: .paint(Support.plainPaint(canSizes: [2.5, 5])), name: "White")
        let bill = FinishEstimator.makeBill(
            document: document(
                RoomFinishes(roomID: Support.id(2), ceiling: spec),
                RoomFinishes(roomID: Support.id(3), ceiling: spec)
            ),
            report: report(Support.floorRoom(2, area: 23), Support.floorRoom(3, area: 19))
        )
        #expect(bill.rooms.count == 2)
        let item = try #require(bill.shoppingList.first)
        #expect(bill.shoppingList.count == 1)
        #expect(Support.isClose(item.need.total, 4.2))
        #expect(item.purchase?.packs == [PackCount(size: 5, count: 1)])
        #expect(item.roomCount == 2)
    }

    @Test("adding up first buys less than rounding every room")
    func aggregationSavesPaint() throws {
        // 1.2 L and 1.3 L alone are 2 x 1 L each (4 L); together 2.5 L are one can.
        let bill = FinishEstimator.makeBill(
            document: document(
                RoomFinishes(roomID: Support.id(2), ceiling: paint()),
                RoomFinishes(roomID: Support.id(3), ceiling: paint(" white "))
            ),
            report: report(Support.floorRoom(2, area: 12), Support.floorRoom(3, area: 13))
        )
        // "White" and " white " are the same product.
        let item = try #require(bill.shoppingList.first)
        #expect(bill.shoppingList.count == 1)
        #expect(item.purchase?.packs == [PackCount(size: 2.5, count: 1)])
    }

    @Test("walls and ceiling of one room in the same paint count as one room")
    func sameRoomTwice() throws {
        let finishes = RoomFinishes(roomID: Support.id(1), wallDefault: paint(), ceiling: paint())
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))
        let item = try #require(bill.shoppingList.first)
        // 33 m² + 12 m² = 45 m² -> 4.5 L.
        #expect(bill.shoppingList.count == 1)
        #expect(Support.isClose(item.need.total, 4.5))
        #expect(item.roomCount == 1)
    }

    @Test("wallpaper strips of all rooms are packed together, with one reserve roll")
    func wallpaperAcrossRooms() throws {
        // Each room: 2 m / 0.53 = 3.77 -> 4 strips of 2.6 m, 3 strips per roll: 2 rolls,
        // with a reserve 3. Together: 8 strips -> 3 rolls + 1 reserve = 4, not 6.
        let spec = FinishSpec(kind: .wallpaper)
        let bill = FinishEstimator.makeBill(
            document: document(
                RoomFinishes(roomID: Support.id(2), wallDefault: spec),
                RoomFinishes(roomID: Support.id(3), wallDefault: spec)
            ),
            report: report(Support.oneWallRoom(2, length: 2), Support.oneWallRoom(3, length: 2))
        )
        let item = try #require(bill.shoppingList.first)
        #expect(item.need.strips.map { $0.count } == [8])
        #expect(item.purchase?.packCount == 4)
        #expect(item.assumptions.contains("Includes 1 reserve roll."))
    }

    @Test("the largest reserve any room asks for is used once")
    func largestReserve() throws {
        let one = FinishSpec(product: .wallpaper(WallpaperParameters(reserveRolls: 1)))
        let two = FinishSpec(product: .wallpaper(WallpaperParameters(reserveRolls: 2)))
        let bill = FinishEstimator.makeBill(
            document: document(
                RoomFinishes(roomID: Support.id(2), wallDefault: one),
                RoomFinishes(roomID: Support.id(3), wallDefault: two)
            ),
            report: report(Support.oneWallRoom(2, length: 2), Support.oneWallRoom(3, length: 2))
        )
        // The reserve is not part of the product: one item with 3 + 2 rolls.
        #expect(bill.shoppingList.count == 1)
        #expect(bill.shoppingList.first?.purchase?.packCount == 5)
    }

    @Test("an item with one failed room buys for the others and stays incomplete")
    func mixedItem() throws {
        let spec = FinishSpec(kind: .wallpaper, unitPrice: Support.price("20"))
        let bill = FinishEstimator.makeBill(
            document: document(
                RoomFinishes(roomID: Support.id(2), wallDefault: spec),
                RoomFinishes(roomID: Support.id(3), wallDefault: spec)
            ),
            report: report(Support.oneWallRoom(2, length: 2), Support.oneWallRoom(3, length: 2, height: 11))
        )
        let item = try #require(bill.shoppingList.first)
        #expect(bill.shoppingList.count == 1)
        // 4 strips -> 2 rolls + 1 reserve = 3 x 20 EUR.
        #expect(item.purchase?.packCount == 3)
        #expect(item.issue != nil)
        #expect(item.roomCount == 2)
        #expect(bill.materialsTotal == CostSummary(totals: [Support.total("60")], missingPriceCount: 1))
    }

    @Test("another price, colour or name is another product")
    func distinctProducts() {
        let base = paint()
        var priced = base
        priced.unitPrice = Support.price("9")
        var coloured = base
        coloured.color = FurnitureColor(red: 0.1, green: 0.2, blue: 0.3)
        let named = paint("Blue")
        var rooms: [RoomFinishes] = []
        var measured: [RoomSurfaceMeasurement] = []
        for (index, spec) in [base, priced, coloured, named, base].enumerated() {
            let number = UInt8(index + 2)
            rooms.append(RoomFinishes(roomID: Support.id(number), ceiling: spec))
            measured.append(Support.floorRoom(number, area: 10))
        }
        let bill = FinishEstimator.makeBill(
            document: FinishesDocument(rooms: rooms),
            report: PlanSurfaceReport(rooms: measured)
        )
        #expect(bill.shoppingList.count == 4)
        #expect(bill.shoppingList.first?.productName == "Blue")
        #expect(Set(bill.shoppingList.map { $0.id }).count == 4)
        #expect(bill.shoppingList.map { $0.roomCount } == [1, 2, 1, 1])
    }

    @Test("the shopping list is sorted by material, then name")
    func sorting() {
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            wallDefault: paint("Zinc"),
            floor: FinishSpec(kind: .tile, name: "Slate"),
            ceiling: paint("Alba"),
            skirting: FinishSpec(kind: .skirting)
        )
        let bill = FinishEstimator.makeBill(document: document(finishes), report: report(Support.kitchen()))
        #expect(bill.shoppingList.map { $0.productName } == ["Alba", "Zinc", "Slate", "Slate", "Skirting"])
        #expect(bill.shoppingList.map { $0.unitPriceLabel } == ["per litre", "per litre", "per box", "per kg", "per board"])
    }
}
