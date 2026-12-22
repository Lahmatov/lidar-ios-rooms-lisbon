import Foundation
import Testing
@testable import ScanSpaceKit

/// Progress with sensible defaults for the guidance tests.
func scanTuneCaptureProgress(
    imageCount: Int = 0,
    maximum: Int? = nil,
    thisPass: Int? = nil,
    pass: Int = 1
) -> ObjectCaptureProgress {
    ObjectCaptureProgress(
        imageCount: imageCount,
        maximumImageCount: maximum,
        imagesThisPass: thisPass ?? imageCount,
        scanPass: pass,
        maxScanPasses: 3
    )
}

@Suite("ObjectCaptureGuidance")
struct ScanTuneCaptureGuidanceTests {
    typealias Guidance = ObjectCaptureGuidance

    func hint(
        _ feedback: Set<ObjectCaptureFeedback> = [],
        tracking: Bool = true,
        capturing: Bool = true,
        progress: ObjectCaptureProgress = scanTuneCaptureProgress(imageCount: 5)
    ) -> ObjectCaptureHint? {
        Guidance.primaryHint(progress: progress, feedback: feedback, isTrackingNormal: tracking, isCapturing: capturing)
    }

    // MARK: Priority

    @Test func trackingLossBeatsEverything() {
        let everything = Set(ObjectCaptureFeedback.allCases)
        #expect(hint(everything, tracking: false) == .trackingLost)
        #expect(hint([], tracking: false, capturing: false) == .trackingLost)
    }

    @Test func feedbackFollowsThePriorityOrder() {
        #expect(hint([.outOfFieldOfView, .movingTooFast, .environmentTooDark]) == .feedback(.environmentTooDark))
        #expect(hint([.outOfFieldOfView, .movingTooFast, .environmentLowLight]) == .feedback(.environmentLowLight))
        #expect(hint([.outOfFieldOfView, .objectTooFar, .movingTooFast]) == .feedback(.movingTooFast))
        #expect(hint([.outOfFieldOfView, .objectTooClose]) == .feedback(.objectTooClose))
        #expect(hint([.objectNotDetected, .objectTooFar]) == .feedback(.objectTooFar))
        #expect(hint([.objectNotDetected, .outOfFieldOfView]) == .feedback(.outOfFieldOfView))
        #expect(hint([.overCapturing, .objectNotDetected]) == .feedback(.objectNotDetected))
        #expect(hint([.overCapturing]) == .feedback(.overCapturing))
    }

    @Test func objectNotFlippableIsNeverALiveHint() {
        #expect(!Guidance.feedbackPriority.contains(.objectNotFlippable))
        #expect(hint([.objectNotFlippable]) == .coverage(.building))
    }

    @Test func everyOtherFeedbackHasAPriority() {
        let ranked = Set(Guidance.feedbackPriority)
        let expected = Set(ObjectCaptureFeedback.allCases).subtracting([.objectNotFlippable])
        #expect(ranked == expected)
        #expect(Guidance.feedbackPriority.count == ranked.count, "No duplicates")
    }

    @Test func problemsShowBeforeCapturingButCoverageDoesNot() {
        #expect(hint([.environmentTooDark], capturing: false) == .feedback(.environmentTooDark))
        #expect(hint([], capturing: false) == nil)
        #expect(hint([], capturing: false, progress: scanTuneCaptureProgress(imageCount: 199, maximum: 200)) == nil)
    }

    // MARK: Coverage and limit

    @Test(arguments: zip(
        [0, 19, 20, 25, 30, 31, 100],
        [ObjectCaptureCoverage.building, .building, .good, .good, .good, .plenty, .plenty]
    ))
    func coverageThresholds(count: Int, expected: ObjectCaptureCoverage) {
        #expect(Guidance.coverage(forImagesThisPass: count) == expected)
        #expect(hint(progress: scanTuneCaptureProgress(imageCount: 100, thisPass: count)) == .coverage(expected))
    }

    @Test func nearTheLimitSuggestsFinishing() {
        #expect(hint(progress: scanTuneCaptureProgress(imageCount: 179, maximum: 200)) == .coverage(.plenty))
        #expect(hint(progress: scanTuneCaptureProgress(imageCount: 180, maximum: 200)) == .nearImageLimit)
        #expect(hint([.movingTooFast], progress: scanTuneCaptureProgress(imageCount: 199, maximum: 200)) == .feedback(.movingTooFast))
        #expect(!Guidance.isNearImageLimit(scanTuneCaptureProgress(imageCount: 10_000)), "Unknown limit")
    }

    @Test func progressSanitisesItsInput() {
        let progress = ObjectCaptureProgress(imageCount: -3, maximumImageCount: 0, imagesThisPass: -1, scanPass: 0, maxScanPasses: 0)
        #expect(progress.imageCount == 0)
        #expect(progress.maximumImageCount == nil)
        #expect(progress.imagesThisPass == 0)
        #expect(progress.scanPass == 1)
        #expect(progress.maxScanPasses == 1)
    }

    // MARK: Texts

    @Test func coverageTextForTheFirstPass() {
        #expect(
            Guidance.coverageText(for: scanTuneCaptureProgress(imageCount: 24))
                == "24 photos, pass 1 of 3. Aim for 20-30 per pass with about 70% overlap between neighbours: move a hand-width between shots."
        )
        #expect(Guidance.coverageText(for: scanTuneCaptureProgress(imageCount: 1)).hasPrefix("1 photo, pass 1 of 3."))
    }

    @Test func coverageTextAddsThePhotosOfLaterPasses() {
        let text = Guidance.coverageText(for: scanTuneCaptureProgress(imageCount: 50, thisPass: 26, pass: 2))
        #expect(text.hasPrefix("50 photos (26 in this pass), pass 2 of 3. Aim for 20-30 per pass"))
    }

    @Test func imageCountTextShowsTheLimitWhenKnown() {
        #expect(Guidance.imageCountText(for: scanTuneCaptureProgress(imageCount: 24)) == "24 photos")
        #expect(Guidance.imageCountText(for: scanTuneCaptureProgress(imageCount: 1)) == "1 photo")
        #expect(Guidance.imageCountText(for: scanTuneCaptureProgress(imageCount: 24, maximum: 200)) == "24 of 200 photos")
    }

    @Test func finishIsAdvisedFromTwentyPhotosButNeverBlocked() {
        #expect(!Guidance.isFinishAdvisable(imageCount: 19))
        #expect(Guidance.isFinishAdvisable(imageCount: 20))
        #expect(Guidance.finishWarning(imageCount: 20) == nil)
        #expect(
            Guidance.finishWarning(imageCount: 12)
                == "Only 12 photos so far. At least 20 usually give a usable model, but you can finish now."
        )
        #expect(Guidance.finishWarning(imageCount: 1)?.hasPrefix("Only 1 photo so far.") == true)
    }

    @Test func everyHintHasAPlainMessage() {
        var hints: [ObjectCaptureHint] = [.trackingLost, .nearImageLimit, .coverage(.building), .coverage(.good), .coverage(.plenty)]
        hints += ObjectCaptureFeedback.allCases.map { ObjectCaptureHint.feedback($0) }
        for hint in hints {
            #expect(!hint.message.isEmpty)
        }
        #expect(ObjectCaptureHint.feedback(.overCapturing).message == ObjectCaptureFeedback.overCapturing.message)
        #expect(ObjectCaptureHint.trackingLost.isWarning)
        #expect(!ObjectCaptureHint.coverage(.good).isWarning)
    }
}

@Suite("CaptureHintHold")
struct ScanTuneCaptureHintHoldTests {
    let start = TestDates.jan1

    func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test func firstValueIsShownAtOnce() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        #expect(hold.propose("A", at: at(0)) == "A")
        #expect(hold.remainingHold(at: at(0)) == nil)
    }

    @Test func newerValueWaitsForTheHoldTime() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        hold.propose("A", at: at(0))

        #expect(hold.propose("B", at: at(0.4)) == "A")
        #expect(hold.latest == "B")
        let remaining = hold.remainingHold(at: at(0.4))
        #expect(remaining.map { abs($0 - 0.6) < 1e-6 } == true)

        #expect(hold.propose("B", at: at(1.0)) == "B")
        #expect(hold.remainingHold(at: at(1.0)) == nil)
    }

    @Test func clearingIsHeldToo() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        hold.propose("A", at: at(0))
        #expect(hold.propose(nil, at: at(0.5)) == "A")
        #expect(hold.propose(nil, at: at(1.5)) == nil)
    }

    @Test func flickerBackToTheShownValueCancelsTheChange() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        hold.propose("A", at: at(0))
        hold.propose("B", at: at(0.2))
        #expect(hold.propose("A", at: at(0.4)) == "A")
        #expect(hold.remainingHold(at: at(0.4)) == nil)
    }

    @Test func clockGoingBackwardsKeepsTheShownValue() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        hold.propose("A", at: at(10))
        #expect(hold.propose("B", at: at(5)) == "A")
        #expect(hold.remainingHold(at: at(5)) == 1)
    }

    @Test func resetShowsTheNextValueAtOnce() {
        var hold = CaptureHintHold<String>(minimumHold: 1)
        hold.propose("A", at: at(0))
        hold.reset()
        #expect(hold.displayed == nil)
        #expect(hold.propose("B", at: at(0.1)) == "B")
    }

    @Test func invalidHoldTimesAreSanitised() {
        #expect(CaptureHintHold<String>(minimumHold: -1).minimumHold == 0)
        #expect(CaptureHintHold<String>(minimumHold: .nan).minimumHold == CaptureGuidanceTiming.hintHoldSeconds)
        #expect(CaptureHintHold<String>().minimumHold == 1)
    }
}

@Suite("CaptureThrottle and CaptureAnnouncementGate")
struct ScanTuneCaptureThrottleTests {
    let start = TestDates.jan1

    func at(_ seconds: TimeInterval) -> Date {
        start.addingTimeInterval(seconds)
    }

    @Test func throttleAllowsOncePerInterval() {
        var throttle = CaptureThrottle(minimumInterval: 2)
        let first = throttle.allows(at: at(0))
        let tooSoon = throttle.allows(at: at(1.9))
        let afterInterval = throttle.allows(at: at(2))
        let againTooSoon = throttle.allows(at: at(3))
        // A clock that went backwards starts over.
        let backwards = throttle.allows(at: at(-5))
        #expect(first)
        #expect(!tooSoon)
        #expect(afterInterval)
        #expect(!againTooSoon)
        #expect(backwards)
    }

    @Test func gateAnnouncesEachNewMessageOnceAndThrottles() {
        var gate = CaptureAnnouncementGate(minimumInterval: 2)
        #expect(gate.announcement(for: "Slow down", at: at(0)) == "Slow down")
        #expect(gate.announcement(for: "Slow down", at: at(5)) == nil, "Same message again")
        #expect(gate.announcement(for: "Move closer", at: at(5.5)) == "Move closer")
        #expect(gate.announcement(for: "More light", at: at(6)) == nil, "Too soon")
        #expect(gate.announcement(for: nil, at: at(9)) == nil)
        #expect(gate.announcement(for: "Move closer", at: at(10)) == "Move closer", "Back after being cleared")
        #expect(gate.announcement(for: "", at: at(20)) == nil)
    }
}

@Suite("Capture value types")
struct ScanTuneCaptureValueTests {
    @Test func roomInstructionsHavePlainMessagesExceptNormal() {
        #expect(RoomCaptureInstruction.normal.message == nil)
        for instruction in RoomCaptureInstruction.allCases where instruction != .normal {
            #expect(instruction.message?.isEmpty == false)
        }
        #expect(RoomCaptureInstruction.moveCloseToWall.message == "Move closer to the wall")
        #expect(RoomCaptureInstruction.turnOnLight.message == "Turn on more lights")
    }

    @Test(arguments: zip(
        ["imageAlignment", "ProcessingStage.meshGeneration", "textureMapping", " optimization", "preProcessing", "pointCloudGeneration"],
        [ReconstructionStage.imageAlignment, .meshGeneration, .textureMapping, .optimization, .preProcessing, .pointCloudGeneration]
    ))
    func reconstructionStageMapsSDKNames(name: String, expected: ReconstructionStage) {
        #expect(ReconstructionStage(sdkName: name) == expected)
    }

    @Test func unknownStageNamesMapToNil() {
        #expect(ReconstructionStage(sdkName: "somethingNew") == nil)
        #expect(ReconstructionStage(sdkName: "") == nil)
    }

    @Test func stageTitlesUsePlainWords() {
        #expect(ReconstructionStage.imageAlignment.title == "Aligning photos")
        #expect(ReconstructionStage.meshGeneration.title == "Building mesh")
        #expect(ReconstructionStage.textureMapping.title == "Texturing")
        for stage in ReconstructionStage.allCases {
            #expect(!stage.title.isEmpty)
        }
    }

    @Test func requestDefaultsToNormalTexture() {
        let request = ReconstructionRequest(
            imagesDirectory: URL(filePath: "/tmp/Images", directoryHint: .isDirectory),
            checkpointDirectory: nil,
            outputModelURL: URL(filePath: "/tmp/model.usdz"),
            detail: .reduced
        )
        #expect(!request.isLowTextureObject)
    }
}
