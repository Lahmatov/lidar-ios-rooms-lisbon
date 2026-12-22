import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("RoomDetailViewModel")
struct RoomDetailViewModelTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let store = FakeScanStore()
    let floorPlans = RoomFakeFloorPlanStore()
    let settings = InMemorySettingsStore()

    var folder: URL { store.folderURL(id: scan.id, kind: .room) }

    func makeViewModel(
        existing: Set<String> = [],
        floorPlans: (any FloorPlanStoring)? = nil
    ) -> RoomDetailViewModel {
        RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlans ?? self.floorPlans,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { existing.contains($0.lastPathComponent) }
        )
    }

    static func twoRoomPlan(secondName: String = "Bedroom") -> FloorPlan {
        var plan = FloorPlan.roomTestStudio()
        plan.rooms.append(FloorPlan.Room(
            id: RoomTestIDs.id(2),
            name: secondName,
            polygon: [
                PlanPoint(x: 4, z: 0), PlanPoint(x: 7, z: 0), PlanPoint(x: 7, z: 3), PlanPoint(x: 4, z: 3),
            ]
        ))
        return plan
    }

    // MARK: Loading

    @Test func startsLoading() {
        #expect(makeViewModel().state == .loading)
    }

    @Test func loadsPlanFromScanFolder() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.state == .loaded(.roomTestStudio()))
        #expect(vm.plan == .roomTestStudio())
        #expect(floorPlans.snapshot.loadCalls == [folder])
    }

    @Test(arguments: [true, false])
    func missingFloorPlan(hasScanFiles: Bool) async {
        let vm = makeViewModel(existing: hasScanFiles ? ["room.usdz"] : [])
        await vm.load()

        #expect(vm.state == .missing(hasScanFiles: hasScanFiles))
        #expect(vm.plan == nil)
    }

    @Test func missingFloorPlanWithOnlyCapturedDataCountsAsScanFiles() async {
        let vm = makeViewModel(existing: ["room.json"])
        await vm.load()
        #expect(vm.state == .missing(hasScanFiles: true))
    }

    @Test func unreadablePlanFails() async {
        floorPlans.update { $0.loadError = .unreadable("Bad JSON.") }
        let vm = makeViewModel()
        await vm.load()
        #expect(vm.state == .failed(FloorPlanError.unreadable("Bad JSON.").errorDescription ?? ""))
    }

    @Test func unsupportedVersionFails() async {
        floorPlans.update { $0.loadError = .unsupportedSchemaVersion(9) }
        let vm = makeViewModel()
        await vm.load()
        #expect(vm.state == .failed(FloorPlanError.unsupportedSchemaVersion(9).errorDescription ?? ""))
    }

    @Test func reloadAfterFailureSucceeds() async {
        floorPlans.update { $0.loadError = .unreadable("x") }
        let vm = makeViewModel()
        await vm.load()
        guard case .failed = vm.state else {
            Issue.record("Expected failed, got \(vm.state)")
            return
        }

        floorPlans.update { $0.loadError = nil; $0.plans[folder] = .roomTestStudio() }
        await vm.load()
        #expect(vm.state == .loaded(.roomTestStudio()))
    }

    @Test func settingsUnitChangeIsPickedUpOnLoad() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()
        #expect(vm.lengthUnit == .cm)

        settings.save(AppSettings(lengthUnit: .mm))
        await vm.load()
        #expect(vm.lengthUnit == .mm)
    }

    @Test func staleLoadDoesNotOverwriteNewerOne() async {
        let older = FloorPlan.roomTestStudio()
        let newer = Self.twoRoomPlan()
        let gated = RoomGatedFloorPlanStore(firstPlan: older, laterPlan: newer)
        let vm = makeViewModel(floorPlans: gated)

        let first = Task { await vm.load() }
        let firstLoadStarted = await gated.waitUntilFirstLoadStarted()
        guard firstLoadStarted else {
            Issue.record("The first load never started")
            // Unblock a load that starts late, so the task can end.
            gated.releaseFirstLoad()
            await first.value
            return
        }
        await vm.load()
        #expect(vm.plan == newer)

        gated.releaseFirstLoad()
        await first.value
        #expect(!gated.firstLoadTimedOut, "The first load must still be waiting when the newer one finishes")
        #expect(gated.loadCount == 2)
        #expect(vm.plan == newer)
        #expect(vm.state == .loaded(newer))
    }

    // MARK: Summaries

    @Test func summariesForSingleRoom() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.roomSummaries == [
            RoomDetailViewModel.RoomSummary(id: RoomTestIDs.room, name: "Studio", areaText: "12.0 m²"),
        ])
        #expect(vm.totalAreaText == "12.0 m²")
    }

    @Test func summariesForTwoRooms() async {
        floorPlans.update { $0.plans[folder] = Self.twoRoomPlan() }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.roomSummaries.map(\.name) == ["Studio", "Bedroom"])
        #expect(vm.roomSummaries.map(\.areaText) == ["12.0 m²", "9.0 m²"])
        #expect(vm.totalAreaText == "21.0 m²")
    }

    @Test func unnamedRoomFallsBackToNumber() async {
        floorPlans.update { $0.plans[folder] = Self.twoRoomPlan(secondName: "  ") }
        let vm = makeViewModel()
        await vm.load()
        #expect(vm.roomSummaries.map(\.name) == ["Studio", "Room 2"])
    }

    @Test func noSummariesBeforeLoadOrWithoutRooms() async {
        let vm = makeViewModel()
        #expect(vm.roomSummaries.isEmpty)
        #expect(vm.totalAreaText == nil)

        floorPlans.update { $0.plans[folder] = FloorPlan(walls: FloorPlan.roomTestStudio().walls) }
        await vm.load()
        #expect(vm.roomSummaries.isEmpty)
        #expect(vm.totalAreaText == nil)
    }

    // MARK: Objects and model

    @Test func showsObjectsFollowsToggle() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()

        #expect(vm.hasObjects)
        #expect(vm.objectCount == 1)
        #expect(vm.showsObjects)
        vm.hidesScannedFurniture = true
        #expect(!vm.showsObjects)
    }

    @Test func planWithoutObjectsHasNone() async {
        floorPlans.update { $0.plans[folder] = FloorPlan(rooms: FloorPlan.roomTestStudio().rooms) }
        let vm = makeViewModel()
        await vm.load()
        #expect(!vm.hasObjects)
        #expect(vm.objectCount == 0)
    }

    @Test func viewModeDefaultsTo2DAndIsSettable() {
        let vm = makeViewModel()
        #expect(vm.viewMode == .plan2D)
        vm.viewMode = .model3D
        #expect(vm.viewMode == .model3D)
        #expect(RoomDetailViewModel.ViewMode.allCases.map(\.title) == ["2D plan", "3D"])
    }

    @Test func scannedModelURLPresentWhenFileExists() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel(existing: ["room.usdz"])
        await vm.load()
        #expect(vm.scannedModelURL == RoomScanLayout.modelURL(in: folder))
    }

    @Test func scannedModelURLAbsentWhenFileMissing() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()
        await vm.load()
        #expect(vm.scannedModelURL == nil)
    }

    @Test func scanDidChangeUpdatesScan() {
        let vm = makeViewModel()
        var renamed = scan
        renamed.name = "Renamed"
        vm.scanDidChange(renamed)
        #expect(vm.scan.name == "Renamed")
    }
}
