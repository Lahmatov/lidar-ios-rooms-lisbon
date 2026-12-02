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
/// Owned by `RoomCaptureScreen` only.
@MainActor
final class LiveRoomCaptureController: RoomCaptureControlling {
    /// The view shown by `RoomCaptureViewContainer`. Created on first use, so a
    /// controller that SwiftUI builds and throws away (a re-created view struct) never
    /// allocates a capture session.
    var captureView: RoomCaptureView {
        if let existingCaptureView { return existingCaptureView }
        let view = RoomCaptureView(frame: .zero)
        // `delegate` is weak; `delegateProxy` keeps the proxy alive.
        view.delegate = delegateProxy
        existingCaptureView = view
        return view
    }

    var capturedRoomCount: Int { rooms.count }

    private var existingCaptureView: RoomCaptureView?
    private var rooms: [CapturedRoom] = []
    private var continuation: AsyncStream<RoomCaptureEvent>.Continuation?
    /// `true` from the first `run` until the session is fully stopped.
    private var isSessionRunning = false
    /// Set by `cancel()`: results that arrive while the view is still processing are dropped.
    private var isCancelled = false
    /// `true` once the room started by the last `startRoom()` reported `.roomCaptured` or
    /// `.roomFailed`. Each room reports once: a second delegate callback for the same room
    /// (e.g. `didPresent` after `shouldPresent` already reported its error) is dropped, so
    /// `rooms` and the events the view model saw cannot drift apart.
    // NOTE: Verify on a device whether RoomPlan ever calls both callbacks with an error.
    private var hasReportedCurrentRoom = false

    private lazy var delegateProxy = RoomCaptureDelegateProxy(
        onPresented: { [weak self] room in self?.roomPresented(room.value) },
        onFailed: { [weak self] message in self?.roomFailed(message) }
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
        hasReportedCurrentRoom = false
        // The first call starts the AR session; later calls continue it, because the
        // previous room ended with `stop(pauseARSession: false)`.
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        isSessionRunning = true
    }

    func finishRoom() {
        guard isSessionRunning else { return }
        // NOTE: iOS 17 API for multi-room scans: stops this room, keeps world tracking.
        captureView.captureSession.stop(pauseARSession: false)
    }

    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO {
        guard !rooms.isEmpty else { throw RoomCaptureError.noRooms }
        do {
            let structure = try await Self.mergeRooms(RoomPlanSendableBox(value: rooms))
            try Task.checkCancellation()
            try await BlockingWork.run {
                try LiveRoomCaptureController.writeFiles(of: structure, toScanFolder: folder)
            }
            if Task.isCancelled {
                // Leave nothing behind when the caller gave up during the write.
                Self.removeFiles(inScanFolder: folder)
                throw CancellationError()
            }
            let dto = RoomPlanDTOConverter.structureDTO(from: structure.value.rooms)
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
        rooms = []
        stopSession()
        continuation?.finish()
        continuation = nil
    }

    // MARK: Delegate callbacks

    private func roomPresented(_ room: CapturedRoom) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        hasReportedCurrentRoom = true
        rooms.append(room)
        continuation?.yield(.roomCaptured(RoomPlanDTOConverter.summary(of: room)))
    }

    private func roomFailed(_ message: String) {
        guard !isCancelled, !hasReportedCurrentRoom else { return }
        hasReportedCurrentRoom = true
        continuation?.yield(.roomFailed(message))
    }

    // MARK: Private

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
#endif
