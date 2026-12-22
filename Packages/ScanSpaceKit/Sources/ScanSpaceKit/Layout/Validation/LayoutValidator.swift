import Foundation

/// The app's layout validator: checks a furniture layout against the floor plan.
///
/// Pure Swift, no I/O, deterministic: the same input always gives the same report with
/// the same texts. Runs the checks switched on in `input.settings` (normalised first):
///
/// - (a) `roomBounds`: every footprint inside its room's outline (flush is fine, concave
///   rooms supported); `walls`: clear of interior walls and fixed objects; `overlaps`:
///   no two footprints overlap, except an item standing completely on one that may carry it.
/// - (b) `doors`: door swing areas, doorways and passage openings stay free.
/// - (c) `clearance`: gaps between items are closed or at least the walking width;
///   `reachability`: every door and every item's required side can be reached.
/// - (d) `windows`: tall items keep away from windows.
/// - (e) `access`: beds keep their long sides and sofas their front free.
///
/// Scanned objects that are not fixed objects are ignored (the user is re-planning
/// them). Placements with non-finite or non-positive geometry and degenerate plan
/// elements are skipped, never trapped on.
public struct LayoutValidator: LayoutValidating {
    public init() {}

    public func validate(_ input: LayoutValidationInput) -> LayoutValidationReport {
        let context = LayoutValidatorContext(input: input)
        let settings = context.settings
        var violations: [LayoutViolation] = []
        if settings.isEnabled(.roomBounds) {
            violations += ValidatorCollisionChecks.roomBounds(context)
        }
        if settings.isEnabled(.walls) {
            violations += ValidatorCollisionChecks.walls(context)
        }
        if settings.isEnabled(.overlaps) {
            violations += ValidatorCollisionChecks.overlaps(context)
        }
        if settings.isEnabled(.doors) {
            violations += ValidatorDoorWindowChecks.doors(context)
        }
        if settings.isEnabled(.clearance) {
            violations += ValidatorClearanceChecks.clearance(context)
        }
        if settings.isEnabled(.reachability) {
            violations += ValidatorReachabilityCheck.reachability(context)
        }
        if settings.isEnabled(.windows) {
            violations += ValidatorDoorWindowChecks.windows(context)
        }
        if settings.isEnabled(.access) {
            violations += ValidatorAccessChecks.access(context)
        }
        return LayoutValidationReport(violations: violations, placementOrder: input.placementOrder)
    }
}
