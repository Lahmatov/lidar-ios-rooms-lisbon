import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `MeshExporting` fake: records calls and returns a configurable `PreparedExport`.
final class FakeMeshExporter: MeshExporting {
    struct WriteCall: Equatable {
        var format: MeshExportFormat
        var url: URL
    }

    private struct State {
        var prepared: PreparedExport
        var prepareError: MeshError?
        var writeError: MeshError?
        var prepareCalls: [ExportOptions] = []
        var writeCalls: [WriteCall] = []
    }

    private let state: Mutex<State>

    init(
        prepared: PreparedExport = PreparedExport(
            mesh: .cube(edge: 50),
            sizeMillimetres: SIMD3<Float>(50, 50, 50),
            flatBase: nil
        ),
        prepareError: MeshError? = nil,
        writeError: MeshError? = nil
    ) {
        state = Mutex(State(prepared: prepared, prepareError: prepareError, writeError: writeError))
    }

    func setPrepared(_ prepared: PreparedExport) { state.withLock { $0.prepared = prepared } }
    func setPrepareError(_ error: MeshError?) { state.withLock { $0.prepareError = error } }
    func setWriteError(_ error: MeshError?) { state.withLock { $0.writeError = error } }

    var prepareCalls: [ExportOptions] { state.withLock { $0.prepareCalls } }
    var writeCalls: [WriteCall] { state.withLock { $0.writeCalls } }

    func prepare(_ mesh: Mesh, options: ExportOptions) throws -> PreparedExport {
        try state.withLock { state in
            state.prepareCalls.append(options)
            if let error = state.prepareError { throw error }
            return state.prepared
        }
    }

    func write(_ prepared: PreparedExport, format: MeshExportFormat, to url: URL) throws {
        try state.withLock { state in
            state.writeCalls.append(WriteCall(format: format, url: url))
            if let error = state.writeError { throw error }
        }
    }
}
