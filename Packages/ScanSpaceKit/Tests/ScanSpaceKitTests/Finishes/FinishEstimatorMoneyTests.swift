import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("FinishEstimator money and furniture")
struct FinishEstimatorMoneyTests {
    typealias Support = FinishEstimateTestSupport

    /// The bill of one surface choice for the 4 x 3 m kitchen of the test support.
    private func kitchenBill(_ finishes: RoomFinishes, furniture: [FurnitureCostInput] = []) -> BillOfQuantities {
        FinishEstimator.makeBill(
            document: FinishesDocument(rooms: [finishes]),
            report: PlanSurfaceReport(rooms: [Support.kitchen()]),
            furniture: furniture
        )
    }

    private func amount(_ text: String) -> Decimal? { Support.price(text)?.amount }

    // MARK: Unit prices

    @Test("paint is priced per litre: the need in the room, the bought litres in the list")
    func paintPrice() throws {
        // Rooms of 23 and 19 m²: 2.3 L and 1.9 L at 10 EUR = 23 and 19 EUR. Bought:
        // one 5 L can = 50 EUR, more than 23 + 19 = 42 EUR.
        let paint = FinishSpec(product: .paint(Support.plainPaint(canSizes: [2.5, 5])), unitPrice: Support.price("10"))
        let bill = FinishEstimator.makeBill(
            document: FinishesDocument(rooms: [
                RoomFinishes(roomID: Support.id(2), ceiling: paint),
                RoomFinishes(roomID: Support.id(3), ceiling: paint),
            ]),
            report: PlanSurfaceReport(rooms: [Support.floorRoom(2, area: 23), Support.floorRoom(3, area: 19)])
        )
        #expect(bill.rooms.map { $0.subtotal.totals } == [[Support.total("23")], [Support.total("19")]])
        #expect(bill.shoppingList.first?.cost == Support.price("50"))
        #expect(bill.materialsTotal == CostSummary(totals: [Support.total("50")]))
        #expect(bill.grandTotal == bill.materialsTotal)
        let explainsDifference = bill.assumptions.contains { $0.contains("whole packs") }
        #expect(explainsDifference)
    }

    @Test("wallpaper is priced per roll")
    func wallpaperPrice() throws {
        let finish = FinishSpec(kind: .wallpaper, unitPrice: Support.price("20.10"))
        let bill = FinishEstimator.makeBill(
            document: FinishesDocument(rooms: [RoomFinishes(roomID: Support.id(2), wallDefault: finish)]),
            report: PlanSurfaceReport(rooms: [Support.oneWallRoom(2, length: 2)])
        )
        // 4 strips x 2.6 m = 10.4 m; 20.10 / 10.05 m = 2 EUR per metre -> 20.80 EUR.
        // Bought: 2 rolls + 1 reserve = 3 x 20.10 = 60.30 EUR.
        #expect(bill.rooms.first?.lines.first?.cost?.amount == amount("20.8"))
        #expect(bill.shoppingList.first?.cost?.amount == amount("60.3"))
    }

    @Test("tile is priced per box and grout per kilogram")
    func tileAndGroutPrice() throws {
        let grout = GroutParameters(pricePerKilogram: Support.price("2.5"))
        let finish = FinishSpec(product: .tile(TileParameters(grout: grout)), unitPrice: Support.price("30"))
        let bill = FinishEstimator.makeBill(
            document: FinishesDocument(rooms: [RoomFinishes(roomID: Support.id(2), floor: finish)]),
            report: PlanSurfaceReport(rooms: [Support.floorRoom(2, area: 14.4)])
        )
        let lines = try #require(bill.rooms.first).lines
        // 15.84 m² / 1.44 m² per box x 30 EUR = 330 EUR; 11 boxes = 330 EUR.
        // 3.42144 kg x 2.5 EUR = 8.5536 EUR; 4 kg = 10 EUR.
        #expect(lines.map { $0.cost?.amount } == [amount("330"), amount("8.5536")])
        #expect(bill.shoppingList.map { $0.cost?.amount } == [amount("330"), amount("10")])
        #expect(bill.materialsTotal.totals == [Support.total("340")])
    }

    @Test("planks are priced per pack, skirting per board")
    func plankAndSkirtingPrice() throws {
        let bill = kitchenBill(RoomFinishes(
            roomID: Support.id(1),
            floor: FinishSpec(kind: .plank, unitPrice: Support.price("40")),
            skirting: FinishSpec(kind: .skirting, unitPrice: Support.price("6"))
        ))
        let lines = try #require(bill.rooms.first).lines
        // 13.2 m² x 40 / 1.99 = 265.32663 -> 265.3266 EUR; 7 packs = 280 EUR.
        // 14.3 m x 6 / 2.4 = 35.75 EUR; 6 boards = 36 EUR.
        #expect(lines.map { $0.cost?.amount } == [amount("265.3266"), amount("35.75")])
        #expect(bill.shoppingList.map { $0.cost?.amount } == [amount("280"), amount("36")])
        #expect(bill.materialsTotal.totals == [Support.total("316")])
    }

    // MARK: Missing prices and currencies

    @Test("a missing price is counted, never zero")
    func missingPrice() throws {
        let bill = kitchenBill(RoomFinishes(
            roomID: Support.id(1),
            floor: FinishSpec(kind: .plank, unitPrice: Support.price("40")),
            skirting: FinishSpec(kind: .skirting)
        ))
        let section = try #require(bill.rooms.first)
        #expect(section.lines.map { $0.isPriceMissing } == [false, true])
        #expect(section.subtotal.missingPriceCount == 1)
        #expect(bill.materialsTotal == CostSummary(totals: [Support.total("280")], missingPriceCount: 1))
        #expect(!bill.grandTotal.isComplete)
        let skirting = try #require(bill.shoppingList.last)
        #expect(skirting.cost == nil)
        #expect(skirting.purchase?.packCount == 6)
    }

    @Test("two currencies give two totals")
    func currencies() {
        let bill = kitchenBill(
            RoomFinishes(
                roomID: Support.id(1),
                floor: FinishSpec(kind: .plank, unitPrice: Support.price("40", "USD")),
                skirting: FinishSpec(kind: .skirting, unitPrice: Support.price("6", "EUR"))
            ),
            furniture: [FurnitureCostInput(name: "Sofa", quantity: 1, unitPrice: Support.price("100", "EUR"))]
        )
        #expect(bill.materialsTotal.totals == [Support.total("36", "EUR"), Support.total("280", "USD")])
        #expect(bill.grandTotal.totals == [Support.total("136", "EUR"), Support.total("280", "USD")])
        #expect(bill.grandTotal.isComplete)
    }

    // MARK: Furniture

    @Test("furniture is listed with its own total and added to the grand total")
    func furnitureIncluded() {
        let finishes = RoomFinishes(
            roomID: Support.id(1),
            skirting: FinishSpec(kind: .skirting, unitPrice: Support.price("6"))
        )
        let furniture = [
            FurnitureCostInput(name: "Chair", quantity: 4, unitPrice: Support.price("49.99")),
            FurnitureCostInput(name: "Old table", quantity: 1, unitPrice: nil),
        ]
        let bill = kitchenBill(finishes, furniture: furniture)
        // 4 x 49.99 = 199.96 EUR; + 36 EUR of skirting = 235.96 EUR.
        #expect(bill.furniture.map { $0.id } == [0, 1])
        #expect(bill.furniture.map { $0.cost } == [Support.price("199.96"), nil])
        #expect(bill.furnitureTotal == CostSummary(totals: [Support.total("199.96")], missingPriceCount: 1))
        #expect(bill.materialsTotal == CostSummary(totals: [Support.total("36")]))
        #expect(bill.grandTotal == CostSummary(totals: [Support.total("235.96")], missingPriceCount: 1))

        let without = kitchenBill(finishes)
        #expect(without.furniture.isEmpty)
        #expect(without.furnitureTotal.isEmpty)
        #expect(without.grandTotal == without.materialsTotal)
        #expect(without.shoppingList == bill.shoppingList)
    }

    @Test("furniture alone is a bill, entries without a quantity are left out")
    func furnitureOnly() {
        let bill = FinishEstimator.makeBill(document: .empty, report: .empty, furniture: [
            FurnitureCostInput(name: "Nothing", quantity: 0, unitPrice: Support.price("5")),
            FurnitureCostInput(name: "Lamp", quantity: 2, unitPrice: Support.price("10")),
        ])
        #expect(bill.furniture.map { $0.name } == ["Lamp"])
        #expect(bill.grandTotal.totals == [Support.total("20")])
        #expect(!bill.isEmpty)
        #expect(bill.assumptions.isEmpty)
    }

    @Test("placed items are counted per catalog item in order of first appearance")
    func furnitureInputs() {
        let sofa = FurnitureTestSupport.item(name: "Sofa", source: .ikea, price: Support.price("499"))
        let lamp = FurnitureTestSupport.item(name: "Lamp", source: .generic, price: nil)
        // Same name, another catalog item: its own entry.
        let otherLamp = FurnitureTestSupport.item(name: "Lamp", source: .ikea, price: Support.price("15"))
        let placements = [lamp, sofa, lamp, otherLamp, lamp].map { item in
            ResolvedPlacement(placement: FurniturePlacement(itemID: item.id, position: .zero), item: item)
        }

        let inputs = FinishEstimator.furnitureInputs(for: placements)

        #expect(inputs == [
            FurnitureCostInput(name: "Lamp", quantity: 3, unitPrice: nil),
            FurnitureCostInput(name: "Sofa", quantity: 1, unitPrice: Support.price("499")),
            FurnitureCostInput(name: "Lamp", quantity: 1, unitPrice: Support.price("15")),
        ])
        #expect(FinishEstimator.furnitureInputs(for: []).isEmpty)
    }

    // MARK: Pricing helpers

    @Test("a quantity that cannot be priced has no cost")
    func unusableQuantity() {
        let price = Support.price("10")
        #expect(FinishEstimator.cost(of: Double.nan, at: price) == nil)
        #expect(FinishEstimator.cost(of: 1, at: price, unitsPerPrice: 0) == nil)
        #expect(FinishEstimator.cost(of: 1, at: nil) == nil)
        #expect(FinishEstimator.cost(of: 0, at: price)?.amount == Decimal(0))
    }
}
