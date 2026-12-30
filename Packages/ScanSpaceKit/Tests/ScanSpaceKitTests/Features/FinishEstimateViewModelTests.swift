import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// What the injected bill maker was called with.
private final class EstimateBillProbe: Sendable {
    private struct State {
        var furniture: [[FurnitureCostInput]] = []
        var heights: [Double] = []
    }

    private let state = Mutex(State())
    let gate = DispatchSemaphore(value: 0)

    var furnitureCalls: [[FurnitureCostInput]] { state.withLock { $0.furniture } }
    var heights: [Double] { state.withLock { $0.heights } }

    func record(furniture: [FurnitureCostInput]) {
        state.withLock { $0.furniture.append(furniture) }
    }

    func record(height: Double) {
        state.withLock { $0.heights.append(height) }
    }
}

@MainActor
struct FinishEstimateViewModelTests {
    private let english = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")

    private func price(_ amount: Int, _ currency: String = "EUR") throws -> FurniturePrice {
        try #require(FurniturePrice(amount: Decimal(amount), currencyCode: currency))
    }

    private func line(cost: FurniturePrice?, issue: FinishCalculationError? = nil) -> EstimateLine {
        EstimateLine(
            id: "line-1",
            material: .paint,
            surfaceTitle: "Walls",
            productName: "Matt white",
            productKey: FinishSpec(kind: .paint, name: "Matt white").productKey,
            basis: 23.5,
            basisUnit: .squareMeter,
            need: issue == nil ? MaterialNeed(unit: .litre, net: 3.9, waste: 0.4) : nil,
            cost: cost,
            isPriceMissing: cost == nil,
            issue: issue
        )
    }

    private func shoppingItem(unitPrice: FurniturePrice?, cost: FurniturePrice?) -> ShoppingItem {
        ShoppingItem(
            id: "item-1",
            material: .paint,
            productName: "Matt white",
            color: FinishSpec.defaultColor(for: .paint),
            need: MaterialNeed(unit: .litre, net: 9.5, waste: 1),
            purchase: PurchaseQuantity(packUnit: .can, packs: [PackCount(size: 5, count: 2), PackCount(size: 1, count: 1)]),
            unitPrice: unitPrice,
            unitPriceLabel: "per litre",
            cost: cost,
            roomCount: 2
        )
    }

    private func bill(
        lines: [EstimateLine],
        shopping: [ShoppingItem],
        total: CostSummary,
        usesAssumedHeight: Bool = false
    ) -> BillOfQuantities {
        let section = EstimateRoomSection(
            id: "room-1",
            roomID: nil,
            name: "Kitchen",
            floorArea: 12,
            wallArea: 30.5,
            perimeter: 14,
            ceilingHeight: 2.5,
            usesAssumedHeight: usesAssumedHeight,
            lines: lines,
            subtotal: total
        )
        return BillOfQuantities(rooms: [section], shoppingList: shopping, materialsTotal: total, grandTotal: total)
    }

    private func viewModel(
        bill: BillOfQuantities,
        document: FinishesDocument = .empty,
        furniture: [FurnitureCostInput] = [],
        unit: LengthUnit = .cm,
        locale: Locale = Locale(identifier: "en_US"),
        probe: EstimateBillProbe = EstimateBillProbe(),
        performance: any PerformanceRecording = NoopPerformanceRecorder()
    ) -> FinishEstimateViewModel {
        FinishEstimateViewModel(
            scanName: "Flat",
            plan: .empty,
            document: document,
            furniture: furniture,
            settingsStore: InMemorySettingsStore(AppSettings(lengthUnit: unit)),
            measure: { _, options in
                probe.record(height: options.assumedWallHeight)
                return .empty
            },
            makeBill: { _, _, included in
                probe.record(furniture: included)
                return bill
            },
            performance: performance,
            locale: locale
        )
    }

    private func value(_ title: String, in row: FinishEstimateRow?) -> String? {
        row?.values.first { $0.title == title }?.value
    }

    @Test func startsLoadingAndIsReadyAfterBuild() async {
        let monitor = PerformanceMonitor()
        let model = viewModel(bill: .empty, document: FinishesDocument(assumedWallHeight: 3), performance: monitor)
        #expect(model.state == .loading)
        #expect(model.exportInput == nil)
        #expect(model.tab == .byRoom)

        await model.build()

        #expect(model.state == .ready)
        #expect(model.content.isEmpty)
        let spans = PerfVMSupport.spanCount(.estimateBuild, in: monitor)
        #expect(spans == 1)
    }

    @Test func measuresWithTheDocumentsAssumedWallHeight() async {
        let probe = EstimateBillProbe()
        let model = viewModel(bill: .empty, document: FinishesDocument(assumedWallHeight: 3), probe: probe)
        await model.build()
        #expect(probe.heights == [3])
    }

    @Test func showsRowsAndTotalsOfTheBill() async throws {
        let cost = try price(54)
        let total = CostSummary().adding(cost)
        let model = viewModel(bill: bill(
            lines: [line(cost: cost)],
            shopping: [shoppingItem(unitPrice: try price(5), cost: cost)],
            total: total,
            usesAssumedHeight: true
        ))

        await model.build()

        let room = try #require(model.content.rooms.first)
        #expect(room.name == "Kitchen")
        #expect(room.assumedHeightNote == FinishEstimateText.assumedHeightNote)
        let height = room.areas.first { $0.title == "Ceiling height" }?.value
        #expect(height == "250.0 cm")
        let row = room.rows.first
        #expect(row?.subtitle == "Matt white, Paint")
        #expect(value("Measured", in: row) == "23.5 m²")
        #expect(value("Net need", in: row) == "3.9 L")
        #expect(value("Waste", in: row) == "0.4 L")
        // 3.9 + 0.4 = 4.3
        #expect(value("Total need", in: row) == "4.3 L")
        let money = FinishNumberFormat.money(cost, locale: english)
        #expect(value("Cost", in: row) == money)

        let item = model.content.shopping.first
        #expect(value("Buy", in: item) == "2 x 5 L + 1 x 1 L")
        #expect(item?.subtitle == "Used in 2 rooms")
        let unitPrice = FinishNumberFormat.money(try price(5), locale: english) + " per litre"
        #expect(value("Unit price", in: item) == unitPrice)
        let spoken = try #require(item?.spokenText)
        let saysPacks = spoken.contains("2 cans of 5 litres and 1 can of 1 litre")
        #expect(saysPacks)

        let titles = model.content.totals.map(\.title)
        #expect(titles == ["Total"])
        #expect(model.content.totals.first?.amounts == [money])
        #expect(model.content.totals.first?.incompleteText == nil)
    }

    @Test func aMissingPriceIsShownAsMissingAndTheTotalIsIncomplete() async throws {
        let total = CostSummary().adding(nil)
        let model = viewModel(bill: bill(
            lines: [line(cost: nil)],
            shopping: [shoppingItem(unitPrice: nil, cost: nil)],
            total: total
        ))

        await model.build()

        let row = model.content.rooms.first?.rows.first
        #expect(value("Cost", in: row) == FinishEstimateText.missingPrice)
        let item = model.content.shopping.first
        #expect(value("Unit price", in: item) == FinishEstimateText.missingPrice)
        #expect(value("Cost", in: item) == FinishEstimateText.missingPrice)
        #expect(model.content.totals.first?.amounts == [FinishEstimateText.missingPrice])
        #expect(model.content.totals.first?.incompleteText == FinishEstimateText.incompleteTotal)
        #expect(model.content.rooms.first?.subtotal?.incompleteText == FinishEstimateText.incompleteTotal)
    }

    @Test func twoCurrenciesAreListedSeparately() async throws {
        let euros = try price(10, "EUR")
        let dollars = try price(20, "USD")
        let total = CostSummary().adding(dollars).adding(euros)
        let model = viewModel(bill: bill(lines: [line(cost: euros)], shopping: [], total: total))

        await model.build()

        let expected = [
            FinishNumberFormat.money(euros, locale: english),
            FinishNumberFormat.money(dollars, locale: english),
        ]
        #expect(model.content.totals.first?.amounts == expected)
    }

    @Test func anIssueReplacesTheQuantityAndNamesTheLengths() async {
        let issue = FinishCalculationError.wallTallerThanRoll(cutLength: 10.6, rollLength: 10.05)
        let model = viewModel(
            bill: bill(lines: [line(cost: nil, issue: issue)], shopping: [], total: .zero),
            unit: .mm
        )

        await model.build()

        let row = model.content.rooms.first?.rows.first
        #expect(value("Total need", in: row) == nil)
        #expect(value("Cost", in: row) == nil)
        let namesLengths = row?.issueText?.contains("A strip is 10600 mm and the roll is 10050 mm.") ?? false
        #expect(namesLengths)
    }

    @Test func formatsWithCommaDecimals() async {
        let model = viewModel(
            bill: bill(lines: [line(cost: nil)], shopping: [], total: .zero),
            locale: german
        )

        await model.build()

        let row = model.content.rooms.first?.rows.first
        #expect(value("Measured", in: row) == "23,5 m²")
        #expect(value("Total need", in: row) == "4,3 L")
        let height = model.content.rooms.first?.areas.first { $0.title == "Ceiling height" }?.value
        #expect(height == "250,0 cm")
    }

    @Test func furnitureIsPassedOnlyWhenIncluded() async throws {
        let chair = FurnitureCostInput(name: "Chair", quantity: 2, unitPrice: try price(30))
        let probe = EstimateBillProbe()
        let model = viewModel(bill: .empty, furniture: [chair], probe: probe)
        #expect(model.offersFurniture)
        #expect(!model.includesFurniture)

        await model.build()
        model.includesFurniture = true
        await model.build()
        model.includesFurniture = false
        await model.build()

        #expect(probe.furnitureCalls == [[], [chair], []])
    }

    @Test func furnitureRowsAndSeparateTotals() async throws {
        let unit = try price(30)
        let cost = try price(60)
        let summary = CostSummary().adding(cost)
        let furnished = BillOfQuantities(
            furniture: [FurnitureCostRow(id: 0, name: "Chair", quantity: 2, unitPrice: unit, cost: cost)],
            furnitureTotal: summary,
            grandTotal: summary
        )
        let model = viewModel(bill: furnished)

        await model.build()

        #expect(!model.content.isEmpty)
        #expect(value("Quantity", in: model.content.furniture.first) == "2")
        // The materials total has nothing priced and nothing missing, so it is left out.
        let titles = model.content.totals.map(\.title)
        #expect(titles == ["Furniture", "Total"])
    }

    @Test func exportInputSnapshotsWhatIsShown() async {
        let expected = bill(lines: [line(cost: nil)], shopping: [], total: .zero)
        let model = viewModel(bill: expected, unit: .mm)

        await model.build()

        let input = EstimateExportInput(
            scanName: "Flat", plan: .empty, report: .empty, bill: expected, lengthUnit: .mm
        )
        #expect(model.exportInput == input)
    }

    @Test func showsTheWallWorksAgainstTheScan() async {
        let scanned = EstimateExportTestSupport.rectanglePlan(width: 4, depth: 3)
        var edited = scanned
        edited.walls.removeFirst()
        edited.walls.append(FloorPlan.Wall(
            id: RoomTestIDs.id(220), start: PlanPoint(x: 0, z: 1), end: PlanPoint(x: 3, z: 1),
            thickness: 0.1, height: 2.5
        ))
        let model = FinishEstimateViewModel(
            scanName: "Flat",
            plan: edited,
            scannedPlan: scanned,
            document: .empty,
            furniture: [],
            settingsStore: InMemorySettingsStore(),
            performance: NoopPerformanceRecorder(),
            locale: english
        )

        await model.build()

        // One 4 m wall gone (4 x 2.5 = 10 m²), one 3 m wall added (7.5 m²).
        let expected = WallWorksSummary(
            demolishedLengthMeters: 4, demolishedAreaSquareMeters: 10,
            builtLengthMeters: 3, builtAreaSquareMeters: 7.5,
            demolishedWallCount: 1, builtWallCount: 1
        )
        #expect(model.exportInput?.wallWorks == expected)
        #expect(model.exportInput?.planChanges == PlanChangeSet.make(scanned: scanned, edited: edited))
        let titles = model.content.wallWorks.map(\.title)
        #expect(titles == ["Demolished", "Built"])
    }

    @Test func hasNoWallWorksWithoutAScannedPlan() async {
        let model = viewModel(bill: .empty)

        await model.build()

        #expect(model.content.wallWorks.isEmpty)
        #expect(model.exportInput?.wallWorks == WallWorksSummary.none)
        #expect(model.exportInput?.planChanges == PlanChangeSet.none)
    }

    @Test func aStaleBuildIsIgnored() async throws {
        let probe = EstimateBillProbe()
        let chair = FurnitureCostInput(name: "Chair", quantity: 1, unitPrice: nil)
        let older = bill(lines: [line(cost: nil)], shopping: [], total: .zero)
        let model = FinishEstimateViewModel(
            scanName: "Flat",
            plan: .empty,
            document: .empty,
            furniture: [chair],
            settingsStore: InMemorySettingsStore(),
            measure: { _, _ in .empty },
            makeBill: { _, _, included in
                probe.record(furniture: included)
                guard included.isEmpty else { return .empty }
                // The first build waits until the second one has finished.
                _ = probe.gate.wait(timeout: .now() + .seconds(10))
                return older
            },
            performance: NoopPerformanceRecorder()
        )

        let first = Task { await model.build() }
        let started = await PerfVMSupport.waitUntil { probe.furnitureCalls.count == 1 }
        #expect(started)
        model.includesFurniture = true
        await model.build()
        probe.gate.signal()
        await first.value

        #expect(model.state == .ready)
        #expect(model.content.isEmpty)
        #expect(model.exportInput?.bill == BillOfQuantities.empty)
    }
}
