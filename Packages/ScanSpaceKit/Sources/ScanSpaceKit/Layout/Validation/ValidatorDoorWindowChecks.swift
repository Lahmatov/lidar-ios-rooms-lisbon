import Foundation

/// Check groups (b) and (d): door swings, doorways and openings stay free, and tall
/// items keep away from windows.
enum ValidatorDoorWindowChecks {
    // MARK: Doors

    /// Per placement and door (or passable opening) at most one violation: the swing when
    /// the footprint reaches into the leaf's area, else the doorway.
    static func doors(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        let tolerance = context.tolerance
        let radius = context.agentRadius
        var violations: [LayoutViolation] = []
        for entrance in context.entrances {
            let swingZones = ValidatorZones.swingZones(of: entrance)
            let doorwayZones = ValidatorZones.doorwayZones(of: entrance, depth: radius)
            for placement in context.placements {
                if let hit = deepestOverlap(of: placement.footprint, with: swingZones, tolerance: tolerance) {
                    violations.append(
                        ValidatorMessages.doorSwingBlocked(
                            placement, entrance: entrance, distance: hit.distance, zone: hit.zone
                        )
                    )
                } else if let hit = deepestOverlap(of: placement.footprint, with: doorwayZones, tolerance: tolerance) {
                    violations.append(
                        ValidatorMessages.doorwayBlocked(
                            placement, entrance: entrance, distance: hit.distance, depth: radius, zone: hit.zone
                        )
                    )
                }
            }
        }
        return violations
    }

    // MARK: Windows

    /// `windowBlocked` for items taller than the window's blocking height whose
    /// footprint reaches into the zone in front of it.
    static func windows(_ context: LayoutValidatorContext) -> [LayoutViolation] {
        let tolerance = context.tolerance
        var violations: [LayoutViolation] = []
        for window in context.windows {
            let zones = ValidatorZones.windowZones(of: window, context: context)
            guard !zones.isEmpty else { continue }
            let limit = LayoutValidationRules.windowBlockingHeight(for: window.window, settings: context.settings)
            for placement in context.placements where placement.item.heightMeters > limit {
                guard let hit = deepestOverlap(of: placement.footprint, with: zones, tolerance: tolerance) else {
                    continue
                }
                violations.append(
                    ValidatorMessages.windowBlocked(
                        placement, window: window, heightLimit: limit, distance: hit.distance,
                        settings: context.settings, zone: hit.zone
                    )
                )
            }
        }
        return violations
    }

    // MARK: Helpers

    /// The zone the footprint overlaps by more than `tolerance` and how far the item must
    /// move to leave it (the largest such distance over all zones); `nil` when none.
    static func deepestOverlap(
        of footprint: [PlanPoint],
        with zones: [[PlanPoint]],
        tolerance: Double
    ) -> (zone: [PlanPoint], distance: Double)? {
        var best: (zone: [PlanPoint], distance: Double)?
        for zone in zones where ValidatorGeometry.overlapDepth(footprint, zone) > tolerance {
            let distance = ValidatorZones.separationDistance(footprint, zone)
            if let current = best, current.distance >= distance { continue }
            best = (zone, distance)
        }
        return best
    }
}
