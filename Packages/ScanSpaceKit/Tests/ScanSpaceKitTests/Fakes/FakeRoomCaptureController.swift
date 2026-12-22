import Foundation
@testable import ScanSpaceKit

/// Records every call and lets tests push session events through the stream.
///
/// `exportStructure` can be held open with `holdExport()` / `releaseExport()`, so tests
/// can look at the `.merging` phase while the export is running. The gate is an
/// `AsyncStream`, so a held export suspends instead of blocking a thread, and a
/// release that comes before the export starts is not lost.
@MainActor
final class FakeRoomCaptureController: RoomCaptureControlling {
    enum Call: Equatable {
        case events
        case startRoom
        case finishRoom
        case resumeRoom
        case discardLastRoom
        case exportStructure(folder: URL)
        case cancel
    }

    private(set) var calls: [Call] = []
    /// Incremented by `send(.roomCaptured)`, like the live controller that appends the
    /// room before it emits the event. Tests that call `handle(_:)` directly set it.
    var capturedRoomCount = 0
    var startError: RoomCaptureError?
    var resumeError: RoomCaptureError?
    /// Returned by `capturedStructure()` (the rooms so far, not merged).
    var unmergedStructure = CapturedStructureDTO()
    var exportResult: Result<CapturedStructureDTO, RoomCaptureError> = .success(CapturedStructureDTO())
    /// `false` keeps the event stream open after `cancel()`, like a session that is
    /// still shutting down, so tests can check that late events are dropped.
    var finishesStreamOnCancel = true

    /// Yields once each time `exportStructure` is entered (buffered, so a test may start
    /// waiting after the export began).
    let exportStarted: AsyncStream<Void>

    private let exportStartedContinuation: AsyncStream<Void>.Continuation
    private var continuation: AsyncStream<RoomCaptureEvent>.Continuation?
    private var exportGate: (stream: AsyncStream<Void>, continuation: AsyncStream<Void>.Continuation)?

    init() {
        let started = AsyncStream.makeStream(of: Void.self)
        exportStarted = started.stream
        exportStartedContinuation = started.continuation
    }

    var exportCallCount: Int {
        calls.filter { call in
            guard case .exportStructure = call else { return false }
            return true
        }.count
    }

    var cancelCallCount: Int {
        calls.filter { $0 == .cancel }.count
    }

    // MARK: RoomCaptureControlling

    func events() -> AsyncStream<RoomCaptureEvent> {
        calls.append(.events)
        let (stream, continuation) = AsyncStream.makeStream(of: RoomCaptureEvent.self)
        self.continuation = continuation
        return stream
    }

    func startRoom() throws {
        calls.append(.startRoom)
        if let startError { throw startError }
    }

    func finishRoom() {
        calls.append(.finishRoom)
    }

    func resumeRoom() throws {
        calls.append(.resumeRoom)
        if let resumeError { throw resumeError }
    }

    func discardLastRoom() {
        calls.append(.discardLastRoom)
        capturedRoomCount = max(0, capturedRoomCount - 1)
    }

    func capturedStructure() -> CapturedStructureDTO { unmergedStructure }

    func exportStructure(toScanFolder folder: URL) async throws -> CapturedStructureDTO {
        calls.append(.exportStructure(folder: folder))
        exportStartedContinuation.yield()
        if let gate = exportGate {
            // Ends when `releaseExport()` finishes the gate.
            for await _ in gate.stream {}
        }
        return try exportResult.get()
    }

    func cancel() {
        calls.append(.cancel)
        capturedRoomCount = 0
        if finishesStreamOnCancel {
            continuation?.finish()
        }
    }

    // MARK: Test helpers

    func send(_ event: RoomCaptureEvent) {
        if case .roomCaptured = event {
            capturedRoomCount += 1
        }
        continuation?.yield(event)
    }

    func finishStream() {
        continuation?.finish()
    }

    /// The next `exportStructure` calls suspend until `releaseExport()`.
    func holdExport() {
        exportGate = AsyncStream.makeStream(of: Void.self)
    }

    func releaseExport() {
        exportGate?.continuation.finish()
        exportGate = nil
    }

    /// Suspends until `exportStructure` has been entered once more.
    func waitForExportToStart() async {
        for await _ in exportStarted {
            return
        }
    }
}
