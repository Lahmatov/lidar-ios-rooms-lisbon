import Foundation
import Synchronization
@testable import ScanSpaceKit

/// In-memory `ScanStoring` with switchable failures for view-model tests.
final class FakeScanStore: ScanStoring {
    struct State {
        var scans: [ScanMeta] = []
        var listError: ScanStoreError?
        var renameError: ScanStoreError?
        var deleteError: ScanStoreError?
        var createError: ScanStoreError?
        var syncError: ScanStoreError?
        var deleteCalls: [UUID] = []
        var createCalls: [String] = []
        var syncCalls: [SyncCall] = []
        var invalidateListCacheCalls = 0
        /// Returned as `meta.files` by `syncFileList` (simulates the folder contents).
        var filesOnDisk: [String] = []
    }

    struct SyncCall: Equatable {
        var id: UUID
        var thumbnailFile: String?
    }

    let state: Mutex<State>

    init(scans: [ScanMeta] = []) {
        state = Mutex(State(scans: scans))
    }

    func update(_ body: (inout State) -> Void) {
        state.withLock { body(&$0) }
    }

    var snapshot: State { state.withLock { $0 } }

    func prepareDirectories() throws {}

    func invalidateListCache() {
        state.withLock { $0.invalidateListCacheCalls += 1 }
    }

    func list(_ kind: ScanKind) throws -> [ScanMeta] {
        try state.withLock { state in
            if let error = state.listError { throw error }
            return state.scans.filter { $0.kind == kind }.sorted(by: ScanStore.newestFirst)
        }
    }

    func meta(id: UUID, kind: ScanKind) throws -> ScanMeta {
        try state.withLock { state in
            guard let meta = state.scans.first(where: { $0.id == id && $0.kind == kind }) else {
                throw ScanStoreError.scanNotFound(id)
            }
            return meta
        }
    }

    func create(kind: ScanKind, name: String) throws -> ScanMeta {
        try state.withLock { state in
            state.createCalls.append(name)
            if let error = state.createError { throw error }
            let meta = ScanMeta(id: UUID(), kind: kind, name: try ScanNameValidator.normalize(name), createdAt: TestDates.jan3)
            state.scans.append(meta)
            return meta
        }
    }

    func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta {
        try state.withLock { state in
            if let error = state.renameError { throw error }
            guard let index = state.scans.firstIndex(where: { $0.id == id }) else {
                throw ScanStoreError.scanNotFound(id)
            }
            state.scans[index].name = try ScanNameValidator.normalize(newName)
            return state.scans[index]
        }
    }

    func delete(id: UUID, kind: ScanKind) throws {
        try state.withLock { state in
            state.deleteCalls.append(id)
            if let error = state.deleteError { throw error }
            state.scans.removeAll { $0.id == id }
        }
    }

    func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta {
        try state.withLock { state in
            state.syncCalls.append(SyncCall(id: id, thumbnailFile: thumbnailFile))
            if let error = state.syncError { throw error }
            guard let index = state.scans.firstIndex(where: { $0.id == id && $0.kind == kind }) else {
                throw ScanStoreError.scanNotFound(id)
            }
            state.scans[index].files = state.filesOnDisk.sorted()
            if let thumbnailFile {
                state.scans[index].thumbnailFile = thumbnailFile
            }
            return state.scans[index]
        }
    }

    func folderURL(id: UUID, kind: ScanKind) -> URL {
        URL(filePath: "/fake/\(kind.directoryName)/\(id.uuidString)", directoryHint: .isDirectory)
    }
}

extension ScanMeta {
    static func fixture(
        _ name: String,
        kind: ScanKind = .object,
        createdAt: Date = TestDates.jan1,
        id: UUID = UUID()
    ) -> ScanMeta {
        ScanMeta(id: id, kind: kind, name: name, createdAt: createdAt)
    }
}
