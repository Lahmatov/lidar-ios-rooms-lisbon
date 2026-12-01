import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ReconstructionViewModel")
struct ReconstructionViewModelTests {
    typealias Phase = ReconstructionViewModel.Phase

    let scan: ScanMeta
    let store: FakeScanStore
    let reconstructor: FakeReconstructor
    let thumbnails: FakeThumbnailGenerator

    init() {
        scan = .fixture("Mug")
        store = FakeScanStore(scans: [scan])
        store.update { $0.filesOnDisk = ["Checkpoint", "Images", "model.usdz", "thumbnail.jpg"] }
        reconstructor = FakeReconstructor()
        thumbnails = FakeThumbnailGenerator()
    }

    var folder: URL { store.folderURL(id: scan.id, kind: scan.kind) }
    var imagesURL: URL { ObjectScanLayout.imagesDirectory(in: folder) }
    var checkpointURL: URL { ObjectScanLayout.checkpointDirectory(in: folder) }
    var modelURL: URL { ObjectScanLayout.modelURL(in: folder) }
    var thumbnailURL: URL { ObjectScanLayout.thumbnailURL(in: folder) }

    /// `missing` URLs read as absent; everything else exists. No disk access.
    func makeViewModel(
        reconstructor: FakeReconstructor? = nil,
        missing: Set<URL> = []
    ) -> ReconstructionViewModel {
        ReconstructionViewModel(
            scan: scan,
            store: store,
            reconstructor: reconstructor ?? self.reconstructor,
            thumbnails: thumbnails,
            fileExists: { !missing.contains($0) }
        )
    }

    /// Lets the view model's main-actor task run until `condition` holds (or gives up).
    @discardableResult
    func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<10_000 {
            if condition() { return true }
            await Task.yield()
        }
        return condition()
    }

    // MARK: Start

    @Test(arguments: ReconstructionDetail.allCases)
    func requestUsesScanFolderLayoutAndChosenDetail(detail: ReconstructionDetail) throws {
        let vm = makeViewModel()
        vm.detail = detail
        vm.start()

        let request = try #require(reconstructor.requests.first)
        #expect(reconstructor.requests.count == 1)
        #expect(request.imagesDirectory == folder.appending(path: "Images", directoryHint: .isDirectory))
        #expect(request.checkpointDirectory == folder.appending(path: "Checkpoint", directoryHint: .isDirectory))
        #expect(request.outputModelURL == folder.appending(path: "model.usdz", directoryHint: .notDirectory))
        #expect(request.detail == detail)
        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))
        #expect(vm.isBusy)
        #expect(!vm.canStart)
        #expect(!vm.canChangeDetail)
    }

    @Test func missingCheckpointIsNotPassed() throws {
        let vm = makeViewModel(missing: [checkpointURL])
        vm.start()
        let request = try #require(reconstructor.requests.first)
        #expect(request.checkpointDirectory == nil)
    }

    @Test func defaultsBeforeStart() {
        let vm = makeViewModel()
        #expect(vm.phase == .idle)
        #expect(vm.detail == .reduced)
        #expect(vm.isSupported)
        #expect(vm.canStart)
        #expect(vm.canChangeDetail)
        #expect(!vm.isBusy)
        #expect(vm.progressFraction == nil)
        #expect(vm.progressText == "")
        #expect(vm.failureMessage == nil)
        #expect(vm.statusTitle == "Ready to create the model")
    }

    @Test func unsupportedDeviceFailsWithoutCallingReconstructor() {
        let unsupported = FakeReconstructor(isSupported: false)
        let vm = makeViewModel(reconstructor: unsupported)

        #expect(!vm.isSupported)
        #expect(!vm.canStart)
        vm.start()

        #expect(unsupported.requests.isEmpty)
        #expect(vm.phase == .failed(ReconstructionViewModel.unsupportedMessage))
        #expect(ReconstructionViewModel.unsupportedMessage == ReconstructionError.notSupported.errorDescription)
        #expect(vm.task == nil)
    }

    @Test func missingImagesFolderFailsWithNoImages() {
        let vm = makeViewModel(missing: [imagesURL])
        vm.start()

        #expect(reconstructor.requests.isEmpty)
        #expect(vm.phase == .failed("This scan has no captured images to reconstruct from."))
        #expect(vm.failureMessage == "This scan has no captured images to reconstruct from.")
        #expect(vm.statusTitle == "Couldn't create the model")
    }

    @Test func startWhileRunningIsIgnored() {
        let vm = makeViewModel()
        vm.start()
        vm.start()
        #expect(reconstructor.requests.count == 1)
    }

    // MARK: Progress

    @Test func progressEventsUpdatePhase() async {
        let vm = makeViewModel()
        vm.start()

        reconstructor.continuation?.yield(.progress(fraction: 0.25, estimatedRemaining: 170))
        let reached1 = await waitUntil { vm.phase == .running(fraction: 0.25, estimatedRemaining: 170) }
        #expect(reached1)
        #expect(vm.progressFraction == 0.25)
        #expect(vm.progressText == "25% · About 3 min left")
        #expect(vm.statusTitle == "Creating model…")

        reconstructor.continuation?.yield(.progress(fraction: 0.5, estimatedRemaining: nil))
        let reached2 = await waitUntil { vm.phase == .running(fraction: 0.5, estimatedRemaining: nil) }
        #expect(reached2)
        #expect(vm.progressText == "50%")
    }

    @Test func invalidProgressValuesAreSanitized() {
        typealias VM = ReconstructionViewModel
        #expect(VM.runningPhase(fraction: .nan, estimatedRemaining: 10) == nil)
        #expect(VM.runningPhase(fraction: 1.7, estimatedRemaining: -5) == .running(fraction: 1, estimatedRemaining: nil))
        #expect(VM.runningPhase(fraction: -0.2, estimatedRemaining: .infinity) == .running(fraction: 0, estimatedRemaining: nil))
        #expect(VM.runningPhase(fraction: 0.4, estimatedRemaining: 30) == .running(fraction: 0.4, estimatedRemaining: 30))

        let vm = makeViewModel()
        vm.start()
        vm.handleProgress(fraction: 0.3, estimatedRemaining: nil)
        vm.handleProgress(fraction: .nan, estimatedRemaining: nil)
        #expect(vm.phase == .running(fraction: 0.3, estimatedRemaining: nil))
    }

    @Test func progressOutsideRunningIsIgnored() {
        let vm = makeViewModel()
        vm.handleProgress(fraction: 0.5, estimatedRemaining: nil)
        #expect(vm.phase == .idle)
    }

    @Test(arguments: zip(
        [0.0, 0.004, 0.29, 0.42, 0.999, 1.0, 1.5, -1.0, Double.nan],
        ["0%", "0%", "29%", "42%", "99%", "100%", "100%", "0%", "0%"]
    ))
    func percentText(fraction: Double, expected: String) {
        #expect(ReconstructionViewModel.percentText(for: fraction) == expected)
    }

    @Test(arguments: zip(
        [nil, -1, Double.nan, Double.infinity, 0, 59, 60, 61, 170, 3_540, 3_600, 3_900, 7_200] as [TimeInterval?],
        [
            nil, nil, nil, nil,
            "Less than a minute left", "Less than a minute left",
            "About 1 min left", "About 2 min left", "About 3 min left", "About 59 min left",
            "About 1 h left", "About 1 h 5 min left", "About 2 h left",
        ] as [String?]
    ))
    func remainingText(seconds: TimeInterval?, expected: String?) {
        #expect(ReconstructionViewModel.remainingText(for: seconds) == expected)
    }

    // MARK: Completion

    @Test func completionWritesThumbnailSyncsMetaAndCompletes() async throws {
        let vm = makeViewModel()
        vm.start()
        let continuation = try #require(reconstructor.continuation)
        continuation.yield(.progress(fraction: 1, estimatedRemaining: 0))
        continuation.yield(.completed(modelURL))
        continuation.finish()
        await vm.task?.value

        #expect(thumbnails.calls == [
            FakeThumbnailGenerator.Call(imagesDirectory: imagesURL, outputURL: thumbnailURL, maxPixelSize: 512),
        ])
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: "thumbnail.jpg")])

        let synced = try #require(store.snapshot.scans.first)
        #expect(synced.thumbnailFile == "thumbnail.jpg")
        #expect(synced.files == ["Checkpoint", "Images", "model.usdz", "thumbnail.jpg"])
        #expect(vm.phase == .completed(synced))
        #expect(vm.statusTitle == "Model ready")
        #expect(!vm.isBusy)
        #expect(!vm.canStart, "A completed model is not rebuilt from this screen")
    }

    @Test func thumbnailFailureStillCompletesWithoutThumbnail() async throws {
        let failingThumbnails = FakeThumbnailGenerator(error: .noImages)
        let vm = ReconstructionViewModel(
            scan: scan, store: store, reconstructor: reconstructor, thumbnails: failingThumbnails,
            fileExists: { _ in true }
        )
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(failingThumbnails.calls.count == 1)
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: nil)])
        let synced = try #require(store.snapshot.scans.first)
        #expect(synced.thumbnailFile == nil)
        #expect(vm.phase == .completed(synced))
    }

    @Test func thumbnailMissingOnDiskIsNotRecorded() async {
        let vm = makeViewModel(missing: [thumbnailURL])
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: nil)])
        guard case .completed = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
    }

    @Test func missingOutputFileFails() async {
        let vm = makeViewModel(missing: [modelURL])
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(vm.phase == .failed("Reconstruction finished but no model file was written."))
        #expect(thumbnails.calls.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(vm.canStart)
    }

    @Test func syncFailureFailsWithExplanation() async {
        store.update { $0.syncError = .fileSystem("disk full") }
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(vm.phase == .failed("The model was saved, but the scan couldn't be updated. File system error: disk full"))
    }

    // MARK: Failures

    @Test func thrownErrorShowsItsMessage() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.progress(fraction: 0.4, estimatedRemaining: nil))
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("Not enough images."))
        await vm.task?.value

        #expect(vm.phase == .failed("Reconstruction failed: Not enough images."))
        #expect(vm.failureMessage == "Reconstruction failed: Not enough images.")
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func streamEndingWithoutCompletionFailsWithOutputMissing() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.progress(fraction: 0.9, estimatedRemaining: nil))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(vm.phase == .failed(ReconstructionError.outputMissing.errorDescription ?? ""))
    }

    @Test func restartAfterFailureStartsNewRun() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("boom"))
        await vm.task?.value
        #expect(vm.canStart)

        vm.detail = .medium
        vm.start()
        #expect(reconstructor.requests.map(\.detail) == [.reduced, .medium])
        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))

        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value
        guard case .completed = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
    }

    // MARK: Cancel

    @Test func cancelStopsRunAndTerminatesStream() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.progress(fraction: 0.2, estimatedRemaining: nil))
        let reached3 = await waitUntil { vm.progressFraction == 0.2 }
        #expect(reached3)

        vm.cancel()
        #expect(vm.phase == .cancelled)
        #expect(vm.statusTitle == "Stopped. Your photos are kept, so you can try again.")
        await vm.task?.value

        #expect(reconstructor.terminations == [.cancelled])
        #expect(vm.phase == .cancelled)
        #expect(vm.canStart)
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func eventsBufferedBeforeCancelAreIgnored() async {
        let vm = makeViewModel()
        vm.start()
        // Queued before the task had a chance to run, then cancelled in the same turn.
        reconstructor.continuation?.yield(.progress(fraction: 0.7, estimatedRemaining: nil))
        reconstructor.continuation?.yield(.completed(modelURL))
        vm.cancel()
        await vm.task?.value

        #expect(vm.phase == .cancelled)
        #expect(reconstructor.terminations.contains(.cancelled))
        #expect(thumbnails.calls.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func lateEventsFromCancelledRunDoNotAffectNewRun() async {
        let vm = makeViewModel()
        vm.start()
        let firstRun = reconstructor.continuation(forRun: 0)
        vm.cancel()
        let firstTask = vm.task
        vm.start()

        firstRun?.yield(.progress(fraction: 0.9, estimatedRemaining: nil))
        firstRun?.finish(throwing: ReconstructionError.failed("late"))
        await firstTask?.value
        // NOTE: The old task is cancelled, so its late events may never be delivered at all;
        // the `runID` guard is defence in depth. Either way the new run must be untouched.
        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))

        reconstructor.continuation(forRun: 1)?.yield(.progress(fraction: 0.1, estimatedRemaining: nil))
        let reached4 = await waitUntil { vm.phase == .running(fraction: 0.1, estimatedRemaining: nil) }
        #expect(reached4)
        #expect(reconstructor.requests.count == 2)
    }

    @Test func cancelAfterCompletionHasNoEffect() async throws {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        let synced = try #require(store.snapshot.scans.first)
        vm.cancel()
        #expect(vm.phase == .completed(synced))
    }
}

@Suite("UnsupportedReconstructor")
struct UnsupportedReconstructorTests {
    @Test func isNeverSupportedAndThrowsNotSupported() async {
        let reconstructor = UnsupportedReconstructor()
        #expect(!reconstructor.isSupported)

        let request = ReconstructionRequest(
            imagesDirectory: URL(filePath: "/tmp/Images", directoryHint: .isDirectory),
            checkpointDirectory: nil,
            outputModelURL: URL(filePath: "/tmp/model.usdz"),
            detail: .reduced
        )
        await #expect(throws: ReconstructionError.notSupported) {
            for try await _ in reconstructor.reconstruct(request) {
                Issue.record("Expected no events")
            }
        }
    }
}
