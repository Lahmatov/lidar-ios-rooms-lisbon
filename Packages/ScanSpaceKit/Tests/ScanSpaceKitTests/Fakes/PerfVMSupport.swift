import Foundation
import Observation
import Synchronization
@testable import ScanSpaceKit

/// Helpers of the Phase 7 performance tests of the view models and stores
/// (package kit-viewmodels-persistence).
enum PerfVMSupport {
    /// A date far in the past. Files are aged to it before a test changes them, so the
    /// change gets a newer modification date even on a file system with coarse timestamps.
    static let oldDate = Date(timeIntervalSince1970: 1_000_000_000)

    /// Polls `condition` on the main actor until it holds or `timeout` passed.
    @MainActor
    static func waitUntil(timeout: Duration = .seconds(30), _ condition: () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(2))
        }
        return condition()
    }

    /// Finished spans named `name`.
    static func spanCount(_ name: PerformanceSpanName, in monitor: PerformanceMonitor) -> Int {
        monitor.snapshot().spans.first { $0.name == name }?.count ?? 0
    }

    /// The `count` of the most recent span named `name`.
    static func lastCount(_ name: PerformanceSpanName, in monitor: PerformanceMonitor) -> Int? {
        monitor.snapshot().recent.last { $0.name == name }?.count
    }

    static func setModificationDate(_ date: Date, of url: URL) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false))
    }

    static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }
}

/// Tells whether an observed property was set after `track`. Observation reports every
/// assignment, also of an equal value, so this catches needless reassignments.
final class PerfVMObservationProbe: Sendable {
    private let changed = Mutex(false)

    var didChange: Bool { changed.withLock { $0 } }

    /// Starts observing the properties `read` touches.
    @MainActor
    func track(_ read: () -> Void) {
        changed.withLock { $0 = false }
        withObservationTracking(read) { [self] in
            self.markChanged()
        }
    }

    private func markChanged() {
        changed.withLock { $0 = true }
    }
}

/// `ScanStoring` around a real `ScanStore` that counts the calls the cache must avoid
/// and can make `list` fail.
final class CacheCountingScanStore: ScanStoring {
    struct Counts: Equatable {
        var list = 0
        var meta = 0
    }

    private struct Gate {
        var holdsNextList = false
        var listsHeld = 0
    }

    private static let gateTimeoutSeconds = 10

    let base: ScanStore
    private let counts = Mutex(Counts())
    private let listFailure = Mutex<ScanStoreError?>(nil)
    private let gateState = Mutex(Gate())
    private let gate = DispatchSemaphore(value: 0)

    init(base: ScanStore) {
        self.base = base
    }

    var snapshot: Counts { counts.withLock { $0 } }

    func failLists(with error: ScanStoreError?) {
        listFailure.withLock { $0 = error }
    }

    /// Lists that read the folder and now wait for `releaseList()`.
    var listsHeld: Int { gateState.withLock { $0.listsHeld } }

    /// The next `list` reads the folder, then waits for `releaseList()` (bounded) before
    /// it returns: what it read can be made stale meanwhile.
    func holdNextList() {
        gateState.withLock { $0.holdsNextList = true }
    }

    func releaseList() {
        gate.signal()
    }

    func prepareDirectories() throws { try base.prepareDirectories() }

    func list(_ kind: ScanKind) throws -> [ScanMeta] {
        counts.withLock { $0.list += 1 }
        if let error = listFailure.withLock({ $0 }) { throw error }
        let listed = try base.list(kind)
        let isHeld = gateState.withLock { state -> Bool in
            guard state.holdsNextList else { return false }
            state.holdsNextList = false
            state.listsHeld += 1
            return true
        }
        if isHeld {
            _ = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
        }
        return listed
    }

    func meta(id: UUID, kind: ScanKind) throws -> ScanMeta {
        counts.withLock { $0.meta += 1 }
        return try base.meta(id: id, kind: kind)
    }

    func create(kind: ScanKind, name: String) throws -> ScanMeta {
        try base.create(kind: kind, name: name)
    }

    func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta {
        try base.rename(id: id, kind: kind, to: newName)
    }

    func delete(id: UUID, kind: ScanKind) throws {
        try base.delete(id: id, kind: kind)
    }

    func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta {
        try base.syncFileList(id: id, kind: kind, thumbnailFile: thumbnailFile)
    }

    func folderURL(id: UUID, kind: ScanKind) -> URL {
        base.folderURL(id: id, kind: kind)
    }

    func directoryURL(for kind: ScanKind) -> URL {
        base.directoryURL(for: kind)
    }
}

/// `FakeScanStore` whose `list` waits for `release()` while `isGated` (bounded wait on the
/// GCD thread `BlockingWork` runs it on) and records whether it ran on the main thread.
final class PerfGatedScanStore: ScanStoring {
    private struct State {
        var isGated = false
        var listsStarted = 0
        var listedOnMainThread: [Bool] = []
    }

    private static let gateTimeoutSeconds = 10

    let fake: FakeScanStore
    private let state = Mutex(State())
    private let gate = DispatchSemaphore(value: 0)

    init(fake: FakeScanStore) {
        self.fake = fake
    }

    var listsStarted: Int { state.withLock { $0.listsStarted } }
    var listedOnMainThread: [Bool] { state.withLock { $0.listedOnMainThread } }

    /// Every later `list` waits for one `release()`.
    func closeGate() { state.withLock { $0.isGated = true } }

    /// Later `list` calls no longer wait; a call already waiting keeps waiting for `release()`.
    func openGate() { state.withLock { $0.isGated = false } }

    /// Opens the gate and lets one waiting call continue.
    func release() {
        state.withLock { $0.isGated = false }
        gate.signal()
    }

    func prepareDirectories() throws {}

    func list(_ kind: ScanKind) throws -> [ScanMeta] {
        // Read the folder first: a gated call returns what was on "disk" when it started.
        let listed = try fake.list(kind)
        let isGated = state.withLock { state -> Bool in
            state.listsStarted += 1
            state.listedOnMainThread.append(Thread.isMainThread)
            return state.isGated
        }
        if isGated {
            _ = gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds))
        }
        return listed
    }

    func meta(id: UUID, kind: ScanKind) throws -> ScanMeta { try fake.meta(id: id, kind: kind) }
    func create(kind: ScanKind, name: String) throws -> ScanMeta { try fake.create(kind: kind, name: name) }

    func rename(id: UUID, kind: ScanKind, to newName: String) throws -> ScanMeta {
        try fake.rename(id: id, kind: kind, to: newName)
    }

    func delete(id: UUID, kind: ScanKind) throws { try fake.delete(id: id, kind: kind) }

    func syncFileList(id: UUID, kind: ScanKind, thumbnailFile: String?) throws -> ScanMeta {
        try fake.syncFileList(id: id, kind: kind, thumbnailFile: thumbnailFile)
    }

    func folderURL(id: UUID, kind: ScanKind) -> URL { fake.folderURL(id: id, kind: kind) }
}
