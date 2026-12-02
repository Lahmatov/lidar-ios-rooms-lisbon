// RoomPlan only works on a device with LiDAR, and the Simulator SDK cannot run it, so
// the whole file only compiles for a real device. `RoomCaptureScreen` shows an
// "unsupported" message in the Simulator instead.
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import Foundation
import RoomPlan
import UIKit
import ScanSpaceKit

/// `RoomCaptureControlling` backed by RoomPlan's `RoomCaptureView`.
///
/// One `RoomCaptureView` (and so one `ARSession`) is used for the whole flow, so every
/// room is scanned in the same world coordinate system and `StructureBuilder` can merge
/// them (Apple's "Merging multiple scans into a single structure", iOS 17+):
/// - a room starts with `captureSession.run(configuration:)`;
/// - it ends with `captureSession.stop(pauseARSession: false)`, which keeps world
///   tracking alive for the next room; the view then processes the room and reports it
///   through `RoomCaptureViewDelegate`;
/// - `cancel()` and a successful export stop the session completely.
///
/// Live guidance comes from `RoomCaptureSessionDelegate` (set on `captureView.captureSession`
/// next to the view delegate, as in Apple's sample): instructions, throttled counts of
/// what was found so far, and session errors the view delegate does not report. The
/// ARSession's own delegate (owned by RoomPlan) is never replaced.
///
/// Owned by `RoomCaptureScreen` only.
@MainActor
final class LiveRoomCaptureController: RoomCaptureControlling {
    /// The view shown by `RoomCaptureViewContainer`. Created on first use, so a
    /// controller that SwiftUI builds and throws away (a re-created view struct) never
    /// allocates a capture session.
    var captureView: RoomCaptureView {
        if let existingCaptureView { return existingCaptureView }
        let view = RoomCaptureView(frame: .zero)
        // Both delegates are weak; the lazy proxies keep themselves alive here.
        view.delegate = delegateProxy
        // NOTE: Verify on a device that setting the session delegate does not stop
        // RoomCaptureView's own coaching overlay (Apple's sample sets both delegates).
        view.captureSession.delegate = sessionDelegateProxy
        existingCaptureView = view
        return view
    }

    var capturedRoomCount: Int { rooms.count }

    /// Live counts are sent at most this often (about two per second).
    static let liveSummaryInterval: Duration = .milliseconds(500)
    /// How long a session error waits for the view delegate to report the same room
    /// before it is reported here.
    // NOTE: Tune on a device; the view delegate usually follows the session within a moment.
    static let sessionErrorGrace: Duration = .seconds(2)

    private var existingCaptureView: RoomCaptureView?
    private var rooms: [CapturedRoom] = []
    private var continuation: AsyncStream<RoomCaptureEvent>.Continuation?
    /// `true` from the first `run` until the session is fully stopped.
    private var isSessionRunning = false
    /// Set by `cancel()`: results that arrive while the view is still processing are dropped.
    private var isCancelled = false
    /// `true` once the room started by the last `run` reported `.roomCaptured` or
    /// `.roomFailed`. Each room reports once: a second delegate callback for the same room
    /// (e.g. `didPresent` after `shouldPresent` already reported its error, or the
    /// session delegate's error after the view's) is dropped, so `rooms` and the events
    /// the view model saw cannot drift apart.
    // NOTE: Verify on a device whether RoomPlan ever calls both callbacks with an error.
    private var hasReportedCurrentRoom = false
    /// `finishRoom()` was called for the current room (it is being processed).
    private var isFinishingRoom = false
    /// RoomPlan's session ended for the current room (`didEndWith`), by `finishRoom()` or
    /// on its own.
    private var hasSessionEndedForRoom = false
    /// `.interrupted` was sent and `resumeRoom()` has not been called yet.
    private var isInterrupted = false
    /// Incremented by every `run`, so delayed work for an older room does nothing.
    private var roomRun = 0

    private var lastInstruction: RoomCaptureInstruction = .normal
    private var lastLiveSummary: RoomCaptureSummary?
    private var pendingLiveSummary: RoomCaptureSummary?
    private var liveSummaryTask: Task<Void, Never>?

    private lazy var delegateProxy = RoomCaptureDelegateProxy(
        onPresented: { [weak self] room in self?.roomPresented(room.value) },
        onFailed: { [weak self] message in self?.roomFailed(message) }
    )

    private lazy var sessionDelegateProxy = RoomCaptureSessionDelegateProxy(
        onInstruction: { [weak self] instruction in self?.instructionChanged(instruction) },
        onRoomUpdated: { [weak self] summary in self?.liveRoomUpdated(summary) },
        onEnded: { [weak self] errorMessage in self?.sessionEnded(errorMessage: errorMessage) }
    )

    // MARK: RoomCaptureControlling

    func events() -> AsyncStream<RoomCaptureEvent> {
        // A second call replaces the first consumer.
        continuation?.finish()
        let (stream, continuation) = AsyncStream.makeStream(of: RoomCaptureEvent.self)
        self.continuation = continuation
        return stream
    }

    func startRoom() throws {
        guard RoomCaptureSession.isSupported else {
            throw RoomCaptureError.notSupported
        }
        isCancelled = false
        runRoom()
    }

    func finishRoom() {
        guard isSessionRunning else { return }
        isFinishingRoom = true
        isInterrupted = false
        // NOTE: iOS 17 API for multi-room scans: stops this room, keeps world tracking.
        captureView.captureSession.stop(pauseARSession: false)
    }

    func resumeRoom() throws {
        guard RoomCaptureSession.isSupported else {
            throw RoomCaptureError.notSupported
        }
        isInterrupted = false
        if isSessionRunning, !hasReportedCurrentRoom, !hasSessionEndedForRoom {
            // RoomPlan is still scanning this room: the camera comes back with the app and
            // ARKit relocalises against the world map it kept.
            continuation?.yield(.resumed)
            return
        }
        // RoomPlan ended the room meanwhile: scan it again in the same AR session (the
        // previous room ended with `stop(pauseARSession: false)` semantics or on its own,
        // so world tracking and the coordinates of earlier rooms are kept).
        isCancelled = false
        runRoom()
        continuation?.yield(.resumed)
    }

    /// Called by `RoomCaptureScreen` when the scene went to the background. The system
    /// pauses the camera; the room in progress is reported as interrupted so the user is
    /// told how to continue. Nothing happens outside an active scan.
    func appDidEnterBackground() {
        guard isScanningCurrentRoom, !isInterrupted else { return }
        isInterrupted = true
        continuation?.yield(.interrupted(reason: .appInBackground))
    }

    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO {
        guard !rooms.isEmpty else { throw RoomCaptureError.noRooms }
        // A room still in progress (e.g. finishing from a pause) is not part of this
        // export; a result RoomPlan delivers for it later must not join `rooms`.
        hasReportedCurrentRoom = true
        isInterrupted = false
        do {
            let structure = try await Self.mergeRooms(RoomPlanSendableBox(value: rooms))
            try Task.checkCancellation()
            // File writes, JSON encoding and the DTO conversion all run off the main actor.
            let dto = try await BlockingWork.run {
                try LiveRoomCaptureController.writeFiles(of: structure, toScanFolder: folder)
                return RoomPlanDTOConverter.structureDTO(from: structure.value.rooms)
            }
            if Task.isCancelled {
                // Leave nothing behind when the caller gave up during the write.
                Self.removeFiles(inScanFolder: folder)
                throw CancellationError()
            }
            // Everything is on disk; the camera is no longer needed. The rooms stay, so a
            // later step that fails (e.g. saving the floor plan) can export again.
            stopSession()
            return dto
        } catch let error as CancellationError {
            throw error
        } catch let error as RoomCaptureError {
            throw error
        } catch {
            throw RoomCaptureError.failed(Self.message(for: error))
        }
    }

    func cancel() {
        isCancelled = true
        isInterrupted = false
        rooms = []
        stopSession()
        resetLiveState()
        continuation?.finish()
        continuation = nil
    }

    // MARK: View delegate callbacks

    private func roomPresented(_ room: CapturedRoom) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        hasReportedCurrentRoom = true
        rooms.append(room)
        resetLiveState()
        continuation?.yield(.roomCaptured(RoomPlanDTOConverter.summary(of: room)))
    }

    private func roomFailed(_ message: String) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        hasReportedCurrentRoom = true
        resetLiveState()
        continuation?.yield(.roomFailed(message))
    }

    // MARK: Session delegate callbacks

    /// `true` while the room started by the last `run` is being scanned.
    private var isScanningCurrentRoom: Bool {
        isSessionRunning && !isCancelled && !hasReportedCurrentRoom && !isFinishingRoom && !hasSessionEndedForRoom
    }

    private func instructionChanged(_ instruction: RoomCaptureInstruction) {
        guard isScanningCurrentRoom, instruction != lastInstruction else { return }
        lastInstruction = instruction
        continuation?.yield(.instructionChanged(instruction))
    }

    /// Trailing-edge throttle: at most one update per `liveSummaryInterval`, and the
    /// latest counts are never lost.
    private func liveRoomUpdated(_ summary: RoomCaptureSummary) {
        guard isScanningCurrentRoom else { return }
        pendingLiveSummary = summary
        guard liveSummaryTask == nil else { return }
        liveSummaryTask = Task { [weak self] in
            try? await Task.sleep(for: LiveRoomCaptureController.liveSummaryInterval)
            guard !Task.isCancelled else { return }
            self?.flushLiveSummary()
        }
    }

    private func flushLiveSummary() {
        liveSummaryTask = nil
        guard let summary = pendingLiveSummary else { return }
        pendingLiveSummary = nil
        guard isScanningCurrentRoom, summary != lastLiveSummary else { return }
        lastLiveSummary = summary
        continuation?.yield(.liveSummaryChanged(summary))
    }

    /// The session ended for the current room. Errors are normally reported by the view
    /// delegate (`shouldPresent` / `didPresent`); only when it stays silent for
    /// `sessionErrorGrace` is the error reported here, through the same one-report guard.
    private func sessionEnded(errorMessage: String?) {
        guard isSessionRunning, !isCancelled else { return }
        hasSessionEndedForRoom = true
        guard let errorMessage else { return }
        let run = roomRun
        Task { [weak self] in
            try? await Task.sleep(for: LiveRoomCaptureController.sessionErrorGrace)
            guard let self, self.roomRun == run else { return }
            self.roomFailed(errorMessage)
        }
    }

    // MARK: Private

    /// Starts (or continues) the AR session for one more room.
    private func runRoom() {
        roomRun += 1
        hasReportedCurrentRoom = false
        isFinishingRoom = false
        hasSessionEndedForRoom = false
        isInterrupted = false
        resetLiveState()
        // The first call starts the AR session; later calls continue it, because the
        // previous room ended with `stop(pauseARSession: false)`.
        captureView.captureSession.run(configuration: Self.makeConfiguration())
        isSessionRunning = true
    }

    private static func makeConfiguration() -> RoomCaptureSession.Configuration {
        var configuration = RoomCaptureSession.Configuration()
        // RoomCaptureView's built-in coaching (explicit, so a changed default is noticed).
        configuration.isCoachingEnabled = true
        return configuration
    }

    private func resetLiveState() {
        liveSummaryTask?.cancel()
        liveSummaryTask = nil
        pendingLiveSummary = nil
        lastLiveSummary = nil
        lastInstruction = .normal
    }

    private func stopSession() {
        guard isSessionRunning, let existingCaptureView else { return }
        existingCaptureView.captureSession.stop()
        isSessionRunning = false
    }

    /// Runs off the main actor; the box carries RoomPlan's value types across.
    nonisolated private static func mergeRooms(
        _ rooms: RoomPlanSendableBox<[CapturedRoom]>
    ) async throws -> RoomPlanSendableBox<CapturedStructure> {
        let builder = StructureBuilder(options: [.beautifyObjects])
        let structure = try await builder.capturedStructure(from: rooms.value)
        return RoomPlanSendableBox(value: structure)
    }

    /// Writes `room.usdz` (via `room.partial.usdz`) and `room.json`. Blocking; call
    /// through `BlockingWork.run`. On any error all three files are removed.
    ///
    /// NOTE: The USDZ export and the JSON encoding stay sequential. Running them at the
    /// same time would read one `CapturedStructure` from two threads, and RoomPlan does
    /// not document that as safe; the JSON step is short next to the export.
    nonisolated private static func writeFiles(
        of structure: RoomPlanSendableBox<CapturedStructure>,
        toScanFolder folder: URL
    ) throws {
        let modelURL = RoomScanLayout.modelURL(in: folder)
        let partialURL = ModelInstaller.partialURL(for: modelURL)
        do {
            // NOTE: `CapturedStructure.export(to:metadataURL:modelProvider:exportOptions:)`
            // (iOS 17+); the other parameters keep their defaults.
            try structure.value.export(to: partialURL, exportOptions: .parametric)
            try ModelInstaller.install(partial: partialURL, to: modelURL)
            // NOTE: `CapturedStructure` is Codable (iOS 17+).
            let data = try JSONEncoder().encode(structure.value)
            try data.write(to: RoomScanLayout.capturedDataURL(in: folder), options: .atomic)
        } catch {
            removeFiles(inScanFolder: folder)
            throw RoomCaptureError.failed(message(for: error))
        }
    }

    nonisolated private static func removeFiles(inScanFolder folder: URL) {
        let modelURL = RoomScanLayout.modelURL(in: folder)
        ModelInstaller.removeIfPresent(ModelInstaller.partialURL(for: modelURL))
        ModelInstaller.removeIfPresent(modelURL)
        ModelInstaller.removeIfPresent(RoomScanLayout.capturedDataURL(in: folder))
    }

    nonisolated private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// Carries RoomPlan values (`CapturedRoom`, `CapturedStructure`) across isolation
/// boundaries.
///
/// NOTE: `@unchecked` because the SDK may not mark these types `Sendable`. They are
/// immutable value types here: each box is created once, never mutated, and only read.
struct RoomPlanSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

/// `RoomCaptureViewDelegate` for `LiveRoomCaptureController`.
///
/// A separate object because the protocol inherits from `NSCoding` (the view archives
/// its delegate), which a main-actor controller cannot satisfy cleanly. Every callback
/// hops to the main actor before it reaches the controller. All members are explicitly
/// `nonisolated`, so the conformance compiles whether or not the SDK annotates the
/// protocol with `@MainActor`.
final class RoomCaptureDelegateProxy: NSObject, RoomCaptureViewDelegate {
    typealias PresentedHandler = @MainActor @Sendable (RoomPlanSendableBox<CapturedRoom>) -> Void
    typealias FailureHandler = @MainActor @Sendable (String) -> Void

    private let onPresented: PresentedHandler
    private let onFailed: FailureHandler

    init(onPresented: @escaping PresentedHandler, onFailed: @escaping FailureHandler) {
        self.onPresented = onPresented
        self.onFailed = onFailed
        super.init()
    }

    /// The proxy is never archived or restored.
    nonisolated required init?(coder: NSCoder) {
        return nil
    }

    nonisolated func encode(with coder: NSCoder) {}

    /// Called when the user stopped a room. Returning `true` lets the view process the
    /// raw data and show the result; on an error the room is reported as failed and
    /// `false` skips processing, so `didPresent` should not follow for this room.
    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool {
        guard let error else { return true }
        report(failure: error)
        return false
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
        if let error {
            report(failure: error)
            return
        }
        let room = RoomPlanSendableBox(value: processedResult)
        let onPresented = self.onPresented
        Task { @MainActor in onPresented(room) }
    }

    nonisolated private func report(failure error: any Error) {
        let message = error.localizedDescription
        let onFailed = self.onFailed
        Task { @MainActor in onFailed(message) }
    }
}

/// `RoomCaptureSessionDelegate` for `LiveRoomCaptureController`: live instructions,
/// counts of what was found so far, and the end of a room. Same pattern as
/// `RoomCaptureDelegateProxy`: an `NSObject` with `nonisolated` members that converts
/// RoomPlan values to Sendable ScanSpaceKit values and hops to the main actor.
final class RoomCaptureSessionDelegateProxy: NSObject, RoomCaptureSessionDelegate {
    typealias InstructionHandler = @MainActor @Sendable (RoomCaptureInstruction) -> Void
    typealias RoomUpdateHandler = @MainActor @Sendable (RoomCaptureSummary) -> Void
    typealias EndHandler = @MainActor @Sendable (String?) -> Void

    private let onInstruction: InstructionHandler
    private let onRoomUpdated: RoomUpdateHandler
    private let onEnded: EndHandler

    init(
        onInstruction: @escaping InstructionHandler,
        onRoomUpdated: @escaping RoomUpdateHandler,
        onEnded: @escaping EndHandler
    ) {
        self.onInstruction = onInstruction
        self.onRoomUpdated = onRoomUpdated
        self.onEnded = onEnded
        super.init()
    }

    /// The proxy is never archived or restored (kept for parity with the view delegate
    /// proxy, in case the SDK requires `NSCoding` here too).
    nonisolated required init?(coder: NSCoder) {
        return nil
    }

    nonisolated func encode(with coder: NSCoder) {}

    nonisolated func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let mapped = Self.map(instruction)
        let onInstruction = self.onInstruction
        Task { @MainActor in onInstruction(mapped) }
    }

    /// Called often while scanning; the controller throttles. Counting is cheap, so it
    /// happens here and only the Sendable summary crosses to the main actor.
    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let summary = RoomPlanDTOConverter.summary(of: room)
        let onRoomUpdated = self.onRoomUpdated
        Task { @MainActor in onRoomUpdated(summary) }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) {
        let message = error?.localizedDescription
        let onEnded = self.onEnded
        Task { @MainActor in onEnded(message) }
    }

    nonisolated private static func map(_ instruction: RoomCaptureSession.Instruction) -> RoomCaptureInstruction {
        switch instruction {
        case .normal: .normal
        case .moveCloseToWall: .moveCloseToWall
        case .moveAwayFromWall: .moveAwayFromWall
        case .slowDown: .slowDown
        case .turnOnLight: .turnOnLight
        case .lowTexture: .lowTexture
        @unknown default: .normal
        }
    }
}
#endif
