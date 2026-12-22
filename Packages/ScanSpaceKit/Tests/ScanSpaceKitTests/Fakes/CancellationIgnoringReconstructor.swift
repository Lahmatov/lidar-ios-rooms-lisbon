import Foundation
import Synchronization
@testable import ScanSpaceKit

/// A deliberately "bad" `PhotogrammetryReconstructing`: its streams have no
/// `onTermination` handler, so cancelling the consumer never stops the producer.
///
/// Each `reconstruct(_:)` call takes the next script from `scripts` and puts all of its
/// events into the stream's buffer before returning it. `AsyncThrowingStream` still
/// delivers buffered elements after the consuming task was cancelled, so a consumer that
/// cancels and restarts receives the old run's events late. That is exactly what the
/// view model's run-ID guard has to filter out. Runs without a script stay open and empty.
final class CancellationIgnoringReconstructor: PhotogrammetryReconstructing {
    typealias Stream = AsyncThrowingStream<ReconstructionEvent, any Error>

    struct Script: Sendable {
        var events: [ReconstructionEvent]
        /// `nil`: the stream stays open after `events`. Otherwise it finishes normally or
        /// by throwing the given error.
        var ending: Ending?

        enum Ending: Sendable {
            case finished
            case failed(ReconstructionError)
        }

        init(events: [ReconstructionEvent], ending: Ending? = nil) {
            self.events = events
            self.ending = ending
        }
    }

    private struct State {
        var scripts: [Script]
        var requests: [ReconstructionRequest] = []
        var continuations: [Stream.Continuation] = []
    }

    private let state: Mutex<State>

    init(scripts: [Script]) {
        state = Mutex(State(scripts: scripts))
    }

    var isSupported: Bool { true }

    func reconstruct(_ request: ReconstructionRequest) -> Stream {
        let (stream, continuation) = Stream.makeStream(of: ReconstructionEvent.self, throwing: (any Error).self)
        // No `continuation.onTermination`: cancellation is ignored on purpose.
        let script: Script? = state.withLock { state in
            state.requests.append(request)
            state.continuations.append(continuation)
            return state.scripts.isEmpty ? nil : state.scripts.removeFirst()
        }
        if let script {
            for event in script.events {
                continuation.yield(event)
            }
            switch script.ending {
            case nil:
                break
            case .finished:
                continuation.finish()
            case .failed(let error):
                continuation.finish(throwing: error)
            }
        }
        return stream
    }

    var requests: [ReconstructionRequest] { state.withLock { $0.requests } }

    /// Continuation of the run with this 0-based index.
    func continuation(forRun index: Int) -> Stream.Continuation? {
        state.withLock { $0.continuations.indices.contains(index) ? $0.continuations[index] : nil }
    }
}
