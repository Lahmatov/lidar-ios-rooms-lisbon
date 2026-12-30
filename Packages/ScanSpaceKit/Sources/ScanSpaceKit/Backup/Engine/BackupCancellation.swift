import Foundation
import Synchronization

/// Carries a task's cancellation into a blocking job on a GCD queue, where
/// `Task.isCancelled` says nothing. The chunk handlers check it, so a cancelled export or
/// import stops within one chunk.
final class BackupCancellation: Sendable {
    private let isCancelledFlag = Mutex(false)

    var isCancelled: Bool { isCancelledFlag.withLock { $0 } }

    func cancel() {
        isCancelledFlag.withLock { $0 = true }
    }

    /// - Throws: `BackupError.cancelled` once the task was cancelled.
    func check() throws {
        if isCancelled { throw BackupError.cancelled }
    }

    /// Runs `work` through `BlockingWork.run`, handing it a flag that is set when the
    /// calling task is cancelled (also when it was cancelled before the call).
    static func run<T: Sendable>(
        _ work: @escaping @Sendable (BackupCancellation) throws -> T
    ) async throws -> T {
        let cancellation = BackupCancellation()
        return try await withTaskCancellationHandler {
            try await BlockingWork.run { try work(cancellation) }
        } onCancel: {
            cancellation.cancel()
        }
    }
}

/// Passes progress on at most about ten times a second. A new phase and a report marked
/// `isFinal` always go through. Used inside one blocking job, so it is not `Sendable`.
final class BackupProgressReporter {
    /// Shortest time between two reports of the same phase, in seconds.
    static let minimumInterval: TimeInterval = 0.1

    private let handler: BackupProgressHandler
    private let uptime: () -> TimeInterval
    private var lastPhase: BackupProgress.Phase?
    private var lastUptime: TimeInterval = 0

    init(
        handler: @escaping BackupProgressHandler,
        uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.handler = handler
        self.uptime = uptime
    }

    func report(_ progress: BackupProgress, isFinal: Bool = false) {
        let now = uptime()
        let isDue = progress.phase != lastPhase || now - lastUptime >= Self.minimumInterval
        guard isFinal || isDue else { return }
        lastPhase = progress.phase
        lastUptime = now
        handler(progress)
    }
}
