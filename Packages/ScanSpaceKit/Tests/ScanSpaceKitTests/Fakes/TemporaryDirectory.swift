import Foundation

/// A unique temp directory removed when the instance is deallocated.
/// Swift Testing creates a new suite instance per test, so each test gets its own.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appending(path: "ScanSpaceKitTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}

/// Deterministic clock: returns the given dates in order, then keeps returning the last one.
final class SequenceClock: @unchecked Sendable {
    private let lock = NSLock()
    private var dates: [Date]
    private var index = 0

    init(_ dates: [Date]) {
        precondition(!dates.isEmpty)
        self.dates = dates
    }

    func next() -> Date {
        lock.lock()
        defer { lock.unlock() }
        let date = dates[min(index, dates.count - 1)]
        index += 1
        return date
    }
}

/// Fixed reference dates (whole seconds, so they survive ISO-8601 round trips).
enum TestDates {
    static let jan1 = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01T00:00:00Z
    static let jan2 = jan1.addingTimeInterval(86_400)
    static let jan3 = jan1.addingTimeInterval(2 * 86_400)
}
