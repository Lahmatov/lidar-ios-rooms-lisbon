import Foundation
import Testing
@testable import ScanSpaceKit

@MainActor
@Suite("ObjectCaptureViewModel")
struct ObjectCaptureViewModelTests {
    typealias Phase = ObjectCaptureViewModel.Phase

    let store: FakeScanStore
    let controller: FakeObjectCaptureController

    init() {
        store = FakeScanStore()
        controller = FakeObjectCaptureController()
    }

    func makeViewModel() -> ObjectCaptureViewModel {
        ObjectCaptureViewModel(controller: controller, store: store, now: { TestDates.jan3 })
    }

    /// Started view model whose session reports `.capturing`.
    func makeCapturingViewModel() -> ObjectCaptureViewModel {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.capturing))
        return vm
    }

    // MARK: Start

    @Test func startCreatesScanAndStartsSessionInsideScanFolder() throws {
        let vm = makeViewModel()
        vm.start()

        let scan = try #require(vm.scan)
        #expect(scan.kind == .object)
        let expectedName = "Object " + TestDates.jan3.formatted(date: .abbreviated, time: .shortened)
        #expect(store.snapshot.createCalls == [expectedName])

        let folder = store.folderURL(id: scan.id, kind: .object)
        #expect(controller.calls == [
            .events,
            .start(
                imagesDirectory: folder.appending(path: "Images", directoryHint: .isDirectory),
                checkpointDirectory: folder.appending(path: "Checkpoint", directoryHint: .isDirectory)
            ),
        ])
        #expect(vm.phase == .starting)
        #expect(vm.instruction == "Starting camera…")
        #expect(vm.scanPass == 1)
    }

    @Test func startTwiceHasNoEffect() {
        let vm = makeViewModel()
        vm.start()
        vm.start()
        #expect(store.snapshot.createCalls.count == 1)
        #expect(controller.calls.filter { $0 == .events }.count == 1)
    }

    @Test func sessionStartFailureDeletesScanAndShowsError() throws {
        controller.startError = .notSupported
        let vm = makeViewModel()
        vm.start()

        let createdID = try #require(store.snapshot.deleteCalls.first)
        #expect(store.snapshot.deleteCalls == [createdID])
        #expect(store.snapshot.scans.isEmpty)
        #expect(vm.scan == nil)
        #expect(vm.phase == .failed(UnsupportedCaptureMessage.body(for: .object)))
        #expect(!vm.canKeepFailedScan)
        #expect(vm.eventsTask == nil)
    }

    @Test func startFailureWhenDeleteAlsoFailsKeepsScanVisible() throws {
        controller.startError = .notSupported
        store.update { $0.deleteError = .fileSystem("busy") }
        let vm = makeViewModel()
        vm.start()

        let scanID = try #require(vm.scan?.id)
        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(store.snapshot.scans.contains { $0.id == scanID })
        #expect(vm.phase == .failed(UnsupportedCaptureMessage.body(for: .object)))
        // The folder could not be removed, so the failure alert lets the user discard it again.
        #expect(vm.canKeepFailedScan)
        #expect(vm.eventsTask == nil)
    }

    @Test func createFailureShowsErrorWithoutStartingSession() {
        store.update { $0.createError = .fileSystem("disk full") }
        let vm = makeViewModel()
        vm.start()

        #expect(vm.phase == .failed("File system error: disk full"))
        #expect(controller.calls.isEmpty)
        #expect(vm.scan == nil)
    }

    // MARK: State mapping

    @Test(arguments: zip(
        [
            ObjectCaptureState.initializing, .ready, .detecting, .capturing, .finishing, .failed("Camera lost"),
        ],
        [
            ObjectCaptureViewModel.Phase.starting, .ready, .detecting, .capturing, .finishing, .failed("Camera lost"),
        ]
    ))
    func sessionStateMapsToPhase(state: ObjectCaptureState, expected: Phase) {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(state))
        #expect(vm.phase == expected)
    }

    @Test(arguments: zip(
        [ObjectCaptureState.initializing, .ready, .detecting, .capturing, .finishing, .failed("x")],
        [true, true, true, true, false, false]
    ))
    func captureViewIsShownOnlyWhileScanning(state: ObjectCaptureState, isShown: Bool) {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(state))
        #expect(vm.isShowingCaptureView == isShown)
    }

    @Test func captureViewIsShownRightAfterStart() {
        let vm = makeViewModel()
        #expect(!vm.isShowingCaptureView, "No session before start()")
        vm.start()
        // Apple's sample shows ObjectCaptureView right after `session.start`, before any state event.
        #expect(vm.phase == .starting)
        #expect(vm.isShowingCaptureView)
    }

    @Test func captureViewStaysDuringPassPrompt() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)
        #expect(vm.phase == .passCompleted)
        #expect(vm.isShowingCaptureView)
    }

    @Test func captureViewIsHiddenAfterCompletionAndCancel() {
        let completed = makeCapturingViewModel()
        completed.handle(.stateChanged(.completed))
        #expect(!completed.isShowingCaptureView)

        let cancelled = makeCapturingViewModel()
        cancelled.cancel()
        #expect(!cancelled.isShowingCaptureView)
    }

    @Test func sessionFailureKeepsScanForLater() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))
        vm.handle(.stateChanged(.failed("Tracking lost")))
        #expect(vm.phase == .failed("Tracking lost"))
        #expect(vm.instruction == "Tracking lost")
        #expect(vm.canKeepFailedScan)
        #expect(store.snapshot.deleteCalls.isEmpty)
    }

    /// E.g. camera access denied: nothing was photographed, so nothing is worth keeping.
    @Test func sessionFailureWithoutPhotosDeletesTheEmptyScan() throws {
        let vm = makeViewModel()
        vm.start()
        let scanID = try #require(vm.scan?.id)
        vm.handle(.stateChanged(.failed("No camera")))

        #expect(vm.phase == .failed("No camera"))
        #expect(!vm.canKeepFailedScan)
        #expect(vm.scan == nil)
        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(store.snapshot.scans.isEmpty)
    }

    /// A failing session may reset its counter; the photos are still on disk.
    @Test func sessionFailureKeepsScanEvenIfTheCounterWasReset() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))
        vm.handle(.imageCountChanged(taken: 0, maximum: nil))
        vm.handle(.stateChanged(.failed("Tracking lost")))

        #expect(vm.canKeepFailedScan)
        #expect(store.snapshot.deleteCalls.isEmpty)
    }

    @Test func eventsBeforeStartAreIgnored() {
        let vm = makeViewModel()
        vm.handle(.stateChanged(.ready))
        #expect(vm.phase == .idle)
    }

    // MARK: Detection and capture actions

    @Test func detectionFlowForwardsToController() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        vm.startDetecting()
        vm.handle(.stateChanged(.detecting))
        vm.resetDetection()
        vm.startCapturing()

        #expect(Array(controller.calls.dropFirst(2)) == [.startDetecting, .resetDetection, .startCapturing])
    }

    @Test func detectionThatCannotStartShowsHintUntilNextState() {
        controller.startDetectingResult = false
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        vm.startDetecting()

        #expect(vm.phase == .ready)
        #expect(vm.errorMessage == "Couldn't find the object. Point at it and try again.")

        vm.handle(.stateChanged(.ready))
        #expect(vm.errorMessage == nil)
    }

    @Test func actionsOutsideTheirPhaseAreIgnored() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        vm.startCapturing()
        vm.resetDetection()
        vm.finish()
        vm.flipAndContinue()
        vm.continueWithoutFlip()

        #expect(controller.calls.count == 2, "Only events() and start()")
        #expect(vm.phase == .ready)
    }

    @Test func finishShowsFinishingRightAway() {
        let vm = makeCapturingViewModel()
        vm.finish()
        #expect(controller.calls.last == .finish)
        #expect(vm.phase == .finishing)
        #expect(vm.instruction == "Saving images…")
        #expect(vm.hasCapturedImages)
    }

    // MARK: Scan passes

    @Test func scanPassCompletedShowsPrompt() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)

        #expect(vm.phase == .passCompleted)
        #expect(vm.canBeginAnotherPass)
        #expect(vm.passPromptTitle == "Scan pass complete")
        #expect(vm.instruction == "Flip the object on its side to capture the bottom, or finish now.")

        // The session still reports `.capturing`; that must not hide the prompt.
        vm.handle(.stateChanged(.capturing))
        #expect(vm.phase == .passCompleted)
    }

    @Test func scanPassCompletedIsIgnoredOutsideCapturing() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.detecting))
        vm.handle(.scanPassCompleted)
        #expect(vm.phase == .detecting)
    }

    @Test func flipAndContinueStartsNewPassAfterFlip() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)
        vm.flipAndContinue()

        #expect(controller.calls.last == .beginNewScanPass(afterFlip: true))
        #expect(vm.scanPass == 2)
        #expect(vm.passLabel == "Pass 2 of 3")
        #expect(vm.phase == .ready, "After a flip the box must be detected again")
    }

    @Test func continueWithoutFlipKeepsCapturing() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)
        vm.continueWithoutFlip()

        #expect(controller.calls.last == .beginNewScanPass(afterFlip: false))
        #expect(vm.scanPass == 2)
        #expect(vm.phase == .capturing)
    }

    @Test func noFurtherPassAfterTheLastOne() {
        let vm = makeCapturingViewModel()
        for _ in 1..<ObjectCaptureViewModel.maxScanPasses {
            vm.handle(.scanPassCompleted)
            vm.continueWithoutFlip()
        }
        #expect(vm.scanPass == 3)

        vm.handle(.scanPassCompleted)
        #expect(vm.phase == .passCompleted)
        #expect(!vm.canBeginAnotherPass)
        #expect(vm.passPromptMessage == "That was the last pass. Tap Finish to save the images.")

        let callCount = controller.calls.count
        vm.flipAndContinue()
        vm.continueWithoutFlip()
        #expect(controller.calls.count == callCount)
        #expect(vm.scanPass == 3)

        vm.finish()
        #expect(controller.calls.last == .finish)
    }

    // MARK: Pausing behind prompts

    /// Calls that matter for pausing, in order.
    private func pauseCalls() -> [FakeObjectCaptureController.Call] {
        controller.calls.filter { $0 != .events && $0 != .cancel }.dropFirst().map { $0 }
    }

    @Test func passPromptPausesTheSessionUntilTheFlip() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)
        #expect(pauseCalls() == [.pause])

        vm.flipAndContinue()
        #expect(pauseCalls() == [.pause, .resume, .beginNewScanPass(afterFlip: true)])
    }

    @Test func sessionResumesBeforeTheNextPassAndBeforeFinish() {
        let vm = makeCapturingViewModel()
        vm.handle(.scanPassCompleted)
        vm.continueWithoutFlip()
        vm.handle(.scanPassCompleted)
        vm.finish()

        #expect(pauseCalls() == [
            .pause, .resume, .beginNewScanPass(afterFlip: false),
            .pause, .resume, .finish,
        ])
    }

    @Test func discardPromptPausesOnlyWhileItIsShown() {
        let vm = makeCapturingViewModel()
        vm.setDiscardPromptShown(true)
        #expect(pauseCalls() == [.pause])

        vm.setDiscardPromptShown(false)
        #expect(pauseCalls() == [.pause, .resume])

        vm.setDiscardPromptShown(false)
        #expect(pauseCalls() == [.pause, .resume], "Nothing left to resume")
    }

    @Test func closingTheDiscardPromptKeepsThePauseOfThePassPrompt() {
        let vm = makeCapturingViewModel()
        vm.setDiscardPromptShown(true)
        vm.handle(.scanPassCompleted)
        vm.setDiscardPromptShown(false)
        #expect(pauseCalls() == [.pause])

        vm.finish()
        #expect(pauseCalls() == [.pause, .resume, .finish])
    }

    @Test func discardingDoesNotResumeTheSession() {
        let vm = makeCapturingViewModel()
        vm.setDiscardPromptShown(true)
        vm.cancel()
        vm.setDiscardPromptShown(false)
        #expect(!controller.calls.contains(.resume))
    }

    @Test func discardPromptBeforeCapturingDoesNotPause() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        vm.setDiscardPromptShown(true)
        #expect(pauseCalls().isEmpty)
    }

    /// After a flip the flow is back at `.ready`, but the first pass is on disk.
    @Test func cancelAfterAFlipStillAsksForConfirmation() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        #expect(!vm.hasCapturedImages)

        vm.handle(.stateChanged(.capturing))
        vm.handle(.imageCountChanged(taken: 25, maximum: nil))
        vm.handle(.scanPassCompleted)
        vm.flipAndContinue()
        #expect(vm.phase == .ready)
        #expect(vm.hasCapturedImages)
    }

    // MARK: Finishing that never ends

    @Test func overdueFinishingOffersTheSavedPhotos() async throws {
        store.update { $0.filesOnDisk = ["Images"] }
        let vm = ObjectCaptureViewModel(
            controller: controller, store: store, now: { TestDates.jan3 }, finishingTimeout: .milliseconds(10)
        )
        vm.start()
        vm.handle(.stateChanged(.capturing))
        vm.finish()

        let isOverdue = await PerfVMSupport.waitUntil { vm.isFinishingOverdue }
        #expect(isOverdue)
        #expect(vm.phase == .finishing)

        vm.continueWithSavedPhotos()

        #expect(controller.calls.last == .cancel)
        #expect(store.snapshot.deleteCalls.isEmpty)
        guard case .completed(let meta) = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
        #expect(meta.files == ["Images"])
    }

    @Test func savedPhotosAreNotUsedBeforeTheTimeout() {
        let vm = makeCapturingViewModel()
        vm.finish()
        vm.continueWithSavedPhotos()
        #expect(vm.phase == .finishing)
        #expect(!controller.calls.contains(.cancel))
    }

    // MARK: Completion

    @Test func completedSyncsFileListOnce() throws {
        store.update { $0.filesOnDisk = ["Images", "Checkpoint"] }
        let vm = makeCapturingViewModel()
        vm.finish()
        vm.handle(.stateChanged(.finishing))
        vm.handle(.stateChanged(.completed))
        vm.handle(.stateChanged(.completed))

        let scanID = try #require(vm.scan?.id)
        #expect(store.snapshot.syncCalls == [FakeScanStore.SyncCall(id: scanID, thumbnailFile: nil)])
        guard case .completed(let meta) = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
        #expect(meta.id == scanID)
        #expect(meta.files == ["Checkpoint", "Images"])
        #expect(vm.scan == meta)
        #expect(!vm.isActive)
    }

    @Test func syncFailureFailsButKeepsImages() {
        store.update { $0.syncError = .fileSystem("read-only") }
        let vm = makeCapturingViewModel()
        vm.handle(.stateChanged(.completed))

        #expect(vm.phase == .failed("Couldn't update the scan. File system error: read-only"))
        #expect(vm.canKeepFailedScan)
        #expect(store.snapshot.deleteCalls.isEmpty)
    }

    @Test func discardFailedScanDeletesFolder() throws {
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))
        vm.handle(.stateChanged(.failed("Boom")))
        vm.discardFailedScan()

        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(vm.scan == nil)
        #expect(!vm.canKeepFailedScan)
    }

    @Test func discardIsIgnoredWhileScanning() {
        let vm = makeCapturingViewModel()
        vm.discardFailedScan()
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(vm.scan != nil)
    }

    // MARK: Cancel

    @Test func cancelStopsSessionAndDeletesScan() throws {
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.cancel()

        #expect(controller.calls.last == .cancel)
        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(vm.scan == nil)
        #expect(vm.phase == .cancelled)
        #expect(vm.eventsTask == nil)
    }

    @Test(arguments: [ScanStoreError.scanNotFound(UUID()), .fileSystem("busy")])
    func cancelSucceedsEvenIfFolderCannotBeDeleted(error: ScanStoreError) throws {
        store.update { $0.deleteError = error }
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.cancel()
        #expect(store.snapshot.deleteCalls == [scanID])
        // The failed delete leaves the folder (and its list entry) behind for the user.
        #expect(store.snapshot.scans.contains { $0.id == scanID })
        #expect(vm.phase == .cancelled)
        #expect(vm.scan == nil)
        #expect(vm.errorMessage == nil)
    }

    @Test func eventsAfterCancelAreIgnored() {
        let vm = makeCapturingViewModel()
        vm.cancel()
        vm.handle(.stateChanged(.completed))
        vm.handle(.feedbackChanged([.movingTooFast]))
        vm.cancel()

        #expect(vm.phase == .cancelled)
        #expect(vm.feedback.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(controller.calls.filter { $0 == .cancel }.count == 1)
    }

    @Test func cancelAfterCompletionDoesNothing() {
        let vm = makeCapturingViewModel()
        vm.handle(.stateChanged(.completed))
        vm.cancel()
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(!controller.calls.contains(.cancel))
    }

    @Test func cancelFromStartingPhaseStopsSessionAndDeletesEmptyScan() throws {
        let vm = makeViewModel()
        vm.start()
        #expect(vm.phase == .starting)
        let scanID = try #require(vm.scan?.id)

        vm.cancel()

        #expect(controller.calls.last == .cancel)
        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(vm.scan == nil)
        #expect(vm.phase == .cancelled)
        #expect(vm.eventsTask == nil)
    }

    @Test func cancelInFailedPhaseKeepsScan() throws {
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))
        vm.handle(.stateChanged(.failed("Tracking lost")))

        vm.cancel()

        // Only `discardFailedScan()` may delete the photos of a failed scan.
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(store.snapshot.scans.contains { $0.id == scanID })
        #expect(vm.scan?.id == scanID)
        #expect(vm.phase == .failed("Tracking lost"))
        #expect(vm.canKeepFailedScan)
        #expect(!controller.calls.contains(.cancel))
    }

    @Test func cancelWhileFinishingKeepsScanAndSession() throws {
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.finish()
        #expect(vm.phase == .finishing)

        vm.cancel()

        // All photos are taken and being saved; cancelling must not delete them.
        #expect(store.snapshot.deleteCalls.isEmpty)
        #expect(vm.scan?.id == scanID)
        #expect(vm.phase == .finishing)
        #expect(!controller.calls.contains(.cancel))

        // The session can still complete normally.
        vm.handle(.stateChanged(.completed))
        guard case .completed(let meta) = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
        #expect(meta.id == scanID)
    }

    @Test func discardFailedScanAfterCancelStillDeletes() throws {
        let vm = makeCapturingViewModel()
        let scanID = try #require(vm.scan?.id)
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))
        vm.handle(.stateChanged(.failed("Boom")))
        vm.cancel()
        vm.discardFailedScan()

        #expect(store.snapshot.deleteCalls == [scanID])
        #expect(vm.scan == nil)
    }

    // MARK: Feedback

    @Test func feedbackIsShownInStableOrder() {
        let vm = makeCapturingViewModel()
        vm.handle(.feedbackChanged([.movingTooFast, .objectTooClose, .objectNotFlippable]))

        #expect(vm.feedbackMessages == ["Move further away", "Slow down"])
        #expect(vm.flipNotRecommended)

        vm.handle(.feedbackChanged([]))
        #expect(vm.feedbackMessages.isEmpty)
        #expect(!vm.flipNotRecommended)
    }

    // MARK: Stream wiring

    @Test func eventsFromControllerStreamReachViewModel() async {
        store.update { $0.filesOnDisk = ["Images"] }
        let vm = makeViewModel()
        vm.start()

        controller.send(.stateChanged(.ready))
        controller.send(.stateChanged(.detecting))
        controller.send(.stateChanged(.capturing))
        controller.send(.feedbackChanged([.environmentLowLight]))
        controller.send(.stateChanged(.finishing))
        controller.send(.stateChanged(.completed))
        controller.finishStream()
        await vm.eventsTask?.value

        #expect(vm.feedback == [.environmentLowLight])
        guard case .completed(let meta) = vm.phase else {
            Issue.record("Expected .completed, got \(vm.phase)")
            return
        }
        #expect(meta.files == ["Images"])
        #expect(vm.eventsTask == nil, "The task clears itself once the stream ends")
    }

    @Test func streamEventsAfterCancelAreDropped() async {
        // A real session may still emit while shutting down; keep the stream open after cancel().
        controller.finishesStreamOnCancel = false
        let vm = makeViewModel()
        vm.start()
        let task = vm.eventsTask

        controller.send(.stateChanged(.capturing))
        vm.cancel()
        controller.send(.stateChanged(.completed))
        controller.send(.feedbackChanged([.movingTooFast]))
        controller.finishStream()
        await task?.value

        #expect(vm.phase == .cancelled)
        #expect(vm.feedback.isEmpty)
        #expect(store.snapshot.syncCalls.isEmpty)
        #expect(vm.eventsTask == nil)
    }
}
