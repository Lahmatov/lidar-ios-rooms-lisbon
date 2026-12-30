import Foundation
import Testing
@testable import ScanSpaceKit

/// Manually advanced clock for the hint hold and announcement tests.
@MainActor
final class ScanTuneCaptureClock {
    var date: Date

    init(_ date: Date = TestDates.jan3) {
        self.date = date
    }

    func advance(by seconds: TimeInterval) {
        date = date.addingTimeInterval(seconds)
    }
}

/// Polls (with real sleeps) until `condition` holds or `timeout` passes.
/// The limit is generous because the parallel suite can keep the main actor busy for seconds.
@MainActor
func scanTuneCaptureWait(timeout: TimeInterval = 30, until condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return condition()
}

@MainActor
@Suite("ObjectCaptureViewModel guidance")
struct ScanTuneCaptureObjectViewModelTests {
    let store: FakeScanStore
    let controller: FakeObjectCaptureController
    let clock: ScanTuneCaptureClock

    init() {
        store = FakeScanStore()
        controller = FakeObjectCaptureController()
        clock = ScanTuneCaptureClock()
    }

    func makeViewModel() -> ObjectCaptureViewModel {
        let clock = self.clock
        return ObjectCaptureViewModel(controller: controller, store: store, now: { clock.date })
    }

    func makeCapturingViewModel() -> ObjectCaptureViewModel {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.capturing))
        return vm
    }

    // MARK: Image count

    @Test func imageCountEventUpdatesCountAndTexts() {
        let vm = makeCapturingViewModel()
        #expect(vm.imageCount == 0)
        #expect(vm.imageCountText == "0 photos")

        vm.handle(.imageCountChanged(taken: 24, maximum: 200))

        #expect(vm.imageCount == 24)
        #expect(vm.maximumImageCount == 200)
        #expect(vm.imageCountText == "24 of 200 photos")
        #expect(vm.coverageText.hasPrefix("24 photos, pass 1 of 3. Aim for 20-30 per pass"))
        #expect(vm.finishWarning == nil)
    }

    @Test func fewPhotosWarnButFinishStillWorks() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 12, maximum: nil))

        #expect(vm.finishWarning?.hasPrefix("Only 12 photos so far.") == true)
        vm.finish()
        #expect(vm.phase == .finishing)
        #expect(controller.calls.last == .finish)
    }

    @Test func invalidCountsAreSanitised() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: -4, maximum: 0))
        #expect(vm.imageCount == 0)
        #expect(vm.maximumImageCount == nil)
    }

    @Test func eachPassCountsItsOwnPhotos() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 25, maximum: nil))
        vm.handle(.scanPassCompleted)
        vm.continueWithoutFlip()
        #expect(vm.progress.imagesThisPass == 0)

        vm.handle(.imageCountChanged(taken: 30, maximum: nil))
        #expect(vm.progress.imagesThisPass == 5)
        #expect(vm.coverageText.hasPrefix("30 photos (5 in this pass), pass 2 of 3."))
    }

    @Test func flipStartsANewPassCount() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 22, maximum: nil))
        vm.handle(.scanPassCompleted)
        vm.flipAndContinue()
        vm.handle(.stateChanged(.capturing))
        vm.handle(.imageCountChanged(taken: 23, maximum: nil))
        #expect(vm.progress.imagesThisPass == 1)
        #expect(vm.progress.scanPass == 2)
    }

    @Test func countThatGoesDownNeverMakesThePassNegative() {
        let vm = makeCapturingViewModel()
        vm.handle(.imageCountChanged(taken: 25, maximum: nil))
        vm.handle(.scanPassCompleted)
        vm.continueWithoutFlip()
        vm.handle(.imageCountChanged(taken: 3, maximum: nil))
        #expect(vm.progress.imagesThisPass == 0)
        vm.handle(.imageCountChanged(taken: 5, maximum: nil))
        #expect(vm.progress.imagesThisPass == 2)
    }

    // MARK: Primary hint

    @Test func capturingShowsCoverageAdvice() {
        let vm = makeCapturingViewModel()
        #expect(vm.primaryHint == .coverage(.building))
        #expect(vm.primaryHintMessage == ObjectCaptureHint.coverage(.building).message)
    }

    @Test func trackingLossIsShownFirst() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.stateChanged(.ready))
        #expect(vm.primaryHint == nil, "Nothing to advise before capturing")

        vm.handle(.trackingChanged(isNormal: false))
        #expect(!vm.isTrackingNormal)
        #expect(vm.primaryHint == .trackingLost)
    }

    @Test func noHintWhileStarting() {
        let vm = makeViewModel()
        vm.start()
        vm.handle(.trackingChanged(isNormal: false))
        #expect(vm.phase == .starting)
        #expect(vm.primaryHint == nil)
    }

    @Test func newerHintWaitsForTheHoldTime() {
        let vm = makeCapturingViewModel()
        #expect(vm.primaryHint == .coverage(.building))

        // Binary fractions keep the date arithmetic exact.
        clock.advance(by: 0.25)
        vm.handle(.feedbackChanged([.movingTooFast]))
        #expect(vm.primaryHint == .coverage(.building), "Held for at least a second")
        #expect(vm.hintRefreshTask != nil)

        clock.advance(by: 0.75)
        vm.refreshPrimaryHint()
        #expect(vm.primaryHint == .feedback(.movingTooFast))
        #expect(vm.hintRefreshTask == nil)
    }

    @Test func higherPriorityProblemReplacesTheHintAfterTheHold() {
        let vm = makeCapturingViewModel()
        clock.advance(by: 2)
        vm.handle(.feedbackChanged([.outOfFieldOfView]))
        #expect(vm.primaryHint == .feedback(.outOfFieldOfView))

        clock.advance(by: 2)
        vm.handle(.feedbackChanged([.outOfFieldOfView, .environmentTooDark]))
        #expect(vm.primaryHint == .feedback(.environmentTooDark))
    }

    @Test func passPromptAndFinalPhasesClearTheHintAtOnce() {
        let vm = makeCapturingViewModel()
        vm.handle(.feedbackChanged([.movingTooFast]))
        vm.handle(.scanPassCompleted)
        #expect(vm.primaryHint == nil)
        #expect(vm.hintRefreshTask == nil)

        vm.continueWithoutFlip()
        #expect(vm.primaryHint == .feedback(.movingTooFast), "Shown again at once after the prompt")

        vm.cancel()
        #expect(vm.primaryHint == nil)
        #expect(vm.hintRefreshTask == nil)
    }

    @Test func finishingClearsTheHint() {
        let vm = makeCapturingViewModel()
        vm.finish()
        #expect(vm.primaryHint == nil)
    }

    @Test func heldHintIsReplacedAutomaticallyOnceTheHoldIsOver() async {
        // Real clock: the scheduled re-check must fire without another event.
        let vm = ObjectCaptureViewModel(controller: controller, store: store, now: { Date() })
        vm.start()
        vm.handle(.stateChanged(.capturing))
        vm.handle(.feedbackChanged([.objectTooFar]))
        #expect(vm.primaryHint == .coverage(.building))

        let replaced = await scanTuneCaptureWait { vm.primaryHint == .feedback(.objectTooFar) }
        #expect(replaced)
    }

    // MARK: VoiceOver

    @Test func hintAnnouncementsAreDeduplicatedAndThrottled() {
        let vm = makeCapturingViewModel()
        #expect(vm.nextHintAnnouncement() == ObjectCaptureHint.coverage(.building).message)
        #expect(vm.nextHintAnnouncement() == nil, "Same hint")

        clock.advance(by: 1.5)
        vm.handle(.feedbackChanged([.movingTooFast]))
        #expect(vm.primaryHint == .feedback(.movingTooFast))
        #expect(vm.nextHintAnnouncement() == nil, "Less than two seconds since the last one")

        clock.advance(by: 1)
        vm.handle(.feedbackChanged([.objectTooClose]))
        #expect(vm.nextHintAnnouncement() == ObjectCaptureFeedback.objectTooClose.message)
    }

    // MARK: Stream wiring

    @Test func newEventsTravelThroughTheControllerStream() async {
        let vm = makeViewModel()
        vm.start()

        controller.send(.stateChanged(.capturing))
        controller.send(.imageCountChanged(taken: 7, maximum: 150))
        controller.send(.trackingChanged(isNormal: false))
        controller.send(.feedbackChanged([.overCapturing, .objectNotDetected]))
        controller.finishStream()
        await vm.eventsTask?.value

        #expect(vm.imageCount == 7)
        #expect(vm.maximumImageCount == 150)
        #expect(!vm.isTrackingNormal)
        #expect(vm.feedback == [.overCapturing, .objectNotDetected])
        #expect(vm.feedbackMessages == [
            ObjectCaptureFeedback.overCapturing.message,
            ObjectCaptureFeedback.objectNotDetected.message,
        ])
    }

    @Test func newEventsAfterCancelAreIgnored() {
        let vm = makeCapturingViewModel()
        vm.cancel()
        vm.handle(.imageCountChanged(taken: 9, maximum: nil))
        vm.handle(.trackingChanged(isNormal: false))
        #expect(vm.imageCount == 0)
        #expect(vm.isTrackingNormal)
        #expect(vm.primaryHint == nil)
    }
}
