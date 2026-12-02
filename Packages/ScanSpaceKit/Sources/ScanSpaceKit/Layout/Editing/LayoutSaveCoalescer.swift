import Foundation

/// When to write repeated button edits (nudge, rotate step): the first edit starts a
/// window, later edits within it only replace the pending value, and the window's end
/// writes the newest value once. A zero window writes every value at once. Pure: the
/// caller owns the clock (`LayoutSaveCoalescer`).
struct LayoutSaveCoalescingPolicy<Value: Sendable>: Sendable {
    enum Decision: Equatable, Sendable {
        /// Write the submitted value now (zero window).
        case writeNow
        /// A window started: call `fire(generation:)` when it ends.
        case schedule(generation: Int)
        /// A window is already running; the value replaced the pending one.
        case merged
    }

    let window: Duration
    private(set) var pending: Value?
    /// Identifies the running window; bumped by every new window and every flush, so a
    /// timer of an earlier window never writes.
    private(set) var generation = 0

    init(window: Duration) {
        self.window = window > .zero ? window : .zero
    }

    var isImmediate: Bool { window == .zero }
    var hasPending: Bool { pending != nil }

    mutating func submit(_ value: Value) -> Decision {
        guard !isImmediate else { return .writeNow }
        let wasPending = pending != nil
        pending = value
        if wasPending { return .merged }
        generation += 1
        return .schedule(generation: generation)
    }

    /// The value to write when the window `generation` ends; `nil` when it was flushed
    /// or superseded meanwhile.
    mutating func fire(generation: Int) -> Value? {
        guard generation == self.generation, let value = pending else { return nil }
        pending = nil
        return value
    }

    /// The pending value, to be written right now; the running window's timer is
    /// invalidated. `nil` when nothing is pending.
    mutating func flush() -> Value? {
        guard let value = pending else { return nil }
        pending = nil
        generation += 1
        return value
    }
}

/// Runs `LayoutSaveCoalescingPolicy` for the layout editor with a real (injectable)
/// sleep. `flush()` writes a pending value immediately; the editor calls it before every
/// other write and in `waitForPendingWrites()`, so no ordering guarantee of the serial
/// write chain is lost.
@MainActor
final class LayoutSaveCoalescer {
    typealias Sleep = @Sendable (Duration) async -> Void

    /// Default window for repeated button edits.
    static let defaultWindow: Duration = .milliseconds(400)

    private var policy: LayoutSaveCoalescingPolicy<FurnitureLayout>
    private let sleep: Sleep
    private var write: (@MainActor (FurnitureLayout) -> Void)?
    /// The running window's timer (tests await it).
    private var timer: Task<Void, Never>?

    init(window: Duration, sleep: @escaping Sleep = { duration in _ = try? await Task.sleep(for: duration) }) {
        self.policy = LayoutSaveCoalescingPolicy(window: window)
        self.sleep = sleep
    }

    var isImmediate: Bool { policy.isImmediate }
    var hasPending: Bool { policy.hasPending }

    /// Writes `layout` now (zero window) or once the running window ends, through `write`
    /// (the newest `write` wins).
    func submit(_ layout: FurnitureLayout, write: @escaping @MainActor (FurnitureLayout) -> Void) {
        switch policy.submit(layout) {
        case .writeNow:
            write(layout)
        case .merged:
            self.write = write
        case .schedule(let generation):
            self.write = write
            let sleep = self.sleep
            let window = policy.window
            timer = Task { [weak self] in
                await sleep(window)
                self?.fire(generation: generation)
            }
        }
    }

    /// Writes the pending layout now, if there is one.
    func flush() {
        guard let layout = policy.flush(), let write else { return }
        self.write = nil
        write(layout)
    }

    /// Suspends until the running window's timer finished (tests).
    func waitForTimer() async {
        await timer?.value
    }

    private func fire(generation: Int) {
        guard let layout = policy.fire(generation: generation), let write else { return }
        self.write = nil
        write(layout)
    }
}
