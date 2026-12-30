import Foundation
import Synchronization
@testable import ScanSpaceKit

/// `LayoutStoring` around a `FurnitureFakeLayoutStore` whose first `layoutNames` and/or
/// first `saveLayout` call waits until the test releases it. Lets a test make an older
/// load or save finish after a newer one was requested.
///
/// The store is synchronous and runs on a GCD thread inside `BlockingWork.run`, so a
/// bounded semaphore wait there is fine. Test code must never wait on the semaphore: use
/// `waitUntilStarted(_:)`, which only yields. Nothing fails silently: tests check the
/// result of `waitUntilStarted(_:)` and `timedOut(_:)`.
final class LayoutUIGatedLayoutStore: LayoutStoring {
    enum Call: Hashable, Sendable {
        case layoutNames
        case saveLayout
    }

    private struct State {
        var started: [Call: Int] = [:]
        var timedOut: Set<Call> = []
    }

    private static let gateTimeoutSeconds = 10
    private static let startTimeout: Duration = .seconds(10)
    private static let pollInterval: Duration = .milliseconds(2)

    let inner: FurnitureFakeLayoutStore
    private let gatedCalls: Set<Call>
    private let state = Mutex(State())
    private let namesGate = DispatchSemaphore(value: 0)
    private let saveGate = DispatchSemaphore(value: 0)

    init(inner: FurnitureFakeLayoutStore, gating gatedCalls: Set<Call>) {
        self.inner = inner
        self.gatedCalls = gatedCalls
    }

    func release(_ call: Call) {
        switch call {
        case .layoutNames: namesGate.signal()
        case .saveLayout: saveGate.signal()
        }
    }

    func startedCount(_ call: Call) -> Int { state.withLock { $0.started[call] ?? 0 } }

    /// `true` when the gated call gave up waiting, so it was not held back by the gate.
    func timedOut(_ call: Call) -> Bool { state.withLock { $0.timedOut.contains(call) } }

    /// Suspends (without blocking a thread) until `call` has been entered at least once.
    func waitUntilStarted(_ call: Call) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + Self.startTimeout
        while startedCount(call) == 0 {
            guard clock.now < deadline else { return false }
            try? await Task.sleep(for: Self.pollInterval)
        }
        return true
    }

    /// Records the call and returns `true` when it is the first one of a gated kind.
    private func enter(_ call: Call) -> Bool {
        state.withLock { state in
            let index = state.started[call] ?? 0
            state.started[call] = index + 1
            return index == 0 && gatedCalls.contains(call)
        }
    }

    private func wait(_ call: Call, on gate: DispatchSemaphore) {
        // The deadline is computed per call, so a later call never sees an expired one.
        if gate.wait(timeout: .now() + .seconds(Self.gateTimeoutSeconds)) == .timedOut {
            _ = state.withLock { $0.timedOut.insert(call) }
        }
    }

    func layoutNames(inScanFolder folder: URL) throws -> [String] {
        guard enter(.layoutNames) else { return try inner.layoutNames(inScanFolder: folder) }
        // Read first, then wait: the result is what the folder held when the call began.
        let names = try inner.layoutNames(inScanFolder: folder)
        wait(.layoutNames, on: namesGate)
        return names
    }

    func loadLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        try inner.loadLayout(named: name, inScanFolder: folder)
    }

    func saveLayout(_ layout: FurnitureLayout, inScanFolder folder: URL) throws {
        if enter(.saveLayout) { wait(.saveLayout, on: saveGate) }
        try inner.saveLayout(layout, inScanFolder: folder)
    }

    func createLayout(named name: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        try inner.createLayout(named: name, inScanFolder: folder)
    }

    func renameLayout(named name: String, to newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        try inner.renameLayout(named: name, to: newName, inScanFolder: folder)
    }

    func duplicateLayout(named name: String, as newName: String, inScanFolder folder: URL) throws -> FurnitureLayout {
        try inner.duplicateLayout(named: name, as: newName, inScanFolder: folder)
    }

    func deleteLayout(named name: String, inScanFolder folder: URL) throws {
        try inner.deleteLayout(named: name, inScanFolder: folder)
    }
}
