import Foundation
import Synchronization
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

    /// `missing` URLs read as absent; everything else exists. No disk access: removed
    /// files are only recorded in `removed`.
    func makeViewModel(
        reconstructor: (any PhotogrammetryReconstructing)? = nil,
        thumbnails: FakeThumbnailGenerator? = nil,
        missing: Set<URL> = [],
        removed: RemovedFiles = RemovedFiles(),
        now: @escaping () -> Date = { Date() }
    ) -> ReconstructionViewModel {
        ReconstructionViewModel(
            scan: scan,
            store: store,
            reconstructor: reconstructor ?? self.reconstructor,
            thumbnails: thumbnails ?? self.thumbnails,
            fileExists: { !missing.contains($0) },
            containsPhotos: { !missing.contains($0) },
            removeFile: { removed.append($0) },
            now: now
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

    /// The capture creates `Images/` before the first photo.
    @Test func emptyImagesFolderFailsWithNoImages() throws {
        let vm = ReconstructionViewModel(
            scan: scan, store: store, reconstructor: reconstructor, thumbnails: thumbnails,
            fileExists: { _ in true },
            containsPhotos: { _ in false },
            removeFile: { _ in }
        )
        vm.start()

        #expect(reconstructor.requests.isEmpty)
        #expect(vm.phase == .failed("This scan has no captured images to reconstruct from."))
    }

    @Test func missingImagesFolderFailsWithNoImages() {
        let vm = makeViewModel(missing: [imagesURL])
        vm.start()

        #expect(reconstructor.requests.isEmpty)
        #expect(vm.phase == .failed("This scan has no captured images to reconstruct from."))
        #expect(vm.failureMessage == "This scan has no captured images to reconstruct from.")
        #expect(vm.statusTitle == "Couldn't create the model")
    }

    @Test func startDeletesPartialModelLeftByAnEarlierRun() throws {
        let removed = RemovedFiles()
        let vm = makeViewModel(removed: removed)
        vm.start()

        #expect(removed.urls == [folder.appending(path: "model.partial.usdz", directoryHint: .notDirectory)])
        #expect(removed.urls == [ModelInstaller.partialURL(for: modelURL)])
        #expect(reconstructor.requests.count == 1)
    }

    @Test func startThatCannotRunDeletesNothing() {
        let removed = RemovedFiles()
        let vm = makeViewModel(missing: [imagesURL], removed: removed)
        vm.start()
        #expect(removed.urls.isEmpty)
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
            fileExists: { _ in true },
            containsPhotos: { _ in true }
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

    @Test func checkpointIsDeletedOnceTheModelIsInstalled() async {
        let removed = RemovedFiles()
        let vm = makeViewModel(removed: removed)
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()
        await vm.task?.value

        #expect(removed.urls == [ModelInstaller.partialURL(for: modelURL), checkpointURL])
    }

    @Test func checkpointIsKeptAfterAFailureSoTheNextRunIsFaster() async {
        let removed = RemovedFiles()
        let vm = makeViewModel(removed: removed)
        vm.start()
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("boom"))
        await vm.task?.value

        #expect(!removed.urls.contains(checkpointURL))
    }

    // MARK: Background

    /// Lets the current run fail and waits until its task ended.
    func failCurrentRun(of vm: ReconstructionViewModel) async {
        let task = vm.task
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("GPU"))
        await task?.value
    }

    @Test func aRunThatFailsInTheBackgroundRestartsOnReturn() async {
        let vm = makeViewModel()
        vm.start()
        vm.appDidEnterBackground()
        await failCurrentRun(of: vm)
        #expect(vm.phase == .failed(ReconstructionViewModel.interruptedMessage))
        #expect(reconstructor.requests.count == 1, "No new session while in the background")

        vm.appDidBecomeActive()
        #expect(vm.isBusy)
        #expect(reconstructor.requests.count == 2)
    }

    @Test func aRunThatFailsRightAfterTheReturnRestartsOnlyOnce() async {
        let clock = PerfVMManualClock()
        let vm = makeViewModel(now: { clock.now })
        vm.start()
        vm.appDidEnterBackground()
        vm.appDidBecomeActive()
        clock.advance(by: 2)
        await failCurrentRun(of: vm)
        #expect(vm.isBusy)
        #expect(reconstructor.requests.count == 2)

        vm.appDidEnterBackground()
        vm.appDidBecomeActive()
        await failCurrentRun(of: vm)
        #expect(vm.phase == .failed(ReconstructionViewModel.interruptedMessage))
        #expect(reconstructor.requests.count == 2)

        vm.start()
        #expect(reconstructor.requests.count == 3, "The user can still try again")
    }

    @Test func aLaterFailureIsShownAsItIs() async {
        let clock = PerfVMManualClock()
        let vm = makeViewModel(now: { clock.now })
        vm.start()
        vm.appDidEnterBackground()
        vm.appDidBecomeActive()
        clock.advance(by: ReconstructionViewModel.interruptionGrace + 1)
        await failCurrentRun(of: vm)

        #expect(vm.phase == .failed("Reconstruction failed: GPU"))
        #expect(reconstructor.requests.count == 1)
    }

    @Test func returningWithoutARunStartsNothing() async {
        let vm = makeViewModel()
        vm.appDidEnterBackground()
        vm.appDidBecomeActive()
        #expect(vm.phase == .idle)

        vm.start()
        await failCurrentRun(of: vm)
        vm.appDidEnterBackground()
        vm.appDidBecomeActive()
        #expect(vm.phase == .failed("Reconstruction failed: GPU"))
        #expect(reconstructor.requests.count == 1)
    }

    @Test func aRunCancelledByTheUserIsNotRestarted() {
        let vm = makeViewModel()
        vm.start()
        vm.appDidEnterBackground()
        vm.cancel()
        vm.appDidBecomeActive()
        #expect(vm.phase == .cancelled)
        #expect(reconstructor.requests.count == 1)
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
        // Buffered before the cancel: `AsyncThrowingStream` still hands these to the old
        // (cancelled) task. Events yielded after the cancel would simply be dropped by the
        // stream and prove nothing about the `runID` guard.
        firstRun?.yield(.progress(fraction: 0.9, estimatedRemaining: nil))
        firstRun?.finish(throwing: ReconstructionError.failed("late"))
        vm.cancel()
        let firstTask = vm.task
        vm.start()

        await firstTask?.value
        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))

        reconstructor.continuation(forRun: 1)?.yield(.progress(fraction: 0.1, estimatedRemaining: nil))
        let reached4 = await waitUntil { vm.phase == .running(fraction: 0.1, estimatedRemaining: nil) }
        #expect(reached4)
        #expect(reconstructor.requests.count == 2)
    }

    /// The producer ignores cancellation and its whole run is already buffered, so the old
    /// task really receives run 0's events after run 1 started. Only the `runID` guard keeps
    /// them away from run 1.
    @Test(arguments: [
        CancellationIgnoringReconstructor.Script(
            events: [.progress(fraction: 0.9, estimatedRemaining: 5)]
        ),
        CancellationIgnoringReconstructor.Script(
            events: [.progress(fraction: 0.9, estimatedRemaining: nil)],
            ending: .failed(.failed("late"))
        ),
        CancellationIgnoringReconstructor.Script(
            events: [.progress(fraction: 1, estimatedRemaining: 0)],
            ending: .finished
        ),
    ])
    func staleEventsFromCancelledRunNeverTouchTheNextRun(firstRun: CancellationIgnoringReconstructor.Script) async {
        let ignoring = CancellationIgnoringReconstructor(scripts: [firstRun])
        let vm = makeViewModel(reconstructor: ignoring)
        vm.start()
        vm.cancel()
        let firstTask = vm.task
        vm.start()

        await firstTask?.value

        #expect(ignoring.requests.count == 2)
        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))
        #expect(thumbnails.calls.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)

        ignoring.continuation(forRun: 1)?.yield(.progress(fraction: 0.3, estimatedRemaining: nil))
        let reached = await waitUntil { vm.phase == .running(fraction: 0.3, estimatedRemaining: nil) }
        #expect(reached)
    }

    @Test func staleCompletionFromCancelledRunIsNotFinalized() async {
        let ignoring = CancellationIgnoringReconstructor(scripts: [
            .init(events: [.progress(fraction: 1, estimatedRemaining: 0), .completed(modelURL)], ending: .finished),
        ])
        let vm = makeViewModel(reconstructor: ignoring)
        vm.start()
        vm.cancel()
        let firstTask = vm.task
        vm.start()

        await firstTask?.value

        #expect(vm.phase == .running(fraction: 0, estimatedRemaining: nil))
        #expect(thumbnails.calls.isEmpty, "Run 0's model must not be finalized on behalf of run 1")
        #expect(store.snapshot.syncCalls.isEmpty)
    }

    @Test func cancelWhileFinalizingLeavesConsistentState() async throws {
        let gate = FakeThumbnailGenerator.Gate()
        defer { gate.open() }
        let gatedThumbnails = FakeThumbnailGenerator(gate: gate)
        let vm = makeViewModel(thumbnails: gatedThumbnails)
        vm.start()
        reconstructor.continuation?.yield(.completed(modelURL))
        reconstructor.continuation?.finish()

        let reachedFinalizing = await waitUntil { vm.phase == .finalizing }
        #expect(reachedFinalizing)
        #expect(vm.isBusy)
        #expect(!vm.canCancel)

        vm.cancel()
        #expect(vm.phase == .finalizing, "model.usdz is already installed; cancelling now would leave meta.files stale")

        gate.open()
        await vm.task?.value

        #expect(gatedThumbnails.calls.count == 1)
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scan.id, thumbnailFile: "thumbnail.jpg")])
        let synced = try #require(store.snapshot.scans.first)
        #expect(synced.files.contains("model.usdz"))
        #expect(vm.phase == .completed(synced))
    }

    @Test func canCancelOnlyWhileRunning() async {
        let vm = makeViewModel()
        #expect(!vm.canCancel)
        vm.start()
        #expect(vm.canCancel)
        vm.cancel()
        #expect(!vm.canCancel)
        await vm.task?.value
        #expect(!vm.canCancel)
    }

    @Test func cancelBeforeStartHasNoEffect() {
        let vm = makeViewModel()
        vm.cancel()
        #expect(vm.phase == .idle)
        #expect(vm.statusTitle == "Ready to create the model")
    }

    @Test func cancelAfterFailureKeepsTheFailure() async {
        let vm = makeViewModel()
        vm.start()
        reconstructor.continuation?.finish(throwing: ReconstructionError.failed("boom"))
        await vm.task?.value

        vm.cancel()
        #expect(vm.phase == .failed("Reconstruction failed: boom"))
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

/// Not `@MainActor`: `accessibilityAnnouncement` is a pure `nonisolated` function.
@Suite("ReconstructionViewModel announcements")
struct ReconstructionAnnouncementTests {
    typealias VM = ReconstructionViewModel
    typealias Phase = ReconstructionViewModel.Phase

    struct Change: Sendable, CustomStringConvertible {
        var old: Phase
        var new: Phase
        var expected: String?

        var description: String { "\(old) -> \(new)" }
    }

    static let meta = ScanMeta.fixture("Mug")
    static let start = Phase.running(fraction: 0, estimatedRemaining: nil)

    @Test(arguments: [
        Change(old: .idle, new: ReconstructionAnnouncementTests.start, expected: "Creating 3D model"),
        Change(old: .failed("x"), new: ReconstructionAnnouncementTests.start, expected: "Creating 3D model"),
        Change(old: .cancelled, new: ReconstructionAnnouncementTests.start, expected: "Creating 3D model"),
        Change(old: .running(fraction: 1, estimatedRemaining: nil), new: .finalizing, expected: "Saving 3D model"),
        Change(old: .finalizing, new: .completed(ReconstructionAnnouncementTests.meta), expected: "3D model ready"),
        Change(
            old: .running(fraction: 0.4, estimatedRemaining: nil),
            new: .failed("Out of memory."),
            expected: "Couldn't create the 3D model. Out of memory."
        ),
        Change(old: .failed("a"), new: .failed("b"), expected: "Couldn't create the 3D model. b"),
        Change(old: .running(fraction: 0.4, estimatedRemaining: nil), new: .cancelled, expected: "Stopped. Your photos are kept."),
    ])
    func announcesPhaseChanges(change: Change) {
        #expect(VM.accessibilityAnnouncement(from: change.old, to: change.new) == change.expected)
    }

    @Test(arguments: [
        Change(old: .running(fraction: 0.1, estimatedRemaining: nil), new: .running(fraction: 0.2, estimatedRemaining: 30)),
        Change(old: ReconstructionAnnouncementTests.start, new: ReconstructionAnnouncementTests.start),
        Change(old: .finalizing, new: .finalizing),
        Change(old: .failed("same"), new: .failed("same")),
        Change(old: .cancelled, new: .idle),
    ])
    func staysSilentForProgressAndNonChanges(change: Change) {
        #expect(VM.accessibilityAnnouncement(from: change.old, to: change.new) == nil)
    }
}

/// Thread-safe record of `removeFile` calls.
final class RemovedFiles: Sendable {
    private let storage = Mutex<[URL]>([])

    var urls: [URL] { storage.withLock { $0 } }

    func append(_ url: URL) {
        storage.withLock { $0.append(url) }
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
