import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `MeshLoading` fake: returns a configurable mesh or error and records the requested URLs.
final class FakeMeshLoader: MeshLoading {
    private struct State {
        var result: Result<Mesh, MeshError>
        var loadedURLs: [URL] = []
    }

    private let state: Mutex<State>

    init(result: Result<Mesh, MeshError> = .success(Mesh.cube(edge: 0.05))) {
        state = Mutex(State(result: result))
    }

    func setResult(_ result: Result<Mesh, MeshError>) {
        state.withLock { $0.result = result }
    }

    var loadedURLs: [URL] { state.withLock { $0.loadedURLs } }

    func loadMesh(from url: URL) throws -> Mesh {
        try state.withLock { state in
            state.loadedURLs.append(url)
            return try state.result.get()
        }
    }
}
