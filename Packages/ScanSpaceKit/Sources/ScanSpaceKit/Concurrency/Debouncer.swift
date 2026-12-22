import Foundation

/// Runs only the last of a burst of actions, `delay` after the burst's last call (search
/// fields, resize handling). Main-actor only; the sleep is injectable so tests need no
/// real time. A zero delay runs every action at once.
@MainActor
public final class Debouncer {
    public typealias Sleep = @Sendable (Duration) async -> Void

    public let delay: Duration
    private let sleep: Sleep
    private var pending: (@MainActor () -> Void)?
    /// Identifies the newest scheduled action; a timer of an older one never fires.
    private var generation = 0
    private var timer: Task<Void, Never>?

    public init(
        delay: Duration,
        sleep: @escaping Sleep = { duration in _ = try? await Task.sleep(for: duration) }
    ) {
        self.delay = delay > .zero ? delay : .zero
        self.sleep = sleep
    }

    public var hasPending: Bool { pending != nil }

    /// Replaces the pending action with `action` and restarts the delay.
    public func schedule(_ action: @escaping @MainActor () -> Void) {
        generation += 1
        timer?.cancel()
        timer = nil
        guard delay > .zero else {
            pending = nil
            action()
            return
        }
        pending = action
        let scheduled = generation
        let sleep = self.sleep
        let delay = self.delay
        timer = Task { [weak self] in
            await sleep(delay)
            self?.fire(generation: scheduled)
        }
    }

    /// Runs the pending action now, if there is one.
    public func flush() {
        guard let action = pending else { return }
        cancel()
        action()
    }

    /// Drops the pending action.
    public func cancel() {
        generation += 1
        timer?.cancel()
        timer = nil
        pending = nil
    }

    /// Suspends until the running delay has ended (tests).
    public func waitForTimer() async {
        await timer?.value
    }

    private func fire(generation: Int) {
        guard generation == self.generation, let action = pending else { return }
        pending = nil
        timer = nil
        action()
    }
}
