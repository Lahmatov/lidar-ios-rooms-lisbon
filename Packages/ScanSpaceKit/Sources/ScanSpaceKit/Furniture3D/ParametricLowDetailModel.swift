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
/// 3. The model keeps standing: of the usable parts that touch the floor (within
///    `floorToleranceMeters` of the lowest one), the one reaching furthest into each of
///    the four floor corners is always kept, however small it is. A sofa's legs are about
///    0.015 % of its box and would all be dropped by step 2. One part that covers the
///    whole footprint (a plinth, a rug) counts for all four corners.
/// 4. The silhouette is kept: for each of the other five sides of the box around the
///    usable parts (top, left, right, back, front) the largest kept part that reaches it
///    (within `silhouetteToleranceShare` of the model's size on that axis) is always
///    kept; when no kept part reaches it, the part that reaches furthest is kept even if
///    it is small. So the extents stay.
/// 5. With more than `maximumPartCount` parts, the largest of the others fill the
///    remaining places. The original part order (drawing order) is preserved.
/// 6. Rounded boxes become plain boxes (no chamfer). Cylinders, cones and ellipsoids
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
    /// A part stands on the floor when its bottom is within this distance (metres) of the
    /// lowest part: a body a centimetre above the floor would float once its legs are gone.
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
        let supports = floorSupports(usable: usable, modelSize: model.size)
        let sides = silhouetteParts(usable: usable, large: large, modelSize: model.size)
        let required = Array(withoutRepeats(supports + sides).prefix(limit))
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

    /// For each corner of the footprint, the part standing on the floor that reaches
    /// furthest into it (ties: the larger, then the earlier part). May repeat a part.
    private static func floorSupports(
        usable: [LowDetailCandidate], modelSize: SIMD3<Double>
    ) -> [LowDetailCandidate] {
        let bottoms = usable.map(\.bottom)
        guard let lowest = bottoms.min() else { return [] }
        let standing = usable.filter { $0.bottom <= lowest + floorToleranceMeters }
        return FloorCorner.all.compactMap { corner in
            let ranked = standing.sorted { lhs, rhs in
                let lhsReach = corner.reach(of: lhs.part, modelSize: modelSize)
                let rhsReach = corner.reach(of: rhs.part, modelSize: modelSize)
                if lhsReach != rhsReach { return lhsReach > rhsReach }
                return isLarger(lhs, rhs)
            }
            return ranked.first
        }
    }

    /// One part per side of the usable parts' box. May repeat a part.
    private static func silhouetteParts(
        usable: [LowDetailCandidate],
        large: [LowDetailCandidate],
        modelSize: SIMD3<Double>
    ) -> [LowDetailCandidate] {
        LowDetailSide.allCases.compactMap { side in
            silhouettePart(for: side, usable: usable, large: large, modelSize: modelSize)
        }
    }

    /// The first occurrence of every part, in order.
    private static func withoutRepeats(_ candidates: [LowDetailCandidate]) -> [LowDetailCandidate] {
        var seen: Set<Int> = []
        return candidates.filter { seen.insert($0.index).inserted }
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
        let tolerance: Double = Swift.max(share, 0)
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
    /// Height of the lowest point of the part's box.
    let bottom: Double

    init(index: Int, part: ParametricPart) {
        self.index = index
        self.part = part
        let size = part.size
        let product: Double = size.x * size.y * size.z
        volume = product.isFinite ? abs(product) : 0
        bottom = part.center.y - part.axisAlignedHalfExtents.y
    }
}

/// A corner of the model's footprint: the signs of its X and Z.
private struct FloorCorner {
    let x: Double
    let z: Double

    static let all: [FloorCorner] = [
        FloorCorner(x: -1, z: -1), FloorCorner(x: 1, z: -1), FloorCorner(x: 1, z: 1), FloorCorner(x: -1, z: 1),
    ]

    /// How far `part`'s box reaches into the corner, as a share of the model's width plus
    /// a share of its depth (so a long sofa's depth counts as much as its width).
    func reach(of part: ParametricPart, modelSize: SIMD3<Double>) -> Double {
        let half = part.axisAlignedHalfExtents
        let alongX: Double = x * part.center.x + half.x
        let alongZ: Double = z * part.center.z + half.z
        return share(alongX, of: modelSize.x) + share(alongZ, of: modelSize.z)
    }

    private func share(_ distance: Double, of side: Double) -> Double {
        let length: Double = abs(side)
        guard length.isFinite, length > 0 else { return distance }
        return distance / length
    }
}

/// The sides of a model's box above the floor (`FloorCorner` looks after the floor).
private enum LowDetailSide: CaseIterable {
    case top, left, right, back, front

    /// How far `part` reaches towards the side (larger is further out).
    func reach(of part: ParametricPart) -> Double {
        let half = part.axisAlignedHalfExtents
        let center = part.center
        switch self {
        case .top: return center.y + half.y
        case .left: return -(center.x - half.x)
        case .right: return center.x + half.x
        case .back: return -(center.z - half.z)
        case .front: return center.z + half.z
        }
    }

    func axisSize(of size: SIMD3<Double>) -> Double {
        switch self {
        case .top: abs(size.y)
        case .left, .right: abs(size.x)
        case .back, .front: abs(size.z)
        }
    }
}
