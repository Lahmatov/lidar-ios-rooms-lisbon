import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `PhotogrammetryReconstructing` whose streams are driven by the test: every
/// `reconstruct(_:)` call records the request and hands out a fresh stream whose
/// continuation is exposed as `continuation` (the latest run).
final class FakeReconstructor: PhotogrammetryReconstructing {
    typealias Stream = AsyncThrowingStream<ReconstructionEvent, any Error>

    /// How a stream ended, as seen by its `onTermination` handler.
    enum Termination: Equatable, Sendable {
        case finished
        case failed
        /// The consumer cancelled (what makes the live implementation cancel its session).
        case cancelled
    }

    private struct State {
        var isSupported: Bool
        var requests: [ReconstructionRequest] = []
        var continuations: [Stream.Continuation] = []
        var terminations: [Termination] = []
    }

    private let state: Mutex<State>

    init(isSupported: Bool = true) {
        state = Mutex(State(isSupported: isSupported))
    }

    var isSupported: Bool { state.withLock { $0.isSupported } }

    func reconstruct(_ request: ReconstructionRequest) -> Stream {
        let (stream, continuation) = Stream.makeStream(of: ReconstructionEvent.self, throwing: (any Error).self)
        continuation.onTermination = { [weak self] termination in
            let kind: Termination
            if case .cancelled = termination {
                kind = .cancelled
            } else if case .finished(let error) = termination, error != nil {
                kind = .failed
            } else {
                kind = .finished
            }
            self?.state.withLock { $0.terminations.append(kind) }
        }
        state.withLock { state in
            state.requests.append(request)
            state.continuations.append(continuation)
        }
        return stream
    }

    // MARK: Test helpers

    var requests: [ReconstructionRequest] { state.withLock { $0.requests } }
    var terminations: [Termination] { state.withLock { $0.terminations } }

    /// Continuation of the most recent run.
    var continuation: Stream.Continuation? { state.withLock { $0.continuations.last } }

    /// Continuation of the run with this 0-based index.
    func continuation(forRun index: Int) -> Stream.Continuation? {
        state.withLock { $0.continuations.indices.contains(index) ? $0.continuations[index] : nil }
    }
}
