import Foundation
@testable import ScanSpaceKit

/// Records every call and lets tests push session events through the stream.
@MainActor
final class FakeObjectCaptureController: ObjectCaptureControlling {
    enum Call: Equatable {
        case events
        case start(imagesDirectory: URL, checkpointDirectory: URL)
        case startDetecting
        case resetDetection
        case startCapturing
        case pause
        case resume
        case beginNewScanPass(afterFlip: Bool)
        case finish
        case cancel
    }

    private(set) var calls: [Call] = []
    var startError: ObjectCaptureError?
    var startDetectingResult = true
    /// `false` keeps the event stream open after `cancel()`, like a session that is
    /// still shutting down, so tests can check that late events are dropped.
    var finishesStreamOnCancel = true

    private var continuation: AsyncStream<ObjectCaptureEvent>.Continuation?

    func events() -> AsyncStream<ObjectCaptureEvent> {
        calls.append(.events)
        let (stream, continuation) = AsyncStream.makeStream(of: ObjectCaptureEvent.self)
        self.continuation = continuation
        return stream
    }

    func start(imagesDirectory: URL, checkpointDirectory: URL) throws {
        calls.append(.start(imagesDirectory: imagesDirectory, checkpointDirectory: checkpointDirectory))
        if let startError { throw startError }
    }

    @discardableResult
    func startDetecting() -> Bool {
        calls.append(.startDetecting)
        return startDetectingResult
    }

    func resetDetection() { calls.append(.resetDetection) }
    func startCapturing() { calls.append(.startCapturing) }
    func pause() { calls.append(.pause) }
    func resume() { calls.append(.resume) }
    func beginNewScanPass(afterFlip: Bool) { calls.append(.beginNewScanPass(afterFlip: afterFlip)) }
    func finish() { calls.append(.finish) }

    func cancel() {
        calls.append(.cancel)
        if finishesStreamOnCancel {
            continuation?.finish()
        }
    }

    // MARK: Test helpers

    func send(_ event: ObjectCaptureEvent) {
        continuation?.yield(event)
    }

    func finishStream() {
        continuation?.finish()
    }
}
