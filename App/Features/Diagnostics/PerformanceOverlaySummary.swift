import Foundation
import ScanSpaceKit

/// The texts of the performance overlay, made from one snapshot (pure, so it is tested
/// without a view). Operation names are code constants and durations are numbers: no
/// scan names, paths or keys can appear.
struct PerformanceOverlaySummary: Equatable {
    struct Operation: Equatable, Identifiable {
        let name: String
        let milliseconds: String

        var id: String { name }
    }

    /// How many slow operations the overlay lists.
    static let operationLimit = 3

    /// `60 fps (low 42)`, or `-- fps` until the first measurement.
    let frameRateText: String
    /// `Hitches: 3`.
    let hitchCountText: String
    /// `Last hitch: 212 ms, 4 s ago`, or `Last hitch: none`.
    let lastHitchText: String
    /// The slowest recent operations, slowest first, one row per name.
    let operations: [Operation]

    init(snapshot: PerformanceSnapshot) {
        frameRateText = Self.frameRate(snapshot)
        hitchCountText = "Hitches: \(snapshot.hitchCount)"
        lastHitchText = Self.lastHitch(snapshot)
        operations = Self.slowestOperations(snapshot)
    }

    /// One sentence for VoiceOver (the overlay is a single element).
    var accessibilityValue: String {
        var parts = [frameRateText, hitchCountText, lastHitchText]
        if operations.isEmpty {
            parts.append("No operations recorded")
        } else {
            let list = operations.map { "\($0.name) \($0.milliseconds) milliseconds" }
            parts.append("Slowest: " + list.joined(separator: ", "))
        }
        return parts.joined(separator: ". ")
    }

    // MARK: Parts

    private static func frameRate(_ snapshot: PerformanceSnapshot) -> String {
        guard let current = snapshot.framesPerSecond else { return "-- fps" }
        let lowest = snapshot.lowestFramesPerSecond ?? current
        return "\(whole(current)) fps (low \(whole(lowest)))"
    }

    private static func lastHitch(_ snapshot: PerformanceSnapshot) -> String {
        guard let hitch = snapshot.lastHitch else { return "Last hitch: none" }
        let ago = Swift.max(0, snapshot.uptime - hitch.endUptime)
        return "Last hitch: \(whole(hitch.milliseconds)) ms, \(whole(ago)) s ago"
    }

    /// The slowest recent sample of each name, slowest first.
    private static func slowestOperations(_ snapshot: PerformanceSnapshot) -> [Operation] {
        var seen = Set<String>()
        var result: [Operation] = []
        for sample in snapshot.slowestRecent(limit: snapshot.recent.count) {
            let name = sample.name.rawValue
            guard seen.insert(name).inserted else { continue }
            result.append(Operation(name: name, milliseconds: PerformanceReport.milliseconds(sample.durationSeconds)))
            if result.count == operationLimit { break }
        }
        return result
    }

    private static func whole(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        // Clamped so an absurd value cannot trap the conversion.
        return String(Int(Swift.min(Swift.max(value.rounded(), -1e15), 1e15)))
    }
}
