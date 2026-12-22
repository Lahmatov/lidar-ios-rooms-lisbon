import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ScannedFurnitureViewModel")
struct ScannedFurnitureViewModelTests {
    let scan = ScanMeta.fixture("Stool")
    let store = FakeScanStore()
    let catalogStore = FurnitureFakeCatalogStore()
    let builder = FurnitureFakeModelBuilder(
        measurement: FurnitureModelMeasurement(
            size: FurnitureSize(widthCm: 35, depthCm: 36, heightCm: 45),
            triangleCount: 20_000
        )
    )

    func makeViewModel(modelExists: Bool = true) -> ScannedFurnitureViewModel {
        ScannedFurnitureViewModel(
            scan: scan,
            store: store,
            furniture: FurnitureTestSupport.services(catalogStore: catalogStore, modelBuilder: builder),
            settingsStore: InMemorySettingsStore(),
            fileExists: { _ in modelExists }
        )
    }

    @Test func defaultsNameToScanNameAndMeasuresScanModel() async {
        let vm = makeViewModel()
        await vm.load()

        let expectedSource = ObjectScanLayout.modelURL(in: store.folderURL(id: scan.id, kind: .object))
        #expect(vm.name == "Stool")
        #expect(vm.phase == .ready)
        #expect(vm.measurement?.size.heightCm == 45)
        #expect(builder.measureCalls == [.init(sourceURL: expectedSource, orientation: .identity)])
    }

    @Test func missingModelIsReportedAndNothingIsMeasured() async {
        let vm = makeViewModel(modelExists: false)
        await vm.load()

        #expect(vm.phase == .missingModel)
        #expect(!vm.canSave)
        #expect(builder.measureCalls.isEmpty)
        #expect(await vm.save() == nil)
    }

    /// The fake's scan is 35 × 36 × 45 cm (W × D × H).
    @Test func orientationChangesTheSizeWithoutReadingTheModelAgain() async {
        let vm = makeViewModel()
        await vm.load()

        vm.rotateUpright()
        #expect(vm.measurement?.size == FurnitureSize(widthCm: 35, depthCm: 45, heightCm: 36))
        vm.setFront(.positiveX)

        #expect(vm.phase == .ready)
        #expect(vm.orientation == ModelOrientation(up: .positiveZ, front: .positiveX))
        #expect(vm.measurement?.size == FurnitureSize(widthCm: 45, depthCm: 35, heightCm: 36))
        #expect(builder.measureCalls.count == 1)
    }

    @Test func saveBuildsAtMeasuredScaleAndStoresScannedItem() async {
        let vm = makeViewModel()
        await vm.load()
        vm.name = "  Kitchen stool  "
        vm.category = .chair
        let saved = await vm.save()

        let call = builder.buildCalls.first
        #expect(call?.request.targetSize == nil)
        #expect(call?.request.targetFront == .positiveZ)
        #expect(call?.itemID == saved?.id)
        #expect(saved?.name == "Kitchen stool")
        #expect(saved?.category == .chair)
        #expect(saved?.source == .scanned)
        #expect(saved?.isVerified == true)
        #expect(saved?.front == .positiveZ)
        #expect(saved?.widthCm == 35)
        #expect(saved?.depthCm == 36)
        #expect(saved?.heightCm == 45)
        #expect(saved?.modelPath == CatalogLayout.modelRelativePath(for: call?.itemID ?? UUID()))
        #expect(catalogStore.snapshot.savedItems.count == 1)
        #expect(vm.phase == .saved)
        #expect(vm.statusMessage == "Saved.")
    }

    @Test func savedSizeComesFromResultNotMeasurement() async {
        builder.update {
            $0.buildResult = .success(FurnitureModelResult(
                modelPath: "x/model.usdz", thumbnailPath: nil,
                size: FurnitureSize(widthCm: 12, depthCm: 13, heightCm: 14),
                triangleCount: 10, wasSimplified: false
            ))
        }
        let vm = makeViewModel()
        await vm.load()
        let saved = await vm.save()

        #expect(saved?.widthCm == 12)
        #expect(saved?.thumbnailPath == nil)
    }

    @Test func simplifiedModelProducesNotice() async {
        builder.update {
            $0.buildResult = .success(FurnitureModelResult(
                modelPath: "x/model.usdz", thumbnailPath: "x/thumbnail.jpg",
                size: FurnitureSize(widthCm: 30, depthCm: 30, heightCm: 30),
                triangleCount: 100_000, wasSimplified: true
            ))
        }
        let vm = makeViewModel()
        await vm.load()
        _ = await vm.save()

        #expect(vm.statusMessage?.contains("simplified") == true)
    }

    @Test func blankNameCannotBeSaved() async {
        let vm = makeViewModel()
        await vm.load()
        vm.name = "   "

        #expect(!vm.canSave)
        #expect(await vm.save() == nil)
        #expect(builder.buildCalls.isEmpty)
    }

    @Test func tooLongNameCannotBeSaved() async {
        let vm = makeViewModel()
        await vm.load()
        vm.name = String(repeating: "a", count: FurnitureItem.maxNameLength + 1)

        #expect(!vm.canSave)
    }

    @Test func buildFailureShowsMessageAndSavesNothing() async {
        builder.update { $0.buildResult = .failure(FurnitureModelError.degenerateModel) }
        let vm = makeViewModel()
        await vm.load()
        let saved = await vm.save()

        #expect(saved == nil)
        #expect(vm.phase == .failed(FurnitureModelError.degenerateModel.localizedDescription))
        #expect(catalogStore.snapshot.savedItems.isEmpty)
        #expect(vm.canSave)
    }

    @Test func saveFailureRemovesBuiltFiles() async {
        catalogStore.update { $0.saveError = .writeFailed("disk full") }
        let vm = makeViewModel()
        await vm.load()
        let saved = await vm.save()

        #expect(saved == nil)
        #expect(catalogStore.snapshot.removedFileIDs == builder.buildCalls.map(\.itemID))
        #expect(catalogStore.snapshot.removedFileIDs.count == 1)
    }

    @Test func measureFailureBlocksSaving() async {
        builder.update { $0.measurement = .failure(FurnitureModelError.sizeOutOfRange("too big")) }
        let vm = makeViewModel()
        await vm.load()

        #expect(!vm.canSave)
        guard case .failed(let message) = vm.phase else {
            Issue.record("expected failed")
            return
        }
        #expect(message.contains("too big"))
    }
}
