import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

@Suite("SerialTaskChain")
struct SerialTaskChainTests {
    private final class EventLog: Sendable {
        private let storage = Mutex<[String]>([])
        var entries: [String] { storage.withLock { $0 } }
        func append(_ entry: String) { storage.withLock { $0.append(entry) } }
    }

    /// A cancelled job that needs time to stop still ends before the next one starts.
    @Test func nextJobWaitsForACancelledJobToEnd() async {
        let chain = SerialTaskChain()
        let log = EventLog()
        let (gate, openGate) = AsyncStream.makeStream(of: Void.self)

        let first = chain.enqueue {
            log.append("first started")
            // A detached wait ignores the cancellation, like a session that is shutting down.
            await Task.detached { for await _ in gate {} }.value
            log.append("first ended")
        }
        let second = chain.enqueue { log.append("second started") }
        first.cancel()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!log.entries.contains("second started"))

        openGate.finish()
        await second.value
        #expect(log.entries == ["first started", "first ended", "second started"])
    }

    @Test func aCancelledWaitingJobSeesItsCancellation() async {
        let chain = SerialTaskChain()
        let log = EventLog()
        let (gate, openGate) = AsyncStream.makeStream(of: Void.self)

        chain.enqueue { for await _ in gate {} }
        let second = chain.enqueue { log.append(Task.isCancelled ? "cancelled" : "ran") }
        second.cancel()
        openGate.finish()
        await second.value

        #expect(log.entries == ["cancelled"])
    }
}
