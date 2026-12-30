import Foundation

// Doors, windows and openings after an edit: each one still fits into its wall, and an
// edited one does not overlap another one. Checked here for every operation, so neither
// `PlanWallEditor` (a wall that shrinks under its door) nor `PlanFeatureEditor` needs a
// check of its own.
extension PlanEditInvariants {
    /// How far (metres) a feature may reach beyond its wall's ends, lie off its line or
    /// rise above it: the tolerance `FloorPlanValidator` uses by default.
    static let featureFitTolerance: Double = 0.02

    /// - Returns: `nil` when the features of `after` are placed soundly, else why not.
    ///
    /// A feature that already did not fit before the edit (a scan can come with one) and
    /// was not touched by a feature operation does not block the edit.
    static func featureFailure(
        before: FloorPlan,
        after: FloorPlan,
        operation: PlanEditOperation
    ) -> PlanEditFailure? {
        let oldFeatures = Dictionary(
            before.wallFeatures.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let editedByOperation = editedFeatureID(of: operation)
        let features = after.wallFeatures
        for feature in features {
            guard let wallID = feature.wallID, let wall = after.wall(id: wallID) else { continue }
            let old = oldFeatures[feature.id]
            let isEdited = feature.id == editedByOperation || old == nil
            let moved = old != feature || before.wall(id: wallID) != wall
            guard isEdited || moved else { continue }

            if !fits(feature, into: wall) {
                var fittedBefore = false
                if let old, let oldWall = before.wall(id: wallID) {
                    fittedBefore = fits(old, into: oldWall)
                }
                if isEdited || fittedBefore {
                    return .featureDoesNotFit(
                        featureName: PlanElementNaming.featureName(feature.kind),
                        wallID: wallID,
                        wallName: PlanElementNaming.wallName(wallID, in: after)
                    )
                }
            }
            if isEdited, overlapsAnother(feature, on: wall, among: features, in: after) {
                return .featuresOverlap(wallID: wallID, wallName: PlanElementNaming.wallName(wallID, in: after))
            }
        }
        return nil
    }

    /// The feature a feature operation adds or changes.
    private static func editedFeatureID(of operation: PlanEditOperation) -> UUID? {
        guard case .feature(let featureOperation) = operation else { return nil }
        switch featureOperation {
        case .add(_, let id, _, _, _, _, _): return id
        case .move(let ref, _): return ref.id
        case .resize(let ref, _, _): return ref.id
        case .setHeight(let ref, _): return ref.id
        case .setSillHeight(let ref, _): return ref.id
        case .delete: return nil
        case .flipDoorSwing: return nil
        }
    }

    /// Whether the feature lies on the wall's line, between its ends and below its top.
    static func fits(_ feature: FloorPlan.WallFeature, into wall: FloorPlan.Wall) -> Bool {
        let tolerance = featureFitTolerance
        let extent = PlanEditGeometry.extent(of: feature, on: wall)
        guard extent.lower >= -tolerance, extent.upper <= wall.length + tolerance else { return false }
        guard abs(PlanEditGeometry.signedDistance(of: feature.start, from: wall)) <= tolerance,
              abs(PlanEditGeometry.signedDistance(of: feature.end, from: wall)) <= tolerance
        else { return false }
        return feature.sillHeight + feature.height <= wall.height + tolerance
    }

    /// Whether `feature` shares a stretch of a wall, at the same heights, with another
    /// feature. Features of the other copy of a partition stored as two walls count too.
    private static func overlapsAnother(
        _ feature: FloorPlan.WallFeature,
        on wall: FloorPlan.Wall,
        among features: [FloorPlan.WallFeature],
        in plan: FloorPlan
    ) -> Bool {
        let cutWallIDs = Set(plan.wallsCut(by: feature, wallID: feature.wallID).map(\.id))
        let extent = PlanEditGeometry.extent(of: feature, on: wall)
        let bottom = feature.sillHeight
        let top = feature.sillHeight + feature.height
        for other in features where other.id != feature.id {
            guard let otherWallID = other.wallID else { continue }
            let sharesWall = cutWallIDs.contains(otherWallID)
                || plan.wallsCut(by: other, wallID: otherWallID).contains { cutWallIDs.contains($0.id) }
            guard sharesWall else { continue }
            let otherTop = other.sillHeight + other.height
            let sharedHeight: Double = Swift.min(top, otherTop) - Swift.max(bottom, other.sillHeight)
            guard sharedHeight > 1e-6 else { continue }
            if extent.overlaps(PlanEditGeometry.extent(of: other, on: wall)) { return true }
        }
        return false
    }
}
