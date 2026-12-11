import Foundation
import simd

/// The low-detail version of a procedural model (`ParametricDetailLevel.low`, Phase 7.1).
///
/// Same builder output with fewer parts, so a crowded scene still shows a sofa with a
/// seat, a back and armrests instead of a plain box:
///
/// 1. Only usable parts are kept.
/// 2. Parts whose own box holds less than `minimumVolumeFraction` of the model's box
///    (`ParametricModel.size`) are small parts (handles, knobs, slats) and are dropped.
///    When every part is that small, the largest one stays.
/// 3. The silhouette is kept: for each of the six sides of the box around the usable
///    parts (floor, top, left, right, back, front) the largest kept part that reaches it
///    (within `silhouetteToleranceShare` of the model's size on that axis, within
///    `floorToleranceMeters` for the floor) is always
///    kept; when no kept part reaches it, the part that reaches furthest is kept even if
///    it is small. So something always stands on the floor and the extents stay.
/// 4. With more than `maximumPartCount` parts, the largest of the others fill the
///    remaining places. The original part order (drawing order) is preserved.
/// 5. Rounded boxes become plain boxes (no chamfer). Cylinders, cones and ellipsoids
///    stay round: the renderer lowers their segment counts
///    (`Scene3DRenderSettings.radialSegmentCount(for:)`). Names, colours, material
///    roles, centres, sizes and angles are unchanged.
///
/// Pure, deterministic (ties go to the earlier part) and idempotent: simplifying a
/// simplified model returns it unchanged. A model with at least one usable part never
/// becomes empty; a model without usable parts has nothing to draw and comes back with
/// no parts.
public enum ParametricLowDetailModel {
    /// A side counts as reached when a part ends within this share of the model's size
    /// (on that axis) of the outermost part.
    public static let silhouetteToleranceShare = 0.02
    /// The floor is matched more tightly (metres): a body a centimetre above the floor
    /// would float once its legs are gone.
    public static let floorToleranceMeters = 0.001

    public static func simplified(
        _ model: ParametricModel,
        maximumPartCount: Int = Scene3DRenderSettings.lowDetailMaximumPartCount,
        minimumVolumeFraction: Double = Scene3DRenderSettings.lowDetailMinimumVolumeFraction
    ) -> ParametricModel {
        let usable = model.parts.enumerated()
            .filter { $0.element.isUsable }
            .map { LowDetailCandidate(index: $0.offset, part: $0.element) }
        var result = model
        guard !usable.isEmpty else {
            result.parts = []
            return result
        }
        let limit = Swift.max(maximumPartCount, 1)
        let large = largeParts(of: usable, modelSize: model.size, fraction: minimumVolumeFraction)
        let required = silhouetteParts(usable: usable, large: large, modelSize: model.size, limit: limit)
        let requiredIndices = Set(required.map(\.index))
        let freePlaces = Swift.max(limit - required.count, 0)
        let others: [LowDetailCandidate] = Array(
            large
                .filter { !requiredIndices.contains($0.index) }
                .sorted(by: isLarger)
                .prefix(freePlaces)
        )
        let kept = (required + others).sorted { $0.index < $1.index }
        result.parts = kept.map { squared($0.part) }
        return result
    }

    // MARK: Steps

    /// Usable parts at or above the volume fraction; the largest usable part when none is.
    private static func largeParts(
        of usable: [LowDetailCandidate], modelSize: SIMD3<Double>, fraction: Double
    ) -> [LowDetailCandidate] {
        let modelVolume = volume(of: modelSize)
        let safeFraction = fraction.isFinite ? Swift.max(fraction, 0) : 0
        guard modelVolume.isFinite, modelVolume > 0 else { return usable }
        let minimum: Double = modelVolume * safeFraction
        let kept = usable.filter { $0.volume >= minimum }
        if !kept.isEmpty { return kept }
        return Array(usable.sorted(by: isLarger).prefix(1))
    }

    /// One part per side of the usable parts' box (floor first), without repeats, at most
    /// `limit` of them.
    private static func silhouetteParts(
        usable: [LowDetailCandidate],
        large: [LowDetailCandidate],
        modelSize: SIMD3<Double>,
        limit: Int
    ) -> [LowDetailCandidate] {
        var chosen: [LowDetailCandidate] = []
        var chosenIndices: Set<Int> = []
        for side in LowDetailSide.allCases {
            guard let part = silhouettePart(for: side, usable: usable, large: large, modelSize: modelSize) else {
                continue
            }
            guard !chosenIndices.contains(part.index) else { continue }
            guard chosen.count < limit else { break }
            chosen.append(part)
            chosenIndices.insert(part.index)
        }
        return chosen
    }

    /// The largest large part reaching `side`, else the usable part reaching furthest
    /// towards it (ties: the larger, then the earlier part).
    private static func silhouettePart(
        for side: LowDetailSide,
        usable: [LowDetailCandidate],
        large: [LowDetailCandidate],
        modelSize: SIMD3<Double>
    ) -> LowDetailCandidate? {
        let reaches = usable.map { side.reach(of: $0.part) }
        guard let outermost = reaches.max() else { return nil }
        let axisSize = side.axisSize(of: modelSize)
        let share: Double = axisSize.isFinite ? axisSize * silhouetteToleranceShare : 0
        let sideTolerance: Double = side == .floor ? Swift.min(share, floorToleranceMeters) : share
        let tolerance: Double = Swift.max(sideTolerance, 0)
        let reachingLarge = large.filter { side.reach(of: $0.part) >= outermost - tolerance }
        if let best = reachingLarge.sorted(by: isLarger).first { return best }
        let furthest = usable.sorted { lhs, rhs in
            let lhsReach = side.reach(of: lhs.part)
            let rhsReach = side.reach(of: rhs.part)
            if lhsReach != rhsReach { return lhsReach > rhsReach }
            return isLarger(lhs, rhs)
        }
        return furthest.first
    }

    // MARK: Helpers

    /// Larger volume first; ties go to the earlier part.
    private static func isLarger(_ lhs: LowDetailCandidate, _ rhs: LowDetailCandidate) -> Bool {
        if lhs.volume != rhs.volume { return lhs.volume > rhs.volume }
        return lhs.index < rhs.index
    }

    /// The part with square edges.
    private static func squared(_ part: ParametricPart) -> ParametricPart {
        guard case .roundedBox = part.primitive else { return part }
        var copy = part
        copy.primitive = .box
        return copy
    }

    static func volume(of size: SIMD3<Double>) -> Double {
        abs(size.x * size.y * size.z)
    }
}

/// A usable part with its position in the model.
private struct LowDetailCandidate {
    let index: Int
    let part: ParametricPart
    let volume: Double

    init(index: Int, part: ParametricPart) {
        self.index = index
        self.part = part
        let size = part.size
        let product: Double = size.x * size.y * size.z
        volume = product.isFinite ? abs(product) : 0
    }
}

/// The six sides of a model's box, the floor first (it matters most).
private enum LowDetailSide: CaseIterable {
    case floor, top, left, right, back, front

    /// How far `part` reaches towards the side (larger is further out).
    func reach(of part: ParametricPart) -> Double {
        let half = part.axisAlignedHalfExtents
        let center = part.center
        switch self {
        case .floor: return -(center.y - half.y)
        case .top: return center.y + half.y
        case .left: return -(center.x - half.x)
        case .right: return center.x + half.x
        case .back: return -(center.z - half.z)
        case .front: return center.z + half.z
        }
    }

    func axisSize(of size: SIMD3<Double>) -> Double {
        switch self {
        case .floor, .top: abs(size.y)
        case .left, .right: abs(size.x)
        case .back, .front: abs(size.z)
        }
    }
}
