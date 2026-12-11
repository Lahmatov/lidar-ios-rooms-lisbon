import Foundation
import simd
import Synchronization
@testable import ScanSpaceKit

// Test doubles for the model pipeline's platform protocols (`FurnitureModelImporting`,
// `FurnitureThumbnailRendering`). They write small placeholder files where the real
// implementations write USDZ / JPEG files, so the builder's temp-file handling is real.

/// `FurnitureModelImporting` with a prepared mesh and switchable failures.
final class ModelFakeImporter: FurnitureModelImporting {
    struct TransformedWrite {
        var sourceURL: URL
        var transform: simd_float4x4
        var outputURL: URL
    }

    struct MeshWrite {
        var mesh: Mesh
        var color: FurnitureColor
        var outputURL: URL
    }

    struct State {
        var mesh: Result<Mesh, any Error>
        var writeError: (any Error)?
        var loadedURLs: [URL] = []
        var transformedWrites: [TransformedWrite] = []
        var meshWrites: [MeshWrite] = []
    }

    let supportedFileExtensions: [String]
    private let state: Mutex<State>

    init(
        mesh: Mesh = Mesh.cube(edge: 1),
        supportedFileExtensions: [String] = FurnitureModelLimits.importableFileExtensions
    ) {
        self.supportedFileExtensions = supportedFileExtensions
        state = Mutex(State(mesh: .success(mesh)))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func loadMesh(from url: URL) throws -> Mesh {
        let result = state.withLock { state in
            state.loadedURLs.append(url)
            return state.mesh
        }
        return try result.get()
    }

    func writeTransformedModel(from sourceURL: URL, transform: simd_float4x4, to outputURL: URL) throws {
        let error = state.withLock { state in
            state.transformedWrites.append(TransformedWrite(sourceURL: sourceURL, transform: transform, outputURL: outputURL))
            return state.writeError
        }
        if let error { throw error }
        try Data("fake transformed usdz".utf8).write(to: outputURL)
    }

    func writeModel(_ mesh: Mesh, color: FurnitureColor, to outputURL: URL) throws {
        let error = state.withLock { state in
            state.meshWrites.append(MeshWrite(mesh: mesh, color: color, outputURL: outputURL))
            return state.writeError
        }
        if let error { throw error }
        try Data("fake simplified usdz".utf8).write(to: outputURL)
    }
}

/// `FurnitureThumbnailRendering` that writes a placeholder file or throws.
final class ModelFakeThumbnailRenderer: FurnitureThumbnailRendering {
    struct Call: Equatable {
        var modelURL: URL
        var outputURL: URL
        var maxPixelSize: Int
    }

    struct State {
        var error: (any Error)?
        var calls: [Call] = []
    }

    private let state: Mutex<State>

    init(error: (any Error)? = nil) {
        state = Mutex(State(error: error))
    }

    var calls: [Call] { state.withLock { $0.calls } }

    func renderThumbnail(ofModelAt modelURL: URL, to outputURL: URL, maxPixelSize: Int) async throws {
        let error = state.withLock { state in
            state.calls.append(Call(modelURL: modelURL, outputURL: outputURL, maxPixelSize: maxPixelSize))
            return state.error
        }
        if let error { throw error }
        try Data("fake jpeg".utf8).write(to: outputURL)
    }
}

/// `FurnitureThumbnailRendering` that announces the start of a render and then waits
/// (cancellably, never blocking a thread) for up to `waitLimit` before writing the file,
/// so a test can cancel the build while the thumbnail is in flight.
final class ModelSlowThumbnailRenderer: FurnitureThumbnailRendering {
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation
    private let waitLimit: Duration

    init(waitLimit: Duration = .seconds(10)) {
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
        started = stream
        startedContinuation = continuation
        self.waitLimit = waitLimit
    }

    func renderThumbnail(ofModelAt modelURL: URL, to outputURL: URL, maxPixelSize: Int) async throws {
        startedContinuation.yield()
        // Throws CancellationError as soon as the build task is cancelled.
        try await Task.sleep(for: waitLimit)
        try Data("slow fake jpeg".utf8).write(to: outputURL)
    }
}
