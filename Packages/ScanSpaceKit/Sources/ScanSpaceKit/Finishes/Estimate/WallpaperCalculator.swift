import Foundation

/// Wallpaper by the strip method: each wall face is covered with strips of one roll
/// width, and rolls are counted by cutting whole strips out of them, never from metres.
public enum WallpaperCalculator {
    /// The strips of several wall faces. Faces without any area to cover are left out.
    ///
    /// - Throws: `FinishCalculationError`, for the first face that cannot be papered.
    public static func need(faces: [WallFaceMeasurement], parameters: WallpaperParameters) throws -> MaterialNeed {
        try validate(parameters)
        var total = MaterialNeed(unit: .meter, net: 0, waste: 0)
        for face in faces {
            let area = try PackRounding.checked(face.netArea(policy: parameters.openings))
            guard area > PackRounding.tolerance else { continue }
            let strips = try need(area: area, height: face.height, parameters: parameters)
            total = total.adding(strips)
        }
        return withMergedStrips(total)
    }

    /// The strips of one wall face: `area` (after openings) as a wall of `height`.
    public static func need(area: Double, height: Double, parameters: WallpaperParameters) throws -> MaterialNeed {
        try validate(parameters)
        let measuredArea = try PackRounding.checked(area)
        guard measuredArea > PackRounding.tolerance else { return MaterialNeed(unit: .meter, net: 0, waste: 0) }
        let measuredHeight = try PackRounding.checked(height)
        guard measuredHeight > PackRounding.tolerance else { throw FinishCalculationError.invalidMeasurement }

        let cut = try cutLength(height: measuredHeight, parameters: parameters)
        guard cut <= parameters.rollLength + PackRounding.tolerance else {
            throw FinishCalculationError.wallTallerThanRoll(cutLength: cut, rollLength: parameters.rollLength)
        }
        let count = try PackRounding.wholePacks(measuredArea / measuredHeight / parameters.rollWidth)
        guard count > 0 else { return MaterialNeed(unit: .meter, net: 0, waste: 0) }
        return MaterialNeed(
            unit: .meter,
            net: Double(count) * measuredHeight,
            waste: Double(count) * (cut - measuredHeight),
            strips: [WallpaperStripGroup(cutLength: cut, count: count)]
        )
    }

    /// Metres cut per strip: the height plus the trim allowance, rounded up to whole
    /// pattern repeats for a matched pattern.
    ///
    /// ESTIMATE, low confidence: an offset (half-drop) match adds half a repeat on top. No
    /// authoritative formula was found (docs/research/renovation-materials-research.md).
    static func cutLength(height: Double, parameters: WallpaperParameters) throws -> Double {
        let plain = height + parameters.trimAllowance
        let patternRepeat = parameters.patternRepeat
        guard patternRepeat > 0, parameters.match != .free else { return plain }
        let repeats = try PackRounding.wholePacks(plain / patternRepeat)
        let matched = Double(repeats) * patternRepeat
        return parameters.match == .offset ? matched + patternRepeat / 2 : matched
    }

    /// The rolls all strips of the product are cut from, plus the reserve rolls (added
    /// once, and only when anything is needed).
    public static func purchase(for need: MaterialNeed, parameters: WallpaperParameters) throws -> PurchaseQuantity {
        try validate(parameters)
        let rolls = try rollCount(for: need.strips, rollLength: parameters.rollLength)
        let count = rolls > 0 ? rolls + parameters.reserveRolls : 0
        return PackRounding.purchase(.roll, size: parameters.rollLength, count: count)
    }

    static func needAssumptions(_ parameters: WallpaperParameters) -> [String] {
        let width = AssumptionText.number(parameters.rollWidth, digits: 3)
        let length = AssumptionText.number(parameters.rollLength)
        let trimMark = AssumptionText.estimate(if: parameters.trimAllowance == WallpaperParameters.defaultTrim)
        return [
            "Roll: \(width) x \(length) m.",
            "Trim: \(AssumptionText.centimetres(parameters.trimAllowance)) cm per strip\(trimMark).",
            matchAssumption(parameters),
        ]
    }

    static func packAssumptions(_ parameters: WallpaperParameters) -> [String] {
        let length = AssumptionText.number(parameters.rollLength)
        var sentences = ["Rolls are counted by cutting whole strips from rolls of \(length) m."]
        if parameters.reserveRolls > 0 {
            let noun = PackUnit.roll.label(count: parameters.reserveRolls)
            sentences.append("Includes \(parameters.reserveRolls) reserve \(noun).")
        }
        return sentences
    }

    private static func matchAssumption(_ parameters: WallpaperParameters) -> String {
        guard parameters.patternRepeat > 0, parameters.match != .free else { return "No pattern match." }
        let repeatText = "\(AssumptionText.centimetres(parameters.patternRepeat)) cm"
        if parameters.match == .offset {
            return "Offset match: strips are rounded up to the \(repeatText) repeat plus half a repeat (estimate)."
        }
        return "Straight match: strips are rounded up to the \(repeatText) repeat."
    }

    private static func validate(_ parameters: WallpaperParameters) throws {
        guard parameters.isValid else {
            throw FinishCalculationError.invalidParameters("Check the roll size, trim, pattern repeat and reserve.")
        }
    }

    // MARK: - Rolls

    /// `need` with strips of the same cut length in one group, longest first.
    static func withMergedStrips(_ need: MaterialNeed) -> MaterialNeed {
        var counts: [Double: Int] = [:]
        for group in need.strips where group.count > 0 {
            counts[group.cutLength, default: 0] += group.count
        }
        let merged = counts.sorted { $0.key > $1.key }.map { WallpaperStripGroup(cutLength: $0.key, count: $0.value) }
        return MaterialNeed(unit: need.unit, net: need.net, waste: need.waste, strips: merged)
    }

    /// Most different cut lengths one roll count takes. The work grows with the square
    /// of this number, and a damaged or hostile plan can give every wall its own height;
    /// a real job has a handful.
    static let maximumCutLengths = 2_000

    /// Rolls with the same length left on them.
    private struct OpenRolls {
        var remaining: Double
        var count: Int
    }

    /// First-fit decreasing: the longest strips first, each cut from the first opened roll
    /// that still has room, else from a new one. Rolls with the same rest are handled as a
    /// group, so the work depends on the number of different heights, not of strips.
    static func rollCount(for strips: [WallpaperStripGroup], rollLength: Double) throws -> Int {
        let groups = withMergedStrips(MaterialNeed(unit: .meter, net: 0, waste: 0, strips: strips)).strips
        guard groups.count <= maximumCutLengths else { throw FinishCalculationError.invalidMeasurement }
        var opened: [OpenRolls] = []
        for group in groups {
            guard group.cutLength.isFinite, group.cutLength > 0 else { throw FinishCalculationError.invalidMeasurement }
            guard group.cutLength <= rollLength + PackRounding.tolerance else {
                throw FinishCalculationError.wallTallerThanRoll(cutLength: group.cutLength, rollLength: rollLength)
            }
            var left = group.count
            var updated: [OpenRolls] = []
            for rolls in opened {
                updated += try cutting(&left, stripsOf: group.cutLength, from: rolls)
            }
            if left > 0 {
                let fitting = try PackRounding.wholePieces(rollLength / group.cutLength)
                let perRoll = Swift.max(1, fitting)
                let newRolls = OpenRolls(remaining: rollLength, count: (left + perRoll - 1) / perRoll)
                updated += try cutting(&left, stripsOf: group.cutLength, from: newRolls)
            }
            opened = updated
        }
        return opened.reduce(0) { $0 + $1.count }
    }

    /// Cuts up to `left` strips from `rolls`, filling one roll after the other, and returns
    /// the same rolls grouped by what remains on them.
    private static func cutting(
        _ left: inout Int,
        stripsOf cutLength: Double,
        from rolls: OpenRolls
    ) throws -> [OpenRolls] {
        let perRoll = try PackRounding.wholePieces(rolls.remaining / cutLength)
        guard left > 0, perRoll > 0 else { return [rolls] }
        let cut = Swift.min(left, perRoll * rolls.count)
        left -= cut
        let full = cut / perRoll
        let onLastRoll = cut % perRoll
        let touched = full + (onLastRoll > 0 ? 1 : 0)
        let groups = [
            OpenRolls(remaining: Swift.max(0, rolls.remaining - Double(perRoll) * cutLength), count: full),
            OpenRolls(remaining: Swift.max(0, rolls.remaining - Double(onLastRoll) * cutLength), count: touched - full),
            OpenRolls(remaining: rolls.remaining, count: rolls.count - touched),
        ]
        return groups.filter { $0.count > 0 }
    }
}
