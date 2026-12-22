import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ReconstructionViewModel stages and unusable photos")
struct ScanTuneCaptureReconstructionTests {
    let scan: ScanMeta
    let store: FakeScanStore
    let reconstructor: FakeReconstructor
    let thumbnails: FakeThumbnailGenerator

    init() {
        scan = .fixture("Vase")
        store = FakeScanStore(scans: [scan])
        store.update { $0.filesOnDisk = ["Checkpoint", "Images", "model.usdz", "thumbnail.jpg"] }
        reconstructor = FakeReconstructor()
        thumbnails = FakeThumbnailGenerator()
    }

    var modelURL: URL {
        ObjectScanLayout.modelURL(in: store.folderURL(id: scan.id, kind: scan.kind))
    }

    func makeViewModel(reconstructor: (any PhotogrammetryReconstructing)? = nil) -> ReconstructionViewModel {
        ReconstructionViewModel(
            scan: scan,
            store: store,
            reconstructor: reconstructor ?? self.reconstructor,
            thumbnails: thumbnails,
            fileExists: { _ in true },
            containsPhotos: { _ in true },
            removeFile: { _ in }
        )
    }

    /// Lets the view model's main-actor task run until `condition` holds (or gives up).
    func scanTuneCaptureYieldUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<10_000 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    // MARK: Request

    @Test(arguments: [false, true])
    func lowTextureSwitchReachesTheRequest(isLowTexture: Bool) throws {
        let vm = makeViewModel()
        #expect(!vm.isLowTextureObject, "Off by default")
        vm.isLowTextureObject = isLowTexture
        vm.start()

        let request = try #require(reconstructor.requests.first)
        #expect(request.isLowTextureObject == isLowTexture)
        #expect(request.detail == .reduced)
    }

    // MARK: Stage

    @Test func stageEventsShowTheCurrentStage() async throws {
        let vm = makeViewModel()
        vm.start()
        #expect(vm.stageText == nil)
        let continuation = try #require(reconstructor.continuation)

        continuation.yield(.stage(.imageAlignment))
        let aligned = await scanTuneCaptureYieldUntil { vm.stage == .imageAlignment }
        #expect(aligned)
        #expect(vm.stageText == "Aligning photos")

        continuation.yield(.progress(fraction: 0.5, estimatedRemaining: 120))
        continuation.yield(.stage(.meshGeneration))
        let meshing = await scanTuneCaptureYieldUntil { vm.stage == .meshGeneration }
        #expect(meshing)
        #expect(vm.stageText == "Building mesh")
        #expect(vm.progressText == "50% · About 2 min left", "Percentage and time stay")
        #expect(vm.statusTitle == "Creating model…")
    }

    @Test func stageIsHiddenOutsideRunningAndResetByTheNextRun() async throws {
        let vm = makeViewModel()
        vm.start()
        vm.handleStage(.textureMapping)
        #expect(vm.stageText == "Texturing")

        vm.cancel()
        #expect(vm.stageText == nil)
        vm.handleStage(.optimization)
        #expect(vm.stage == .textureMapping, "Ignored outside .running")

        vm.start()
        #expect(vm.stage == nil)
    }

    @Test func stageAnnouncementsOnlyForChanges() {
        typealias VM = ReconstructionViewModel
        #expect(VM.accessibilityAnnouncement(fromStage: nil, to: .imageAlignment) == "Aligning photos")
        #expect(VM.accessibilityAnnouncement(fromStage: .imageAlignment, to: .imageAlignment) == nil)
        #expect(VM.accessibilityAnnouncement(fromStage: .imageAlignment, to: nil) == nil)
    }

    // MARK: Unusable photos

    @Test func unusablePhotoCountIsShownAndKeptAfterCompletion() async throws {
        let vm = makeViewModel()
        vm.start()
        #expect(vm.unusablePhotosText == nil)
        let continuation = try #require(reconstructor.continuation)

        continuation.yield(.unusablePhotos(count: 1))
        let one = await scanTuneCaptureYieldUntil { vm.unusablePhotoCount == 1 }
        #expect(one)
        #expect(vm.unusablePhotosText == "1 photo could not be used")

        continuation.yield(.unusablePhotos(count: 3))
        continuation.yield(.completed(modelURL))
        continuation.finish()
        await vm.task?.value

        guard case .completed = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
        #expect(vm.unusablePhotosText == "3 photos could not be used")
    }

    @Test func unusablePhotoCountNeverGoesDownAndIgnoresInvalidValues() {
        let vm = makeViewModel()
        vm.handleUnusablePhotos(count: 4)
        #expect(vm.unusablePhotoCount == 0, "Ignored before a run")

        vm.start()
        vm.handleUnusablePhotos(count: 4)
        vm.handleUnusablePhotos(count: 2)
        vm.handleUnusablePhotos(count: -1)
        #expect(vm.unusablePhotoCount == 4)

        vm.cancel()
        vm.start()
        #expect(vm.unusablePhotoCount == 0, "Reset by the next run")
        #expect(vm.unusablePhotosText == nil)
    }

    // MARK: Cancellation contract

    @Test func cancelStillTerminatesTheStreamAsCancelled() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.stage(.preProcessing))
        let reached = await scanTuneCaptureYieldUntil { vm.stage == .preProcessing }
        #expect(reached)
        vm.cancel()
        await vm.task?.value

        #expect(vm.phase == .cancelled)
        #expect(reconstructor.terminations == [.cancelled])
    }

    @Test func staleStageAndUnusableEventsFromACancelledRunAreIgnored() async {
        let ignoring = CancellationIgnoringReconstructor(scripts: [
            .init(events: [.stage(.meshGeneration), .unusablePhotos(count: 7)], ending: .finished),
        ])
        let vm = makeViewModel(reconstructor: ignoring)
        vm.start()
        vm.cancel()
        let firstTask = vm.task
        vm.start()

        await firstTask?.value

        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))
        #expect(vm.stage == nil)
        #expect(vm.unusablePhotoCount == 0)
    }
}
