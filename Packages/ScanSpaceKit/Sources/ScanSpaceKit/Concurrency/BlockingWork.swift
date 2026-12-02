import Dispatch

/// Runs blocking, synchronous work (ModelIO parsing, ImageIO decoding, writing large files)
/// on a GCD global queue and awaits its result.
///
/// Why not `Task.detached`? Detached tasks run on Swift concurrency's cooperative pool, which
/// has only as many threads as CPU cores and is not meant for code that blocks. A few long or
/// blocked jobs there starve every other task in the process (on a 3-core CI runner this
/// deadlocked the test suite). GCD's global queues add threads when work blocks.
public enum BlockingWork {
    public static func run<T: Sendable>(
        qos: DispatchQoS.QoSClass = .userInitiated,
        _ work: @escaping @Sendable () throws -> T
    ) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
            DispatchQueue.global(qos: qos).async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
