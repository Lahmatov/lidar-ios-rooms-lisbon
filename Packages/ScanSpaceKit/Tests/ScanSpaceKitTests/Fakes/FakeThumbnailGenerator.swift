import Foundation
import Synchronization
@testable import ScanSpaceKit

/// Records thumbnail requests; throws `error` when set. Writes nothing to disk.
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

    init(error: ReconstructionError? = nil) {
        state = Mutex(State(error: error))
    }

    var calls: [Call] { state.withLock { $0.calls } }

    func makeThumbnail(fromImagesIn imagesDirectory: URL, to outputURL: URL, maxPixelSize: Int) throws {
        try state.withLock { state in
            state.calls.append(Call(imagesDirectory: imagesDirectory, outputURL: outputURL, maxPixelSize: maxPixelSize))
            if let error = state.error { throw error }
        }
    }
}
