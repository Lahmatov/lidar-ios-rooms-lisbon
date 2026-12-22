import Foundation
import simd

// Small helpers that keep the procedural builders short and every part inside the item's
// box. All proportions are `min(ideal, share × dimension)`, so a 1 cm item and a 10 m item
// both give positive sizes, and every part factory clamps the result into the box as a
// last safety net (a builder bug then shows as a squashed part, never as a part that
// pokes out of the footprint the layout maths uses).

/// The component part of a part's name (`<component>` or `<component>.<n>`). The names are
/// a stable API: the 2D plan symbol builder reads them.
enum ParametricComponent: String, CaseIterable, Sendable {
    case body, base, seat, seatCushion, backCushion, back, armrest, chaise, leg, frame
    case mattress, headboard, footboard, pillow, duvet, rail, top, shelf, sidePanel, backPanel
    case door, drawer, handle, plinth, screen, stand, pole, shade, pot, foliage
    case trunk, slab, basin, knob

    /// `component` for `nil`, `component.<number>` otherwise (numbers start at 1).
    func partName(number: Int?) -> String {
        guard let number else { return rawValue }
        return "\(rawValue).\(number)"
    }
}

/// An interval along one axis whose ends are always ordered (unlike `ClosedRange`, it
/// never traps on reversed bounds).
struct ParametricSpan: Hashable, Sendable {
    let lower: Double
    let upper: Double

    init(from start: Double, to end: Double) {
        lower = Swift.min(start, end)
        upper = Swift.max(start, end)
    }

    init(start: Double, length: Double) {
        self.init(from: start, to: start + length)
    }

    init(center: Double, length: Double) {
        let half: Double = length / 2
        self.init(from: center - half, to: center + half)
    }

    var length: Double { upper - lower }
    var center: Double { (lower + upper) / 2 }

    func offset(by amount: Double) -> ParametricSpan {
        ParametricSpan(from: lower + amount, to: upper + amount)
    }

    /// Shrunk by `amount` at both ends; never by more than 45 % of the length per end, so
    /// the span keeps a positive length.
    func inset(by amount: Double) -> ParametricSpan {
        let limit: Double = length * ParametricPartKit.maximumInsetShare
        let safe: Double = Swift.min(Swift.max(amount, 0), limit)
        return ParametricSpan(from: lower + safe, to: upper - safe)
    }
}

/// The item's box while a builder runs (front on +Z), plus its name's words.
struct ParametricBuildContext: Sendable {
    /// Along X (metres).
    let width: Double
    /// Along Y (metres).
    let height: Double
    /// Along Z (metres); the front is at `+depth / 2`.
    let depth: Double
    /// `ParametricKindClassifier.searchableText(name)`.
    let searchableName: String

    init(size: SIMD3<Double>, name: String) {
        width = size.x
        height = size.y
        depth = size.z
        searchableName = ParametricKindClassifier.searchableText(name)
    }

    var halfWidth: Double { width / 2 }
    var halfDepth: Double { depth / 2 }
    var size: SIMD3<Double> { SIMD3<Double>(width, height, depth) }
    /// The whole width, `-width/2 ... width/2`.
    var xSpan: ParametricSpan { ParametricSpan(center: 0, length: width) }
    /// The whole height, `0 ... height`.
    var ySpan: ParametricSpan { ParametricSpan(from: 0, to: height) }
    /// The whole depth, `-depth/2 ... depth/2`.
    var zSpan: ParametricSpan { ParametricSpan(center: 0, length: depth) }
    /// The smaller of width and depth.
    var footprintSide: Double { Swift.min(width, depth) }

    /// `ParametricPartKit.clampedLength`.
    func length(_ ideal: Double, maxShare: Double, of dimension: Double) -> Double {
        ParametricPartKit.clampedLength(ideal, maxShare: maxShare, of: dimension)
    }

    func mentions(_ keywords: [String]) -> Bool {
        ParametricKindClassifier.text(searchableName, mentions: keywords)
    }

    /// A part spanning the given intervals, clamped into the box.
    func part(
        _ component: ParametricComponent,
        _ primitive: ParametricPrimitive,
        _ role: ParametricMaterialRole,
        x: ParametricSpan,
        y: ParametricSpan,
        z: ParametricSpan,
        number: Int? = nil,
        pitch: Double = 0,
        yaw: Double = 0
    ) -> ParametricPart {
        part(
            component, primitive, role,
            center: SIMD3<Double>(x.center, y.center, z.center),
            size: SIMD3<Double>(x.length, y.length, z.length),
            number: number, pitch: pitch, yaw: yaw
        )
    }

    /// A part with the given centre and size, clamped into the box. A tilted or turned
    /// part that cannot fit loses its angles first.
    func part(
        _ component: ParametricComponent,
        _ primitive: ParametricPrimitive,
        _ role: ParametricMaterialRole,
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        number: Int? = nil,
        pitch: Double = 0,
        yaw: Double = 0
    ) -> ParametricPart {
        let raw = ParametricPart(
            name: component.partName(number: number),
            primitive: primitive,
            role: role,
            center: center,
            size: ParametricPartKit.sanitizedSize(size),
            pitchRadians: pitch.isFinite ? pitch : 0,
            yawRadians: yaw.isFinite ? yaw : 0
        )
        return ParametricPartKit.clamped(raw, into: self.size)
    }
}

/// Shared numeric helpers of the builders.
enum ParametricPartKit {
    /// Smallest side a part is given (a tenth of a millimetre).
    static let minimumPartSide: Double = 0.0001
    /// `ParametricSpan.inset(by:)` keeps at least 10 % of the span.
    static let maximumInsetShare: Double = 0.45
    /// `evenSlots` lets the gaps take at most half of the length.
    static let maximumGapShare: Double = 0.5

    /// `min(ideal, maxShare × dimension)`, never below `minimumPartSide`, never NaN.
    static func clampedLength(_ ideal: Double, maxShare: Double, of dimension: Double) -> Double {
        let share: Double = maxShare * dimension
        let candidates: [Double] = [ideal, share].filter { $0.isFinite && $0 > 0 }
        guard let smallest = candidates.min() else { return minimumPartSide }
        return Swift.max(smallest, minimumPartSide)
    }

    /// `length / ideal` rounded with `rounding` and clamped to `range`, safe for huge,
    /// infinite and NaN input (`Int(_:)` would trap on those).
    static func count(
        for length: Double,
        per ideal: Double,
        in range: ClosedRange<Int>,
        rounding: FloatingPointRoundingRule = .toNearestOrAwayFromZero
    ) -> Int {
        let ratio: Double = length / ideal
        if ratio.isNaN { return range.lowerBound }
        let lower = Double(range.lowerBound)
        let upper = Double(range.upperBound)
        let clamped: Double = Swift.min(Swift.max(ratio.rounded(rounding), lower), upper)
        return Int(clamped)
    }

    /// `count` equal slots along `0 ... length` separated by `gap`. The gap shrinks when
    /// the gaps would take more than half of the length; `count` below 1 gives one slot.
    static func evenSlots(count: Int, along length: Double, gap: Double) -> [ParametricSpan] {
        let slotCount = Swift.max(count, 1)
        guard slotCount > 1 else { return [ParametricSpan(from: 0, to: length)] }
        let gapCount = Double(slotCount - 1)
        let gapLimit: Double = length * maximumGapShare / gapCount
        let safeGap: Double = Swift.min(Swift.max(gap, 0), gapLimit)
        let totalGaps: Double = safeGap * gapCount
        let slotLength: Double = (length - totalGaps) / Double(slotCount)
        return (0..<slotCount).map { index in
            let step: Double = slotLength + safeGap
            let start: Double = Double(index) * step
            return ParametricSpan(start: start, length: slotLength)
        }
    }

    /// `evenSlots` placed on `span`.
    static func evenSlots(count: Int, in span: ParametricSpan, gap: Double) -> [ParametricSpan] {
        evenSlots(count: count, along: span.length, gap: gap).map { $0.offset(by: span.lower) }
    }

    /// Positive, finite sides.
    static func sanitizedSize(_ size: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3<Double>(sanitizedSide(size.x), sanitizedSide(size.y), sanitizedSide(size.z))
    }

    private static func sanitizedSide(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return minimumPartSide }
        return Swift.max(value, minimumPartSide)
    }

    /// `part` moved (and if needed shrunk, or untilted) so its axis-aligned box lies in
    /// `x ∈ ±box.x/2`, `y ∈ 0...box.y`, `z ∈ ±box.z/2`.
    static func clamped(_ part: ParametricPart, into box: SIMD3<Double>) -> ParametricPart {
        var result = part
        if !fits(result.axisAlignedHalfExtents, in: box) {
            result.pitchRadians = 0
            result.yawRadians = 0
        }
        if !fits(result.axisAlignedHalfExtents, in: box) {
            let fitted = SIMD3<Double>(
                Swift.min(result.size.x, box.x),
                Swift.min(result.size.y, box.y),
                Swift.min(result.size.z, box.z)
            )
            result.size = fitted
        }
        let half = result.axisAlignedHalfExtents
        let halfWidth: Double = box.x / 2
        let halfDepth: Double = box.z / 2
        let centerX: Double = clamp(result.center.x, lower: half.x - halfWidth, upper: halfWidth - half.x)
        let centerY: Double = clamp(result.center.y, lower: half.y, upper: box.y - half.y)
        let centerZ: Double = clamp(result.center.z, lower: half.z - halfDepth, upper: halfDepth - half.z)
        result.center = SIMD3<Double>(centerX, centerY, centerZ)
        return result
    }

    private static func fits(_ half: SIMD3<Double>, in box: SIMD3<Double>) -> Bool {
        let fullX: Double = half.x * 2
        let fullY: Double = half.y * 2
        let fullZ: Double = half.z * 2
        return fullX <= box.x && fullY <= box.y && fullZ <= box.z
    }

    private static func clamp(_ value: Double, lower: Double, upper: Double) -> Double {
        guard value.isFinite else { return (lower + upper) / 2 }
        guard lower <= upper else { return (lower + upper) / 2 }
        return Swift.min(Swift.max(value, lower), upper)
    }
}
