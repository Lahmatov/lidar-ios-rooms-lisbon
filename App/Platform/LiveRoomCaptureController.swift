// RoomPlan only works on a device with LiDAR, and the Simulator SDK cannot run it, so
// the whole file only compiles for a real device. `RoomCaptureScreen` shows an
// "unsupported" message in the Simulator instead.
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import ARKit
import Foundation
import RoomPlan
import UIKit
import os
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
/// - `cancel()` and the start of an export stop the session completely.
///
/// Live guidance comes from `RoomCaptureSessionDelegate` (set on `captureView.captureSession`
/// next to the view delegate, as in Apple's sample): instructions, throttled counts of
/// what was found so far, and the raw data of a room the view does not report. The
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
    /// How long an ended session waits for the view to take over the room before the room
    /// is built here.
    // NOTE: Tune on a device; the view delegate usually follows the session within a moment.
    static let sessionEndGrace: Duration = .seconds(2)
    /// How long the view may process a room before the room is built here instead.
    // NOTE: Tune on a device with a large room; processing normally takes a few seconds.
    static let processingTimeout: Duration = .seconds(60)

    nonisolated private static let log = Logger(subsystem: "ScanSpace", category: "RoomCapture")

    private var existingCaptureView: RoomCaptureView?
    private var rooms: [CapturedRoom] = []
    private var continuation: AsyncStream<RoomCaptureEvent>.Continuation?
    /// `true` from the first `run` until the session is fully stopped.
    private var isSessionRunning = false
    /// Set by `cancel()`: results that arrive while the view is still processing are dropped.
    private var isCancelled = false
    /// `true` once the room started by the last `run` reported `.roomCaptured` or
    /// `.roomFailed`. Each room reports once: a second delegate callback for the same room
    /// (e.g. `didPresent` after the room was built from the session's data) is dropped, so
    /// `rooms` and the events the view model saw cannot drift apart.
    private var hasReportedCurrentRoom = false
    /// `finishRoom()` was called for the current room (it is being processed).
    private var isFinishingRoom = false
    /// RoomPlan's session ended for the current room (`didEndWith`), by `finishRoom()` or
    /// on its own.
    private var hasSessionEndedForRoom = false
    /// What RoomPlan's session delivered for the current room when it ended.
    private var endedRoomData: RoomPlanSendableBox<CapturedRoomData>?
    /// The first error reported for the current room, by the session or the view.
    private var roomErrorMessage: String?
    /// The view took the room (`shouldPresent`) and will report it through `didPresent`.
    private var isViewProcessingRoom = false
    /// `.interrupted` was sent and `resumeRoom()` has not been called yet.
    private var isInterrupted = false
    /// Incremented by every `run`, so delayed work for an older room does nothing.
    private var roomRun = 0

    private var lastInstruction: RoomCaptureInstruction = .normal
    private var lastLiveSummary: RoomCaptureSummary?
    private var pendingLiveSummary: RoomCaptureSummary?
    private var liveSummaryTask: Task<Void, Never>?

    private lazy var delegateProxy = RoomCaptureDelegateProxy(
        onProcessing: { [weak self] errorMessage in self?.viewStartedProcessing(errorMessage: errorMessage) },
        onPresented: { [weak self] room, errorMessage in
            self?.roomPresented(room.value, errorMessage: errorMessage)
        }
    )

    private lazy var sessionDelegateProxy = RoomCaptureSessionDelegateProxy(
        onInstruction: { [weak self] instruction in self?.instructionChanged(instruction) },
        onRoomUpdated: { [weak self] summary in self?.liveRoomUpdated(summary) },
        onEnded: { [weak self] data, errorMessage in self?.sessionEnded(with: data, errorMessage: errorMessage) }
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
        buildRoomUnlessReported(after: Self.processingTimeout, evenIfViewIsProcessing: true)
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

    func discardLastRoom() {
        guard !rooms.isEmpty else { return }
        rooms.removeLast()
    }

    func capturedStructure() -> CapturedStructureDTO {
        RoomPlanDTOConverter.structureDTO(from: rooms)
    }

    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO {
        guard !rooms.isEmpty else { throw RoomCaptureError.noRooms }
        // A room still in progress (e.g. finishing from a pause) is not part of this
        // export; a result RoomPlan delivers for it later must not join `rooms`.
        hasReportedCurrentRoom = true
        isInterrupted = false
        // No more rooms follow. Without this the camera, LiDAR and world tracking would run
        // next to the merge, which needs the memory. The rooms stay, so a failed export or
        // a later step that fails (e.g. saving the floor plan) can export again.
        stopSession()
        do {
            let content = await Self.exportContent(of: RoomPlanSendableBox(value: rooms))
            try Task.checkCancellation()
            // File writes, JSON encoding and the DTO conversion all run off the main actor.
            let dto = try await BlockingWork.run {
                try LiveRoomCaptureController.writeFiles(of: content, toScanFolder: folder)
                return RoomPlanDTOConverter.structureDTO(from: content.rooms)
            }
            if Task.isCancelled {
                // Leave nothing behind when the caller gave up during the write.
                Self.removeFiles(inScanFolder: folder, roomCount: rooms.count)
                throw CancellationError()
            }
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

    /// The view accepted the room, with or without an error, and processes it now.
    private func viewStartedProcessing(errorMessage: String?) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        isViewProcessingRoom = true
        roomErrorMessage = roomErrorMessage ?? errorMessage
        buildRoomUnlessReported(after: Self.processingTimeout, evenIfViewIsProcessing: true)
    }

    private func roomPresented(_ room: CapturedRoom, errorMessage: String?) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        hasReportedCurrentRoom = true
        let event = RoomCaptureEvent.roomEnded(
            with: RoomPlanDTOConverter.summary(of: room),
            errorMessage: roomErrorMessage ?? errorMessage
        )
        if case .roomCaptured = event {
            rooms.append(room)
        }
        resetLiveState()
        continuation?.yield(event)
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

    /// The session ended for the current room, after `finishRoom()` or on its own (with or
    /// without an error). The view normally takes the room and reports it; only when it
    /// stays silent for `sessionEndGrace` is the room built here.
    private func sessionEnded(with data: RoomPlanSendableBox<CapturedRoomData>, errorMessage: String?) {
        guard isSessionRunning, !isCancelled, !hasReportedCurrentRoom else { return }
        hasSessionEndedForRoom = true
        endedRoomData = data
        roomErrorMessage = roomErrorMessage ?? errorMessage
        buildRoomUnlessReported(after: Self.sessionEndGrace, evenIfViewIsProcessing: false)
    }

    /// Makes sure that every room ends in one report, so the UI never waits forever and
    /// what was scanned is not lost.
    private func buildRoomUnlessReported(after delay: Duration, evenIfViewIsProcessing: Bool) {
        let run = roomRun
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.roomRun == run, !self.isCancelled, !self.hasReportedCurrentRoom,
                  evenIfViewIsProcessing || !self.isViewProcessingRoom
            else { return }
            await self.buildRoomFromSessionData(run: run)
        }
    }

    private func buildRoomFromSessionData(run: Int) async {
        guard let endedRoomData else {
            roomFailed(roomErrorMessage ?? "RoomPlan returned no result for this room.")
            return
        }
        do {
            let room = try await Self.buildRoom(from: endedRoomData)
            guard roomRun == run else { return }
            roomPresented(room.value, errorMessage: nil)
        } catch {
            guard roomRun == run else { return }
            roomFailed(roomErrorMessage ?? Self.message(for: error))
        }
    }

    // MARK: Private

    /// Starts (or continues) the AR session for one more room.
    private func runRoom() {
        roomRun += 1
        hasReportedCurrentRoom = false
        isFinishingRoom = false
        hasSessionEndedForRoom = false
        endedRoomData = nil
        roomErrorMessage = nil
        isViewProcessingRoom = false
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
        // Rooms end with `stop(pauseARSession: false)`, after which `stop()` may be a no-op
        // that leaves the camera on, so the AR session is paused explicitly.
        existingCaptureView.captureSession.arSession.pause()
        isSessionRunning = false
    }

    /// The same processing `RoomCaptureView` does. Runs off the main actor.
    nonisolated private static func buildRoom(
        from data: RoomPlanSendableBox<CapturedRoomData>
    ) async throws -> RoomPlanSendableBox<CapturedRoom> {
        let builder = RoomBuilder(options: [.beautifyObjects])
        let room = try await builder.capturedRoom(from: data.value)
        return RoomPlanSendableBox(value: room)
    }

    /// Merges several rooms. A single room needs no merge, and rooms RoomPlan refuses to
    /// merge (e.g. they overlap after tracking drifted) are exported as they are: the same
    /// input would fail again, and the scan must not be lost. Runs off the main actor.
    nonisolated private static func exportContent(of rooms: RoomPlanSendableBox<[CapturedRoom]>) async -> RoomExportContent {
        guard rooms.value.count > 1 else { return .rooms(rooms.value) }
        do {
            let builder = StructureBuilder(options: [.beautifyObjects])
            return .structure(try await builder.capturedStructure(from: rooms.value))
        } catch {
            log.error("Couldn't merge \(rooms.value.count) rooms: \(error.localizedDescription, privacy: .public)")
            return .rooms(rooms.value)
        }
    }

    /// Writes the model(s) (via `.partial.usdz` files) and `room.json`. Blocking; call
    /// through `BlockingWork.run`. On any error all of them are removed.
    ///
    /// NOTE: The USDZ export and the JSON encoding stay sequential. Running them at the
    /// same time would read one `CapturedStructure` from two threads, and RoomPlan does
    /// not document that as safe; the JSON step is short next to the export.
    nonisolated private static func writeFiles(
        of content: RoomExportContent,
        toScanFolder folder: URL
    ) throws {
        do {
            let data: Data
            switch content {
            case .structure(let structure):
                // NOTE: `CapturedStructure.export(to:metadataURL:modelProvider:exportOptions:)`
                // (iOS 17+); the other parameters keep their defaults.
                try installModel(at: RoomScanLayout.modelURL(in: folder)) { partialURL in
                    try structure.export(to: partialURL, exportOptions: .parametric)
                }
                // NOTE: `CapturedStructure` is Codable (iOS 17+).
                data = try JSONEncoder().encode(structure)
            case .rooms(let rooms):
                for (index, room) in rooms.enumerated() {
                    try installModel(at: RoomScanLayout.modelURL(in: folder, roomIndex: index)) { partialURL in
                        try room.export(to: partialURL, exportOptions: .parametric)
                    }
                }
                if let room = rooms.first, rooms.count == 1 {
                    data = try JSONEncoder().encode(room)
                } else {
                    data = try JSONEncoder().encode(rooms)
                }
            }
            try data.write(to: RoomScanLayout.capturedDataURL(in: folder), options: .atomic)
        } catch {
            removeFiles(inScanFolder: folder, roomCount: content.rooms.count)
            throw RoomCaptureError.failed(message(for: error))
        }
    }

    /// Exports next to the final file and moves only a complete model into place.
    nonisolated private static func installModel(at modelURL: URL, export: (URL) throws -> Void) throws {
        let partialURL = ModelInstaller.partialURL(for: modelURL)
        try export(partialURL)
        try ModelInstaller.install(partial: partialURL, to: modelURL)
    }

    nonisolated private static func removeFiles(inScanFolder folder: URL, roomCount: Int) {
        for index in 0..<max(1, roomCount) {
            let modelURL = RoomScanLayout.modelURL(in: folder, roomIndex: index)
            ModelInstaller.removeIfPresent(ModelInstaller.partialURL(for: modelURL))
            ModelInstaller.removeIfPresent(modelURL)
        }
        ModelInstaller.removeIfPresent(RoomScanLayout.capturedDataURL(in: folder))
    }

    nonisolated private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

/// What an export writes: the merged structure, or the rooms on their own.
///
/// NOTE: `@unchecked` for the same reason as `RoomPlanSendableBox`.
private enum RoomExportContent: @unchecked Sendable {
    case structure(CapturedStructure)
    case rooms([CapturedRoom])

    var rooms: [CapturedRoom] {
        switch self {
        case .structure(let structure): structure.rooms
        case .rooms(let rooms): rooms
        }
    }
}

/// Carries RoomPlan values (`CapturedRoom`, `CapturedRoomData`) across isolation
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
    /// The error message, if RoomPlan ended the room with an error.
    typealias ProcessingHandler = @MainActor @Sendable (String?) -> Void
    typealias PresentedHandler = @MainActor @Sendable (RoomPlanSendableBox<CapturedRoom>, String?) -> Void

    private let onProcessing: ProcessingHandler
    private let onPresented: PresentedHandler

    init(onProcessing: @escaping ProcessingHandler, onPresented: @escaping PresentedHandler) {
        self.onProcessing = onProcessing
        self.onPresented = onPresented
        super.init()
    }

    /// The proxy is never archived or restored.
    nonisolated required init?(coder: NSCoder) {
        return nil
    }

    nonisolated func encode(with coder: NSCoder) {}

    /// Called when a room ended. Always `true`, as in Apple's sample: with an error the data
    /// still holds everything scanned so far, and the view processes it like a normal room.
    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool {
        let message = error?.localizedDescription
        let onProcessing = self.onProcessing
        Task { @MainActor in onProcessing(message) }
        return true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
        let room = RoomPlanSendableBox(value: processedResult)
        let message = error?.localizedDescription
        let onPresented = self.onPresented
        Task { @MainActor in onPresented(room, message) }
    }
}

/// `RoomCaptureSessionDelegate` for `LiveRoomCaptureController`: live instructions,
/// counts of what was found so far, and the end of a room. Same pattern as
/// `RoomCaptureDelegateProxy`: an `NSObject` with `nonisolated` members that converts
/// RoomPlan values to Sendable ScanSpaceKit values and hops to the main actor.
final class RoomCaptureSessionDelegateProxy: NSObject, RoomCaptureSessionDelegate {
    typealias InstructionHandler = @MainActor @Sendable (RoomCaptureInstruction) -> Void
    typealias RoomUpdateHandler = @MainActor @Sendable (RoomCaptureSummary) -> Void
    typealias EndHandler = @MainActor @Sendable (RoomPlanSendableBox<CapturedRoomData>, String?) -> Void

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
        let roomData = RoomPlanSendableBox(value: data)
        let onEnded = self.onEnded
        Task { @MainActor in onEnded(roomData, message) }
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
