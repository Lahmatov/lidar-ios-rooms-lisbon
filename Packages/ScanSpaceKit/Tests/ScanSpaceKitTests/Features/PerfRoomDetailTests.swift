import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Phase 7: the room summaries are made once when the plan loads, the folder checks run
/// off the main thread, opening a room is measured, and the plan geometry can be built on
/// a background queue.
@MainActor
@Suite("RoomDetailViewModel stored summaries")
struct PerfRoomDetailTests {
    static let posix = Locale(identifier: "en_US_POSIX")

    let scan = ScanMeta.fixture("Flat", kind: .room)
    let store = FakeScanStore()
    let floorPlans = RoomFakeFloorPlanStore()
    let settings = InMemorySettingsStore()
    let monitor = PerformanceMonitor()

    var folder: URL { store.folderURL(id: scan.id, kind: .room) }

    func makeViewModel(existing: Set<String> = []) -> RoomDetailViewModel {
        let checks = PerfVMThreadLog()
        return makeViewModel(existing: existing, log: checks)
    }

    func makeViewModel(existing: Set<String>, log: PerfVMThreadLog) -> RoomDetailViewModel {
        RoomDetailViewModel(
            scan: scan,
            store: store,
            floorPlanStore: floorPlans,
            settingsStore: settings,
            locale: Self.posix,
            fileExists: { url in
                log.record()
                return existing.contains(url.lastPathComponent)
            },
            performance: monitor
        )
    }

    @Test func summariesAreEmptyBeforeLoading() {
        let vm = makeViewModel()
        #expect(vm.roomSummaries.isEmpty)
        #expect(vm.totalAreaText == nil)
    }

    @Test func summariesAreMadeWhenThePlanLoads() async {
        floorPlans.update { $0.plans[folder] = RoomDetailViewModelTests.twoRoomPlan(secondName: "  ") }
        let vm = makeViewModel()

        await vm.load()

        let studioName = FloorPlan.roomTestStudio().rooms[0].name.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(vm.roomSummaries.map(\.name) == [studioName, "Room 2"])
        #expect(vm.roomSummaries[1].areaText == PlanAreaFormat.string(squareMeters: 9, locale: Self.posix))
        let total = RoomDetailViewModelTests.twoRoomPlan().rooms.reduce(0) { $0 + $1.area }
        #expect(vm.totalAreaText == PlanAreaFormat.string(squareMeters: total, locale: Self.posix))
    }

    @Test func summariesFollowAReloadedPlan() async {
        floorPlans.update { $0.plans[folder] = RoomDetailViewModelTests.twoRoomPlan() }
        let vm = makeViewModel()
        await vm.load()

        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        await vm.load()

        #expect(vm.roomSummaries.count == 1)
    }

    @Test func summariesAreClearedWhenThePlanIsGone() async {
        floorPlans.update { $0.plans[folder] = RoomDetailViewModelTests.twoRoomPlan() }
        let vm = makeViewModel()
        await vm.load()

        floorPlans.update { $0.plans = [:] }
        await vm.load()

        #expect(vm.roomSummaries.isEmpty)
        #expect(vm.totalAreaText == nil)
    }

    @Test func folderChecksRunOffTheMainThread() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let log = PerfVMThreadLog()
        let vm = makeViewModel(existing: ["room.usdz"], log: log)

        await vm.load()

        #expect(vm.scannedModelURL?.lastPathComponent == "room.usdz")
        #expect(!log.entries.isEmpty)
        #expect(!log.entries.contains(true))
    }

    @Test func missingPlanChecksRunOffTheMainThread() async {
        let log = PerfVMThreadLog()
        let vm = makeViewModel(existing: ["room.json"], log: log)

        await vm.load()

        #expect(vm.state == .missing(hasScanFiles: true))
        #expect(!log.entries.contains(true))
    }

    @Test func openingARoomIsRecorded() async {
        floorPlans.update { $0.plans[folder] = .roomTestStudio() }
        let vm = makeViewModel()

        await vm.load()

        #expect(PerfVMSupport.spanCount(.roomOpen, in: monitor) == 1)
        #expect(PerfVMSupport.spanCount(.floorPlanLoad, in: monitor) == 1)
        #expect(PerfVMSupport.spanCount(.planEditLoad, in: monitor) == 1)
    }

    // MARK: Background geometry

    @Test func planGeometryCanBeBuiltOffTheMainActor() async throws {
        let plan = RoomDetailViewModelTests.twoRoomPlan()
        let size = CGSize(width: 390, height: 500)
        let locale = Self.posix
        let onMain = PlanLayout.make(plan: plan, size: size, unit: .cm, locale: locale)
        let shellOnMain = PlanSolidBuilder.makeShell(for: plan)

        let built = try await BlockingWork.run {
            (PlanLayout.make(plan: plan, size: size, unit: .cm, locale: locale), PlanSolidBuilder.makeShell(for: plan))
        }

        #expect(built.0 == onMain)
        #expect(built.1 == shellOnMain)
    }
}

/// Records, for every call, whether it ran on the main thread.
final class PerfVMThreadLog: Sendable {
    private let calls = Mutex<[Bool]>([])

    var entries: [Bool] { calls.withLock { $0 } }

    func record() {
        let isMain = Thread.isMainThread
        calls.withLock { $0.append(isMain) }
    }
}
