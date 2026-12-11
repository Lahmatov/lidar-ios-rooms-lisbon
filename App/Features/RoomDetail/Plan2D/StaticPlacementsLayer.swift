import SwiftUI
import ScanSpaceKit

/// The placed items that are not moving, drawn once per commit. It is an `Equatable`
/// view over plain values and never reads `LayoutInteractionState`, so drag ticks do not
/// redraw it; `StaticPlacementsHost` hands it the id of the item that is moving right now.
struct StaticPlacementsLayer: View, Equatable {
    let placements: [ResolvedPlacement]
    /// The item drawn by the live layer instead.
    let excludedID: UUID?
    let selectedID: UUID?
    /// Items with a problem in the last validation: they get a quiet warning badge.
    let violatingIDs: Set<UUID>
    let transform: PlanLayout.ViewTransform
    /// Derived data, not part of the comparison.
    let symbolCache: PlanSymbolCache

    nonisolated static func == (lhs: StaticPlacementsLayer, rhs: StaticPlacementsLayer) -> Bool {
        lhs.excludedID == rhs.excludedID
            && lhs.selectedID == rhs.selectedID
            && lhs.transform == rhs.transform
            && lhs.violatingIDs == rhs.violatingIDs
            && lhs.placements == rhs.placements
    }

    var body: some View {
        let shown = placements.filter { $0.id != excludedID }
        let shapes = LayoutPlanOverlay.shapes(for: shown, transform: transform, selectedID: selectedID)
        let symbols = symbolCache.symbols(for: shapes)
        let scale = transform.scale
        let violating = violatingIDs
        Canvas { context, _ in
            for shape in shapes {
                let symbol = shape.parametric.flatMap { symbols[$0] }
                PlacementItemRenderer.draw(shape, symbol: symbol, scale: scale, in: context)
                if violating.contains(shape.id) {
                    PlacementItemRenderer.drawBadge(shape, in: context)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Reads the id of the item being moved (`activePlacementID`: it changes when a gesture
/// starts or ends, never on a tick, unlike `livePose`) and passes it to the equatable
/// layer. Kept tiny. A drag tick does not re-evaluate it; `LivePlacementLayer` is the only
/// view that reads `livePose` and `feedback`.
struct StaticPlacementsHost: View {
    let viewModel: LayoutEditorViewModel
    let transform: PlanLayout.ViewTransform
    let symbolCache: PlanSymbolCache

    var body: some View {
        StaticPlacementsLayer(
            placements: viewModel.overlayPlacements,
            excludedID: viewModel.interaction.activePlacementID,
            selectedID: viewModel.selectedPlacementID,
            violatingIDs: viewModel.violatingPlacementIDs,
            transform: transform,
            symbolCache: symbolCache
        )
        .equatable()
    }
}
