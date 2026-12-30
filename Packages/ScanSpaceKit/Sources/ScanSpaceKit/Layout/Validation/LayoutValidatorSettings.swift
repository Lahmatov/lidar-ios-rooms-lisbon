import Foundation

/// One group of checks of the layout validator. Each group can be switched off in
/// Settings; `LayoutViolationKind.check` says which group a violation belongs to.
public enum LayoutValidationCheck: String, Codable, CaseIterable, Identifiable, Sendable {
    /// (a) Every footprint lies inside the outline of its room.
    case roomBounds
    /// (a) No footprint cuts into an interior wall or a fixed object (sink, stove, …).
    case walls
    /// (a) No two footprints overlap.
    case overlaps
    /// (b) Door swing areas, doorways and openings stay free.
    case doors
    /// (c) Gaps between neighbouring items are either closed or wide enough to walk through.
    case clearance
    /// (c) Every door, opening and item can be reached on a path of the clearance width.
    case reachability
    /// (d) Tall items do not stand in front of windows.
    case windows
    /// (e) Beds and sofas keep their access sides free.
    case access

    public var id: String { rawValue }

    /// Short name for the Settings toggle.
    public var title: String {
        switch self {
        case .roomBounds: "Inside the room"
        case .walls: "Walls and fixtures"
        case .overlaps: "Overlapping furniture"
        case .doors: "Doors and doorways"
        case .clearance: "Gaps between furniture"
        case .reachability: "Walking paths"
        case .windows: "Windows"
        case .access: "Bed and sofa access"
        }
    }

    /// One sentence for the Settings footer and VoiceOver hint.
    public var detail: String {
        switch self {
        case .roomBounds: "Furniture must stand completely inside its room."
        case .walls: "Furniture must not cut into interior walls or fixed objects such as sinks and stoves."
        case .overlaps: "Two pieces must not stand on the same spot."
        case .doors: "Door swing areas, doorways and openings must stay free."
        case .clearance: "A gap between two pieces must be closed or at least as wide as the walking path."
        case .reachability: "Every door and every piece must be reachable on a path of the walking width."
        case .windows: "Tall furniture must not stand in front of a window."
        case .access: "Beds need free long sides and sofas a free front."
        }
    }
}

/// The numbers and switches of the layout validator (`LayoutValidating`).
///
/// The first five values are edited in Settings and stored in `AppSettings`; the tuning
/// values below them are not persisted (they exist so tests and later phases can change
/// them). All lengths are metres.
public struct LayoutValidatorSettings: Equatable, Sendable {
    // MARK: Defaults and ranges

    public static let defaultMinClearanceMeters: Double = 0.75
    public static let defaultWindowHeightThresholdMeters: Double = 1.0
    public static let defaultWindowDistanceMeters: Double = 0.5
    public static let defaultAccessDepthMeters: Double = 0.6
    public static let defaultDoubleBedMinWidthMeters: Double = 1.4
    public static let defaultGridResolutionMeters: Double = 0.05
    public static let defaultAdjacentGapMeters: Double = 0.10
    public static let defaultToleranceMeters: Double = 0.01

    public static let minClearanceRange: ClosedRange<Double> = 0.4...1.5
    public static let windowHeightThresholdRange: ClosedRange<Double> = 0.3...2.5
    public static let windowDistanceRange: ClosedRange<Double> = 0.1...1.5
    public static let accessDepthRange: ClosedRange<Double> = 0.3...1.2
    public static let doubleBedMinWidthRange: ClosedRange<Double> = 1.0...2.0
    public static let gridResolutionRange: ClosedRange<Double> = 0.02...0.25
    public static let adjacentGapRange: ClosedRange<Double> = 0...0.3
    public static let toleranceRange: ClosedRange<Double> = 0...0.05

    // MARK: Edited in Settings (persisted)

    /// Width of a walking path between items and to doors (check c).
    public var minClearanceMeters: Double
    /// Items taller than this (and taller than the window's sill) block a window (check d).
    public var windowHeightThresholdMeters: Double
    /// How far in front of a window a tall item counts as blocking it (check d).
    public var windowDistanceMeters: Double
    /// Depth of the strip that must stay free along a bed's or sofa's access side (check e).
    public var accessDepthMeters: Double
    public var enabledChecks: Set<LayoutValidationCheck>

    // MARK: Tuning (not persisted)

    /// A bed whose shorter side is at least this wide needs both long sides free.
    public var doubleBedMinWidthMeters: Double
    /// Cell size of the occupancy grid used for the reachability flood fill.
    public var gridResolutionMeters: Double
    /// Items closer together than this count as standing side by side on purpose, so the
    /// gap between them is not reported as too narrow.
    public var adjacentGapMeters: Double
    /// How far footprints may touch or stick out before a check reports it (measuring
    /// noise, items standing flush against a wall).
    public var toleranceMeters: Double

    public init(
        minClearanceMeters: Double = LayoutValidatorSettings.defaultMinClearanceMeters,
        windowHeightThresholdMeters: Double = LayoutValidatorSettings.defaultWindowHeightThresholdMeters,
        windowDistanceMeters: Double = LayoutValidatorSettings.defaultWindowDistanceMeters,
        accessDepthMeters: Double = LayoutValidatorSettings.defaultAccessDepthMeters,
        enabledChecks: Set<LayoutValidationCheck> = Set(LayoutValidationCheck.allCases),
        doubleBedMinWidthMeters: Double = LayoutValidatorSettings.defaultDoubleBedMinWidthMeters,
        gridResolutionMeters: Double = LayoutValidatorSettings.defaultGridResolutionMeters,
        adjacentGapMeters: Double = LayoutValidatorSettings.defaultAdjacentGapMeters,
        toleranceMeters: Double = LayoutValidatorSettings.defaultToleranceMeters
    ) {
        self.minClearanceMeters = minClearanceMeters
        self.windowHeightThresholdMeters = windowHeightThresholdMeters
        self.windowDistanceMeters = windowDistanceMeters
        self.accessDepthMeters = accessDepthMeters
        self.enabledChecks = enabledChecks
        self.doubleBedMinWidthMeters = doubleBedMinWidthMeters
        self.gridResolutionMeters = gridResolutionMeters
        self.adjacentGapMeters = adjacentGapMeters
        self.toleranceMeters = toleranceMeters
    }

    public static let `default` = LayoutValidatorSettings()

    // MARK: Derived

    /// Radius of the walking "agent" of the reachability check: half the clearance.
    public var agentRadiusMeters: Double { minClearanceMeters / 2 }

    public func isEnabled(_ check: LayoutValidationCheck) -> Bool {
        enabledChecks.contains(check)
    }

    /// A copy with every number finite and inside its range: a non-finite value becomes
    /// the default, anything else is clamped. The validator and the stores call this, so
    /// a damaged preference can never produce an endless loop or a zero-size grid.
    public func normalized() -> LayoutValidatorSettings {
        var copy = self
        copy.minClearanceMeters = Self.clamped(
            minClearanceMeters, to: Self.minClearanceRange, fallback: Self.defaultMinClearanceMeters
        )
        copy.windowHeightThresholdMeters = Self.clamped(
            windowHeightThresholdMeters,
            to: Self.windowHeightThresholdRange,
            fallback: Self.defaultWindowHeightThresholdMeters
        )
        copy.windowDistanceMeters = Self.clamped(
            windowDistanceMeters, to: Self.windowDistanceRange, fallback: Self.defaultWindowDistanceMeters
        )
        copy.accessDepthMeters = Self.clamped(
            accessDepthMeters, to: Self.accessDepthRange, fallback: Self.defaultAccessDepthMeters
        )
        copy.doubleBedMinWidthMeters = Self.clamped(
            doubleBedMinWidthMeters, to: Self.doubleBedMinWidthRange, fallback: Self.defaultDoubleBedMinWidthMeters
        )
        copy.gridResolutionMeters = Self.clamped(
            gridResolutionMeters, to: Self.gridResolutionRange, fallback: Self.defaultGridResolutionMeters
        )
        copy.adjacentGapMeters = Self.clamped(
            adjacentGapMeters, to: Self.adjacentGapRange, fallback: Self.defaultAdjacentGapMeters
        )
        copy.toleranceMeters = Self.clamped(
            toleranceMeters, to: Self.toleranceRange, fallback: Self.defaultToleranceMeters
        )
        return copy
    }

    static func clamped(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }
}

// Only the values edited in Settings are stored. Reading is lenient: a missing or
// damaged field keeps its default and unknown check names are dropped, so preferences
// written by another app version still load.
extension LayoutValidatorSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case minClearanceMeters
        case windowHeightThresholdMeters
        case windowDistanceMeters
        case accessDepthMeters
        case enabledChecks
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var settings = LayoutValidatorSettings()
        if let value = try? container.decodeIfPresent(Double.self, forKey: .minClearanceMeters) {
            settings.minClearanceMeters = value
        }
        if let value = try? container.decodeIfPresent(Double.self, forKey: .windowHeightThresholdMeters) {
            settings.windowHeightThresholdMeters = value
        }
        if let value = try? container.decodeIfPresent(Double.self, forKey: .windowDistanceMeters) {
            settings.windowDistanceMeters = value
        }
        if let value = try? container.decodeIfPresent(Double.self, forKey: .accessDepthMeters) {
            settings.accessDepthMeters = value
        }
        if let names = try? container.decodeIfPresent([String].self, forKey: .enabledChecks) {
            settings.enabledChecks = Set(names.compactMap { LayoutValidationCheck(rawValue: $0) })
        }
        self = settings.normalized()
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(minClearanceMeters, forKey: .minClearanceMeters)
        try container.encode(windowHeightThresholdMeters, forKey: .windowHeightThresholdMeters)
        try container.encode(windowDistanceMeters, forKey: .windowDistanceMeters)
        try container.encode(accessDepthMeters, forKey: .accessDepthMeters)
        // Sorted, so equal settings always give equal bytes.
        try container.encode(enabledChecks.map(\.rawValue).sorted(), forKey: .enabledChecks)
    }
}
