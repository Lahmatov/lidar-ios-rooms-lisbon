import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// A model builder whose `measure` calls wait until the test releases them, so tests can
/// finish measurements out of order. Never blocks a thread.
final class ModelUIGatedBuilder: FurnitureModelBuilding {
    private let pending = Mutex<[CheckedContinuation<FurnitureModelMeasurement, Never>]>([])
    let supportedFileExtensions = FurnitureModelLimits.importableFileExtensions

    func measure(sourceURL: URL, orientation: ModelOrientation) async throws -> FurnitureModelMeasurement {
        await withCheckedContinuation { continuation in
            pending.withLock { $0.append(continuation) }
        }
    }

    func buildModel(_ request: FurnitureModelRequest, forItemID itemID: UUID) async throws -> FurnitureModelResult {
        throw FurnitureModelError.notAvailable
    }

    /// Waits (at most about five seconds) until `count` measurements are waiting.
    func waitForPending(count: Int) async -> Bool {
        for _ in 0..<1000 {
            if pending.withLock({ $0.count }) >= count { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    func release(at index: Int, with measurement: FurnitureModelMeasurement) {
        let continuation = pending.withLock { $0[index] }
        continuation.resume(returning: measurement)
    }
}

@MainActor
@Suite("FurnitureModelAttachViewModel")
struct FurnitureModelAttachViewModelTests {
    let catalogStore = FurnitureFakeCatalogStore()
    let builder = FurnitureFakeModelBuilder()
    let settings = InMemorySettingsStore()
    let source = URL(filePath: "/staged/chair.glb")

    func makeViewModel(
        item: FurnitureItem = FurnitureTestSupport.item(name: "Chair", category: .chair, widthCm: 50, depthCm: 55, heightCm: 90, front: .positiveX),
        builder: (any FurnitureModelBuilding)? = nil
    ) -> FurnitureModelAttachViewModel {
        FurnitureModelAttachViewModel(
            item: item,
            furniture: FurnitureTestSupport.services(catalogStore: catalogStore, modelBuilder: builder ?? self.builder),
            settingsStore: settings,
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    @Test func rejectsUnsupportedExtensionWithoutMeasuring() async {
        let vm = makeViewModel()
        await vm.setSource(URL(filePath: "/staged/chair.stl"))

        guard case .failed(let message) = vm.phase else {
            Issue.record("expected failed, got \(vm.phase)")
            return
        }
        #expect(message.contains("chair.stl"))
        #expect(builder.measureCalls.isEmpty)
        #expect(!vm.canAttach)
    }

    @Test func measuresPickedFileAndBecomesReady() async {
        let vm = makeViewModel()
        await vm.setSource(source)

        #expect(vm.phase == .ready)
        #expect(vm.measurement?.triangleCount == 1_000)
        #expect(builder.measureCalls == [.init(sourceURL: source, orientation: .identity)])
        #expect(vm.canAttach)
    }

    @Test func extensionCheckIsCaseInsensitive() async {
        let vm = makeViewModel()
        await vm.setSource(URL(filePath: "/staged/CHAIR.USDZ"))
        #expect(vm.phase == .ready)
    }

    @Test func rotateUprightCyclesSixAxesWithoutReadingTheFileAgain() async {
        let vm = makeViewModel()
        await vm.setSource(source)

        var seen = [vm.orientation.up]
        for _ in 0..<6 {
            vm.rotateUpright()
            #expect(vm.phase == .ready, "no waiting: the controls stay enabled")
            seen.append(vm.orientation.up)
        }
        #expect(Set(seen.dropLast()).count == 6)
        #expect(seen.first == seen.last)
        #expect(builder.measureCalls == [.init(sourceURL: source, orientation: .identity)])
    }

    /// The fake's file is 50 × 40 × 30 cm (W × D × H).
    @Test func theSizeFollowsTheOrientation() async {
        let vm = makeViewModel()
        await vm.setSource(source)

        vm.setFront(.negativeX)
        #expect(vm.orientation == ModelOrientation(up: .positiveY, front: .negativeX))
        #expect(vm.measurement?.size == FurnitureSize(widthCm: 40, depthCm: 50, heightCm: 30))

        vm.setFront(.positiveZ)
        vm.rotateUpright()
        #expect(vm.orientation == ModelOrientation(up: .positiveZ, front: .positiveZ))
        #expect(vm.measurement?.size == FurnitureSize(widthCm: 50, depthCm: 30, heightCm: 40))
        #expect(vm.measurement?.triangleCount == 1_000)
        #expect(builder.measureCalls.count == 1)
    }

    @Test func turningWhileMeasuringKeepsTheMeasurementInFlight() async {
        let gated = ModelUIGatedBuilder()
        let vm = makeViewModel(builder: gated)
        let picking = Task { await vm.setSource(source) }
        #expect(await gated.waitForPending(count: 1))

        vm.setFront(.positiveX)
        #expect(vm.phase == .measuring)
        gated.release(at: 0, with: FurnitureModelMeasurement(
            size: FurnitureSize(widthCm: 10, depthCm: 20, heightCm: 30), triangleCount: 5
        ))
        await picking.value

        #expect(vm.phase == .ready)
        #expect(vm.measurement?.size == FurnitureSize(widthCm: 20, depthCm: 10, heightCm: 30))
    }

    @Test func staleMeasurementIsIgnored() async {
        let gated = ModelUIGatedBuilder()
        let vm = makeViewModel(builder: gated)
        let first = Task { await vm.setSource(source) }
        #expect(await gated.waitForPending(count: 1))

        let second = Task { await vm.setSource(URL(filePath: "/staged/table.glb")) }
        #expect(await gated.waitForPending(count: 2))

        let fresh = FurnitureModelMeasurement(size: FurnitureSize(widthCm: 10, depthCm: 20, heightCm: 30), triangleCount: 5)
        let stale = FurnitureModelMeasurement(size: FurnitureSize(widthCm: 99, depthCm: 99, heightCm: 99), triangleCount: 9)
        gated.release(at: 1, with: fresh)
        await second.value
        gated.release(at: 0, with: stale)
        await first.value

        #expect(vm.measurement == fresh)
        #expect(vm.phase == .ready)
    }

    @Test func measureFailureShowsMessageAndHidesAttach() async {
        builder.update { $0.measurement = .failure(FurnitureModelError.degenerateModel) }
        let vm = makeViewModel()
        await vm.setSource(source)

        #expect(vm.phase == .failed(FurnitureModelError.degenerateModel.localizedDescription))
        #expect(!vm.canAttach)
    }

    @Test func gltfFailureMentionsGLB() async {
        builder.update { $0.measurement = .failure(FurnitureModelError.readFailed("missing buffer")) }
        let vm = makeViewModel()
        await vm.setSource(URL(filePath: "/staged/lamp.gltf"))

        guard case .failed(let message) = vm.phase else {
            Issue.record("expected failed")
            return
        }
        #expect(message.contains("GLB"))
    }

    @Test func retryMeasurementRecoversAfterFailure() async {
        builder.update { $0.measurement = .failure(FurnitureModelError.readFailed("x")) }
        let vm = makeViewModel()
        await vm.setSource(source)
        builder.update { $0.measurement = .success(FurnitureModelMeasurement(size: FurnitureSize(widthCm: 1, depthCm: 1, heightCm: 1), triangleCount: 3)) }
        await vm.retryMeasurement()

        #expect(vm.phase == .ready)
    }

    @Test func attachBuildsWithItemSizeFrontAndColorAndSavesPaths() async {
        let item = FurnitureTestSupport.item(name: "Chair", category: .chair, widthCm: 50, depthCm: 55, heightCm: 90, front: .positiveX)
        let vm = makeViewModel(item: item)
        await vm.setSource(source)
        vm.setFront(.negativeZ)
        await vm.waitForMeasurement()

        let saved = await vm.attach()

        #expect(builder.buildCalls.count == 1)
        let call = builder.buildCalls.first
        #expect(call?.itemID == item.id)
        #expect(call?.request.sourceURL == source)
        #expect(call?.request.orientation == ModelOrientation(up: .positiveY, front: .negativeZ))
        #expect(call?.request.targetSize == item.size)
        #expect(call?.request.targetFront == .positiveX)
        #expect(call?.request.fallbackColor == item.color)
        #expect(saved?.modelPath == CatalogLayout.modelRelativePath(for: item.id))
        #expect(saved?.thumbnailPath == CatalogLayout.thumbnailRelativePath(for: item.id))
        #expect(saved?.widthCm == 50)
        #expect(catalogStore.snapshot.savedItems.map(\.id) == [item.id])
        #expect(vm.phase == .saved)
        #expect(vm.savedItem == saved)
    }

    @Test func attachingToBuiltInItemStoresOverrideWithSameID() async {
        let builtIn = FurnitureTestSupport.item(id: FurnitureItem.stableID(namespace: FurnitureItem.genericNamespace, index: 3), name: "Sofa")
        let vm = makeViewModel(item: builtIn)
        await vm.setSource(source)
        _ = await vm.attach()

        #expect(catalogStore.snapshot.items.map(\.id) == [builtIn.id])
        #expect(catalogStore.snapshot.items.first?.modelPath != nil)
    }

    @Test func buildFailureShowsMessageAndKeepsCatalogUntouched() async {
        builder.update { $0.buildResult = .failure(FurnitureModelError.sourceTooLarge) }
        let vm = makeViewModel()
        await vm.setSource(source)
        let saved = await vm.attach()

        #expect(saved == nil)
        #expect(vm.phase == .failed(FurnitureModelError.sourceTooLarge.localizedDescription))
        #expect(catalogStore.snapshot.savedItems.isEmpty)
        #expect(vm.canAttach)
    }

    @Test func buildCancellationReturnsToReady() async {
        builder.update { $0.buildResult = .failure(CancellationError()) }
        let vm = makeViewModel()
        await vm.setSource(source)
        let saved = await vm.attach()

        #expect(saved == nil)
        #expect(vm.phase == .ready)
    }

    @Test func saveFailureRemovesNewFilesWhenItemHadNoModel() async {
        catalogStore.update { $0.saveError = .writeFailed("disk full") }
        let item = FurnitureTestSupport.item()
        let vm = makeViewModel(item: item)
        await vm.setSource(source)
        let saved = await vm.attach()

        #expect(saved == nil)
        #expect(catalogStore.snapshot.removedFileIDs == [item.id])
        guard case .failed = vm.phase else {
            Issue.record("expected failed")
            return
        }
    }

    @Test func saveFailureKeepsFilesWhenItemAlreadyHadModel() async {
        catalogStore.update { $0.saveError = .writeFailed("disk full") }
        let item = FurnitureTestSupport.item(modelPath: "old/model.usdz")
        let vm = makeViewModel(item: item)
        await vm.setSource(source)
        _ = await vm.attach()

        #expect(catalogStore.snapshot.removedFileIDs.isEmpty)
    }

    @Test func attachBeforeMeasurementIsIgnored() async {
        let vm = makeViewModel()
        let saved = await vm.attach()

        #expect(saved == nil)
        #expect(builder.buildCalls.isEmpty)
    }

    @Test func secondAttachAfterSaveIsIgnored() async {
        let vm = makeViewModel()
        await vm.setSource(source)
        _ = await vm.attach()
        let again = await vm.attach()

        #expect(again == nil)
        #expect(builder.buildCalls.count == 1)
    }

    @Test func simplifyNoteAppearsAboveBudget() async {
        builder.update {
            $0.measurement = .success(FurnitureModelMeasurement(
                size: FurnitureSize(widthCm: 10, depthCm: 10, heightCm: 10),
                triangleCount: FurnitureModelLimits.defaultTriangleBudget + 1
            ))
        }
        let vm = makeViewModel()
        await vm.setSource(source)

        #expect(vm.willSimplify)
        #expect(vm.simplifyNote?.contains("simplified") == true)
    }

    @Test func noSimplifyNoteAtBudget() async {
        builder.update {
            $0.measurement = .success(FurnitureModelMeasurement(
                size: FurnitureSize(widthCm: 10, depthCm: 10, heightCm: 10),
                triangleCount: FurnitureModelLimits.defaultTriangleBudget
            ))
        }
        let vm = makeViewModel()
        await vm.setSource(source)

        #expect(!vm.willSimplify)
        #expect(vm.simplifyNote == nil)
    }

    @Test func stretchNoteUsesSettingsUnit() {
        settings.save(AppSettings(lengthUnit: .mm))
        let vm = makeViewModel(item: FurnitureTestSupport.item(widthCm: 50, depthCm: 55, heightCm: 90))

        #expect(vm.stretchNote.contains("500 mm"))
        #expect(vm.stretchNote.contains("900 mm"))
    }

    @Test func nextInUprightCycleVisitsAllAxes() {
        var axis = ModelAxis.positiveY
        var visited: Set<ModelAxis> = []
        for _ in 0..<6 {
            visited.insert(axis)
            axis = axis.nextInUprightCycle
        }
        #expect(visited.count == 6)
        #expect(axis == .positiveY)
    }
}
