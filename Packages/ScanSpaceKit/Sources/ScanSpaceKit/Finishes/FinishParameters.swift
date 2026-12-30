import Foundation

// Finishes (Phase 8, docs/adr/0005): product parameters of the finish kinds, as plain
// values. Metres, square metres, litres and kilograms everywhere; waste is a fraction
// (0.10 is 10 %). Display units are chosen at the edges.
//
// The defaults are the "Default constants" table of
// docs/research/renovation-materials-research.md. Where that table marks a constant as
// low confidence or unverified, the property is documented as "Estimate": it must stay
// editable and the UI labels it as an estimate.

/// Range checks shared by the finish parameters.
public enum FinishBounds {
    /// Waste as a fraction: 0 to 100 %.
    public static let wasteRange: ClosedRange<Double> = 0...1

    public static func isValid(_ value: Double, in range: ClosedRange<Double>) -> Bool {
        value.isFinite && range.contains(value)
    }

    /// `value` moved into `range`; `fallback` for a non-finite value.
    public static func clamped(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }

    public static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        Swift.min(Swift.max(value, range.lowerBound), range.upperBound)
    }
}

/// How doors, windows and openings reduce the area a material is bought for.
public struct OpeningsPolicy: Codable, Hashable, Sendable {
    public enum Mode: String, Codable, CaseIterable, Sendable {
        /// Every opening is deducted.
        case deductAll
        /// Openings smaller than `smallOpeningArea` stay in the area, larger ones are deducted.
        case ignoreSmall
        /// Nothing is deducted (the material is cut around openings).
        case doNotDeduct
    }

    public static let thresholdRange: ClosedRange<Double> = 0...10
    /// Estimate: the research suggests "about 1 m²" without a source.
    public static let defaultThreshold: Double = 1

    public var mode: Mode
    /// Square metres; only used by `ignoreSmall`.
    public var smallOpeningArea: Double

    public init(mode: Mode, smallOpeningArea: Double = OpeningsPolicy.defaultThreshold) {
        self.mode = mode
        self.smallOpeningArea = smallOpeningArea
    }

    public static let deductAll = OpeningsPolicy(mode: .deductAll)
    public static let doNotDeduct = OpeningsPolicy(mode: .doNotDeduct)

    /// Whether an opening of `area` square metres is taken off the surface.
    public func deducts(openingArea area: Double) -> Bool {
        switch mode {
        case .deductAll: return true
        case .ignoreSmall: return area >= smallOpeningArea
        case .doNotDeduct: return false
        }
    }

    public var isValid: Bool { FinishBounds.isValid(smallOpeningArea, in: Self.thresholdRange) }

    public func clamped() -> OpeningsPolicy {
        OpeningsPolicy(
            mode: mode,
            smallOpeningArea: FinishBounds.clamped(smallOpeningArea, to: Self.thresholdRange, fallback: Self.defaultThreshold)
        )
    }
}

// MARK: - Paint

public struct PaintParameters: Codable, Hashable, Sendable {
    public static let coverageRange: ClosedRange<Double> = 1...30
    public static let coatsRange: ClosedRange<Int> = 1...5
    public static let canSizeRange: ClosedRange<Double> = 0.1...50
    public static let maxCanSizes = 8
    public static let defaultCoverage: Double = 12
    public static let defaultCoats = 2
    public static let defaultWaste: Double = 0.10
    public static let defaultCanSizes: [Double] = [1, 2.5, 5, 10]

    /// Square metres one litre covers in one coat. Medium confidence, product-dependent.
    public var coverage: Double
    public var coats: Int
    /// Estimate (low to medium confidence).
    public var wasteFraction: Double
    /// Can sizes on sale, in litres. Estimate: typical EU sizes, not verified.
    public var canSizes: [Double]
    public var openings: OpeningsPolicy

    public init(
        coverage: Double = PaintParameters.defaultCoverage,
        coats: Int = PaintParameters.defaultCoats,
        wasteFraction: Double = PaintParameters.defaultWaste,
        canSizes: [Double] = PaintParameters.defaultCanSizes,
        openings: OpeningsPolicy = .deductAll
    ) {
        self.coverage = coverage
        self.coats = coats
        self.wasteFraction = wasteFraction
        self.canSizes = canSizes
        self.openings = openings
    }

    public var isValid: Bool {
        guard FinishBounds.isValid(coverage, in: Self.coverageRange), Self.coatsRange.contains(coats) else { return false }
        guard FinishBounds.isValid(wasteFraction, in: FinishBounds.wasteRange), openings.isValid else { return false }
        guard !canSizes.isEmpty, canSizes.count <= Self.maxCanSizes else { return false }
        for size in canSizes where !FinishBounds.isValid(size, in: Self.canSizeRange) { return false }
        return true
    }

    /// Every value inside its range; can sizes unique, ascending, never empty.
    public func clamped() -> PaintParameters {
        let finite = canSizes.filter { $0.isFinite }
        let inRange = finite.map { FinishBounds.clamped($0, to: Self.canSizeRange, fallback: 1) }
        var sizes = Array(Set(inRange)).sorted()
        if sizes.count > Self.maxCanSizes { sizes = Array(sizes.prefix(Self.maxCanSizes)) }
        if sizes.isEmpty { sizes = Self.defaultCanSizes }
        return PaintParameters(
            coverage: FinishBounds.clamped(coverage, to: Self.coverageRange, fallback: Self.defaultCoverage),
            coats: FinishBounds.clamped(coats, to: Self.coatsRange),
            wasteFraction: FinishBounds.clamped(wasteFraction, to: FinishBounds.wasteRange, fallback: Self.defaultWaste),
            canSizes: sizes,
            openings: openings.clamped()
        )
    }
}

// MARK: - Wallpaper

/// How neighbouring strips line up.
public enum WallpaperMatch: String, Codable, CaseIterable, Sendable {
    /// No pattern to line up: no allowance.
    case free
    /// The cut length is rounded up to a whole pattern repeat.
    case straight
    /// Half-drop: rounded up to a whole repeat plus half a repeat. Estimate: low
    /// confidence, no authoritative formula was found.
    case offset
}

public struct WallpaperParameters: Codable, Hashable, Sendable {
    public static let rollWidthRange: ClosedRange<Double> = 0.1...2
    public static let rollLengthRange: ClosedRange<Double> = 1...100
    public static let trimRange: ClosedRange<Double> = 0...0.5
    public static let repeatRange: ClosedRange<Double> = 0...2
    public static let reserveRange: ClosedRange<Int> = 0...5
    public static let defaultRollWidth: Double = 0.53
    public static let defaultRollLength: Double = 10.05
    public static let defaultTrim: Double = 0.10

    /// Metres. Euro roll: 0.53 m.
    public var rollWidth: Double
    /// Metres. Euro roll: 10.05 m.
    public var rollLength: Double
    /// Extra length per strip for trimming at ceiling and floor, metres. Estimate:
    /// sources give 5 to 10 cm.
    public var trimAllowance: Double
    /// Pattern repeat in metres; 0 for none.
    public var patternRepeat: Double
    public var match: WallpaperMatch
    /// Whole rolls added once per product in the shopping list.
    public var reserveRolls: Int
    public var openings: OpeningsPolicy

    public init(
        rollWidth: Double = WallpaperParameters.defaultRollWidth,
        rollLength: Double = WallpaperParameters.defaultRollLength,
        trimAllowance: Double = WallpaperParameters.defaultTrim,
        patternRepeat: Double = 0,
        match: WallpaperMatch = .free,
        reserveRolls: Int = 1,
        openings: OpeningsPolicy = .doNotDeduct
    ) {
        self.rollWidth = rollWidth
        self.rollLength = rollLength
        self.trimAllowance = trimAllowance
        self.patternRepeat = patternRepeat
        self.match = match
        self.reserveRolls = reserveRolls
        self.openings = openings
    }

    public var isValid: Bool {
        guard FinishBounds.isValid(rollWidth, in: Self.rollWidthRange) else { return false }
        guard FinishBounds.isValid(rollLength, in: Self.rollLengthRange) else { return false }
        guard FinishBounds.isValid(trimAllowance, in: Self.trimRange) else { return false }
        guard FinishBounds.isValid(patternRepeat, in: Self.repeatRange) else { return false }
        return Self.reserveRange.contains(reserveRolls) && openings.isValid
    }

    public func clamped() -> WallpaperParameters {
        WallpaperParameters(
            rollWidth: FinishBounds.clamped(rollWidth, to: Self.rollWidthRange, fallback: Self.defaultRollWidth),
            rollLength: FinishBounds.clamped(rollLength, to: Self.rollLengthRange, fallback: Self.defaultRollLength),
            trimAllowance: FinishBounds.clamped(trimAllowance, to: Self.trimRange, fallback: Self.defaultTrim),
            patternRepeat: FinishBounds.clamped(patternRepeat, to: Self.repeatRange, fallback: 0),
            match: match,
            reserveRolls: FinishBounds.clamped(reserveRolls, to: Self.reserveRange),
            openings: openings.clamped()
        )
    }
}
