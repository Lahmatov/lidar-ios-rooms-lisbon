import Dispatch
import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Records thumbnail requests; throws `error` when set. Writes nothing to disk.
///
/// With a `gate`, `makeThumbnail` blocks (on the detached task that calls it) until the
/// test calls `gate.open()`, so a test can act while the view model is `.finalizing`.
final class FakeThumbnailGenerator: ThumbnailGenerating {
    struct Call: Equatable, Sendable {
        var imagesDirectory: URL
        var outputURL: URL
        var maxPixelSize: Int
    }

    private struct State {
        var calls: [Call] = []
        var error: ReconstructionError?
    }

    private let state: Mutex<State>
    private let gate: Gate?

    init(error: ReconstructionError? = nil, gate: Gate? = nil) {
        state = Mutex(State(error: error))
        self.gate = gate
    }

    var calls: [Call] { state.withLock { $0.calls } }

    func makeThumbnail(fromImagesIn imagesDirectory: URL, to outputURL: URL, maxPixelSize: Int) throws {
        try state.withLock { state in
            state.calls.append(Call(imagesDirectory: imagesDirectory, outputURL: outputURL, maxPixelSize: maxPixelSize))
            if let error = state.error { throw error }
        }
        gate?.wait()
    }

    /// One-shot gate. `wait()` gives up after `timeout` so a failing test can't hang the run.
    final class Gate: @unchecked Sendable {
        // `@unchecked`: `DispatchSemaphore` is thread-safe; the class holds nothing else.
        private let semaphore = DispatchSemaphore(value: 0)
        private let timeout: TimeInterval

        init(timeout: TimeInterval = 10) {
            self.timeout = timeout
        }

        func open() {
            semaphore.signal()
        }

        fileprivate func wait() {
            _ = semaphore.wait(timeout: .now() + timeout)
        }
    }
}
