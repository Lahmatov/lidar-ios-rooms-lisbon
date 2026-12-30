import Synchronization

/// Runs jobs strictly one after another, in the order they were enqueued.
///
/// For work that must not overlap even when an earlier job was cancelled and still needs
/// time to stop (two photogrammetry sessions at once can exceed the memory limit).
/// Cancelling a job's task does not skip it: the job still runs, after the earlier ones, and
/// should check `Task.isCancelled` first.
public final class SerialTaskChain: Sendable {
    private let lastTask = Mutex<Task<Void, Never>?>(nil)

    public init() {}

    @discardableResult
    public func enqueue(
        priority: TaskPriority? = nil,
        _ job: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        lastTask.withLock { lastTask in
            let previous = lastTask
            let task = Task.detached(priority: priority) {
                await previous?.value
                await job()
            }
            lastTask = task
            return task
        }
    }
}
