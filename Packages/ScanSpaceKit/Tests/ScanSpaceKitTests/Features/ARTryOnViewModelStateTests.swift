import Foundation
import Testing
@testable import ScanSpaceKit

/// The life of the AR try-on: permission, floor search, interruptions, heat, the app
/// leaving and closing.
@MainActor
@Suite("AR try-on state")
struct ARTryOnViewModelStateTests {
    private typealias Support = ARTryOnTestSupport

    // MARK: Start

    @Test("without a session the try-on is unsupported and never asks for the camera")
    func missingSessionIsUnsupported() async {
        let authorizer = FakeARTryOnCameraAuthorizer(access: .undetermined, answer: true)
        let model = Support.makeModel(session: nil, authorizer: authorizer)
        #expect(model.phase == .checking)

        await model.start()

        #expect(model.phase == .unsupported)
        #expect(authorizer.requestCount == 0)
        #expect(!model.keepsScreenAwake)
        model.close()
    }

    @Test("a device without world tracking never starts the session")
    func unsupportedDeviceNeverStarts() async {
        let session = FakeARTryOnSession(support: .unsupported)
        let authorizer = FakeARTryOnCameraAuthorizer(access: .undetermined, answer: true)
        let model = Support.makeModel(session: session, authorizer: authorizer)

        await model.start()

        #expect(model.phase == .unsupported)
        #expect(authorizer.requestCount == 0)
        #expect(session.calls.isEmpty)
    }

    @Test("a denied camera shows the denied state and starts nothing", arguments: [CameraAccess.denied, .undetermined])
    func deniedCamera(access: CameraAccess) async {
        let session = FakeARTryOnSession()
        let authorizer = FakeARTryOnCameraAuthorizer(access: access, answer: false)
        let model = Support.makeModel(session: session, authorizer: authorizer)

        await model.start()

        #expect(model.phase == .cameraDenied)
        #expect(authorizer.requestCount == (access == .undetermined ? 1 : 0))
        #expect(session.startedOptions.isEmpty)
        #expect(!model.keepsScreenAwake)
    }

    @Test("events are subscribed before the session starts, with full effects, and only once")
    func startOrder() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(
            session: session, authorizer: FakeARTryOnCameraAuthorizer(access: .undetermined, answer: true)
        )

        await model.start()
        await model.start()

        #expect(Array(session.calls.prefix(2)) == [.events, .start(.full)])
        #expect(session.startedOptions.count == 1)
        #expect(model.phase == .findingFloor)
        #expect(model.keepsScreenAwake)
    }

    @Test("without LiDAR the session starts with reduced effects")
    func startWithoutLiDAR() async {
        let session = FakeARTryOnSession(
            support: ARTryOnSupport(isSupported: true, supportsSceneReconstruction: false)
        )
        let model = Support.makeModel(session: session)

        await model.start()

        #expect(session.startedOptions == [.reduced])
        #expect(!model.canUseOcclusion)
        #expect(!model.isOcclusionOn)
    }

    @Test("a start that throws fails with the message and stops the session")
    func startFailure() async {
        let session = FakeARTryOnSession()
        session.startError = .notSupported
        let model = Support.makeModel(session: session)

        await model.start()

        #expect(model.phase == .failed(ARTryOnSupport.unsupportedMessage))
        #expect(session.stopCount == 1)
        #expect(!model.keepsScreenAwake)
    }

    @Test("the floor found makes the try-on ready")
    func floorFound() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()
        #expect(model.phase == .findingFloor)

        session.send(.floorDetected)

        let isReady = await PerfVMSupport.waitUntil { model.phase == .ready }
        #expect(isReady)
    }

    // MARK: Tracking

    @Test("limited tracking shows its advice and normal tracking clears it")
    func trackingAdvice() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        let isReady = await Support.becomeReady(model, session)
        #expect(isReady)
        #expect(model.coachingText == nil)

        session.send(.trackingChanged(.limited(.excessiveMotion)))
        let isLimited = await PerfVMSupport.waitUntil { model.tracking == .limited(.excessiveMotion) }
        #expect(isLimited)
        #expect(model.coachingText == ARTrackingQuality.limited(.excessiveMotion).coachingText)

        session.send(.trackingChanged(.normal))
        let isNormal = await PerfVMSupport.waitUntil { model.tracking == .normal }
        #expect(isNormal)
        #expect(model.coachingText == nil)
    }

    @Test("an interruption blocks touches and returns to ready while the room is found again")
    func interruption() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)
        model.beginAlignment()
        #expect(session.interaction == .markFloor)

        session.send(.interrupted)
        let isInterrupted = await PerfVMSupport.waitUntil { model.phase == .interrupted }
        #expect(isInterrupted)
        #expect(session.interaction == .none)
        #expect(model.coachingText == ARTryOnTexts.interrupted)

        session.send(.interruptionEnded)
        session.send(.trackingChanged(.limited(.relocalizing)))
        let isBack = await PerfVMSupport.waitUntil { model.tracking == .limited(.relocalizing) }
        #expect(isBack)
        #expect(model.phase == .ready)
        #expect(session.interaction == .markFloor)
        #expect(model.coachingText == ARTrackingQuality.limited(.relocalizing).coachingText)
    }

    @Test("an interruption before the floor was found returns to the search")
    func interruptionWhileSearching() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()

        session.send(.interrupted)
        session.send(.interruptionEnded)
        session.send(.trackingChanged(.normal))

        let isHandled = await PerfVMSupport.waitUntil { model.tracking == .normal }
        #expect(isHandled)
        #expect(model.phase == .findingFloor)
    }

    @Test("a failed session is stopped once, also when the screen closes later")
    func failure() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)

        session.send(.failed("The camera stopped."))

        let isFailed = await PerfVMSupport.waitUntil { model.phase == .failed("The camera stopped.") }
        #expect(isFailed)
        #expect(session.stopCount == 1)
        #expect(!model.keepsScreenAwake)

        model.sceneBecameInactive()
        model.sceneBecameActive()
        model.close()
        #expect(session.pauseCount == 0)
        #expect(session.resumeCount == 0)
        #expect(session.stopCount == 1)
    }

    // MARK: Heat and occlusion

    @Test("serious heat reduces the effects and nominal brings them back")
    func thermalPressure() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()
        #expect(model.thermalNote == nil)

        // A step that changes nothing is not sent to the session.
        session.send(.thermalChanged(.fair))
        session.send(.thermalChanged(.serious))
        let isReduced = await PerfVMSupport.waitUntil { model.thermal == .serious }
        #expect(isReduced)
        #expect(session.updatedOptions == [.reduced])
        #expect(model.thermalNote == ARTryOnTexts.thermalNote)
        #expect(!model.isOcclusionOn)
        #expect(model.occlusionUnavailableReason == ARTryOnTexts.occlusionOffHeat)

        session.send(.thermalChanged(.nominal))
        let isBack = await PerfVMSupport.waitUntil { model.thermal == .nominal }
        #expect(isBack)
        #expect(session.updatedOptions == [.reduced, .full])
        #expect(model.isOcclusionOn)
        #expect(model.thermalNote == nil)
        #expect(model.occlusionUnavailableReason == nil)
    }

    @Test("the occlusion switch goes off and on")
    func occlusionSwitch() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()

        model.setOcclusion(false)
        #expect(!model.isOcclusionOn)
        model.setOcclusion(true)
        #expect(model.isOcclusionOn)
        #expect(session.updatedOptions == [.reduced, .full])
    }

    @Test("the occlusion switch cannot be turned on without LiDAR")
    func occlusionNeedsLiDAR() async {
        let session = FakeARTryOnSession(
            support: ARTryOnSupport(isSupported: true, supportsSceneReconstruction: false)
        )
        let model = Support.makeModel(session: session)
        await model.start()

        model.setOcclusion(false)
        model.setOcclusion(true)

        #expect(!model.wantsOcclusion)
        #expect(session.updatedOptions.isEmpty)
        #expect(model.occlusionUnavailableReason == ARTryOnTexts.occlusionNeedsLiDAR)
    }

    // MARK: Leaving

    @Test("leaving the app pauses once and coming back resumes once")
    func backgroundAndBack() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        model.sceneBecameInactive()
        #expect(session.pauseCount == 0)
        await model.start()

        model.sceneBecameActive()
        #expect(session.resumeCount == 0)
        // `.inactive` is followed by `.background`.
        model.sceneBecameInactive()
        model.sceneBecameInactive()
        #expect(session.pauseCount == 1)
        model.sceneBecameActive()
        #expect(session.resumeCount == 1)
    }

    @Test("options changed while paused are sent after resuming")
    func optionsChangedWhilePaused() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()

        model.sceneBecameInactive()
        model.setOcclusion(false)
        #expect(session.updatedOptions.isEmpty)
        model.sceneBecameActive()

        #expect(Array(session.calls.suffix(2)) == [.resume, .update(.reduced)])
    }

    @Test("closing stops the session exactly once and lets the screen sleep")
    func closing() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)
        #expect(model.keepsScreenAwake)

        model.close()
        model.close()

        #expect(session.stopCount == 1)
        #expect(!model.keepsScreenAwake)
    }

    @Test("closing before the start is safe and a later start does nothing")
    func closingBeforeStart() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)

        model.close()
        await model.start()

        #expect(session.stopCount == 1)
        #expect(session.startedOptions.isEmpty)
        #expect(!model.keepsScreenAwake)
    }

    @Test("closing while the camera question is open starts nothing")
    func closingDuringPermission() async {
        let session = FakeARTryOnSession()
        let authorizer = FakeARTryOnCameraAuthorizer(access: .undetermined, answer: true)
        let model = Support.makeModel(session: session, authorizer: authorizer)
        authorizer.onRequest = { model.close() }

        await model.start()
        authorizer.onRequest = nil

        #expect(session.startedOptions.isEmpty)
        #expect(session.stopCount == 1)
    }

    // MARK: Photo

    @Test("a photo is held in memory until it is discarded")
    func photo() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)

        await model.takePhoto()

        #expect(model.pendingPhoto == Data([0xFF, 0xD8]))
        #expect(!model.isTakingPhoto)
        #expect(session.calls.last == .capturePhoto)

        model.discardPhoto()
        #expect(model.pendingPhoto == nil)
    }

    @Test("a photo that fails shows why and holds nothing")
    func photoFailure() async {
        let session = FakeARTryOnSession()
        session.photoResult = .failure(.photoFailed)
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)

        await model.takePhoto()

        #expect(model.pendingPhoto == nil)
        #expect(model.notice?.text == ARTryOnError.photoFailed.errorDescription)
        #expect(model.canTakePhoto)
    }

    @Test("no photo before the floor is found")
    func photoNeedsReady() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        await model.start()

        await model.takePhoto()

        #expect(!session.calls.contains(.capturePhoto))
    }

    @Test("a photo that arrives after closing is dropped")
    func photoAfterClosing() async {
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session)
        _ = await Support.becomeReady(model, session)
        session.holdPhoto()

        let task = Task { await model.takePhoto() }
        let isTaking = await PerfVMSupport.waitUntil { session.calls.contains(.capturePhoto) }
        #expect(isTaking)
        model.close()
        session.releasePhoto()
        await task.value

        #expect(model.pendingPhoto == nil)
        #expect(session.calls.last == .stop)
    }

    // MARK: Announcements

    @Test("each state is announced once, the floor first")
    func announcements() async {
        var time = Date(timeIntervalSince1970: 0)
        let session = FakeARTryOnSession()
        let model = Support.makeModel(session: session, solids: [], now: { time })
        await model.start()
        let search = model.nextAnnouncement(unit: .cm)
        #expect(search == ARTrackingQuality.limited(.initializing).coachingText)

        session.send(.trackingChanged(.normal))
        session.send(.floorDetected)
        _ = await PerfVMSupport.waitUntil { model.phase == .ready }
        let ready = model.nextAnnouncement(unit: .cm)
        #expect(ready == "\(ARTryOnTexts.floorFound) \(ARTryOnTexts.chooseItem)")
        let repeated = model.nextAnnouncement(unit: .cm)
        #expect(repeated == nil)

        // Advice that comes and goes does not repeat the step.
        time = time.addingTimeInterval(10)
        session.send(.trackingChanged(.limited(.excessiveMotion)))
        _ = await PerfVMSupport.waitUntil { model.coachingText != nil }
        let advice = model.nextAnnouncement(unit: .cm)
        #expect(advice == ARTrackingQuality.limited(.excessiveMotion).coachingText)
        session.send(.trackingChanged(.normal))
        _ = await PerfVMSupport.waitUntil { model.coachingText == nil }
        let cleared = model.nextAnnouncement(unit: .cm)
        #expect(cleared == nil)
    }
}
