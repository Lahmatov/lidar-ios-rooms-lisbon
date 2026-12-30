import Foundation

/// Limits of the clean-up that runs on a scanned `FloorPlan` before it is saved
/// (Phase 6). RoomPlan's walls are a few degrees and centimetres off; the clean-up
/// straightens and joins them without ever moving a wall far.
public struct FloorPlanCleanupSettings: Equatable, Codable, Sendable {
    public static let angleToleranceRangeDegrees: ClosedRange<Double> = 0...10
    public static let distanceRangeMeters: ClosedRange<Double> = 0...0.2

    /// `false` returns the plan unchanged.
    public var isEnabled: Bool
    /// Walls within this angle of parallel or perpendicular to the plan's main direction
    /// are straightened onto it.
    public var angleToleranceDegrees: Double
    /// Wall ends closer than this at a corner are joined.
    public var cornerGapMeters: Double
    /// Two walls in a row are merged when they are parallel within the angle tolerance
    /// and their lines are at most this far apart.
    public var collinearOffsetMeters: Double
    /// No wall end, door, window, opening or room corner moves further than this. A
    /// correction that would need more is skipped.
    public var maximumShiftMeters: Double

    public init(
        isEnabled: Bool = true,
        angleToleranceDegrees: Double = 3,
        cornerGapMeters: Double = 0.05,
        collinearOffsetMeters: Double = 0.03,
        maximumShiftMeters: Double = 0.05
    ) {
        self.isEnabled = isEnabled
        self.angleToleranceDegrees = angleToleranceDegrees
        self.cornerGapMeters = cornerGapMeters
        self.collinearOffsetMeters = collinearOffsetMeters
        self.maximumShiftMeters = maximumShiftMeters
    }

    public static let `default` = FloorPlanCleanupSettings()
    public static let disabled = FloorPlanCleanupSettings(isEnabled: false)

    /// A copy with every number inside its range (the default for a non-finite value).
    public func normalized() -> FloorPlanCleanupSettings {
        let fallback = FloorPlanCleanupSettings.default
        var copy = self
        copy.angleToleranceDegrees = Self.clamped(
            angleToleranceDegrees, to: Self.angleToleranceRangeDegrees, fallback: fallback.angleToleranceDegrees
        )
        copy.cornerGapMeters = Self.clamped(
            cornerGapMeters, to: Self.distanceRangeMeters, fallback: fallback.cornerGapMeters
        )
        copy.collinearOffsetMeters = Self.clamped(
            collinearOffsetMeters, to: Self.distanceRangeMeters, fallback: fallback.collinearOffsetMeters
        )
        copy.maximumShiftMeters = Self.clamped(
            maximumShiftMeters, to: Self.distanceRangeMeters, fallback: fallback.maximumShiftMeters
        )
        return copy
    }

    private static func clamped(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }
}

/// What a clean-up run changed, for logs, tests and the "scan saved" summary.
public struct FloorPlanCleanupReport: Equatable, Sendable {
    public var straightenedWallCount: Int
    public var closedGapCount: Int
    /// Wall segments removed by merging collinear neighbours.
    public var mergedWallCount: Int
    /// The furthest any point moved, in metres. Never above the settings' `maximumShiftMeters`.
    public var largestShiftMeters: Double

    public init(
        straightenedWallCount: Int = 0,
        closedGapCount: Int = 0,
        mergedWallCount: Int = 0,
        largestShiftMeters: Double = 0
    ) {
        self.straightenedWallCount = straightenedWallCount
        self.closedGapCount = closedGapCount
        self.mergedWallCount = mergedWallCount
        self.largestShiftMeters = largestShiftMeters
    }

    public static let unchanged = FloorPlanCleanupReport()

    public var changedAnything: Bool {
        straightenedWallCount > 0 || closedGapCount > 0 || mergedWallCount > 0
    }
}

public struct FloorPlanCleanupResult: Equatable, Sendable {
    public var plan: FloorPlan
    public var report: FloorPlanCleanupReport

    public init(plan: FloorPlan, report: FloorPlanCleanupReport = .unchanged) {
        self.plan = plan
        self.report = report
    }
}

/// Cleans a scanned floor plan. Pure and deterministic: no I/O, the same plan gives the
/// same result, a plan that is already clean comes back equal, and degenerate input
/// (no walls, zero-length walls, non-finite numbers) is returned as it is, never trapped on.
///
/// Element ids are kept, except that a wall merged into its neighbour disappears and
/// the doors, windows and openings that referred to it point to the wall that remains.
public protocol FloorPlanPostProcessing: Sendable {
    func process(_ plan: FloorPlan) -> FloorPlanCleanupResult
}
