import SwiftUI
import ScanSpaceKit

/// What the Edit Plan mode draws over the plan between gestures: a light line along every
/// wall that can be picked, every wall's length with a lock mark for locked ones, and the
/// selection with its corner handles. An `Equatable` view over plain values: it is drawn
/// once per finished edit or selection, never on a drag tick.
struct PlanEditStaticLayer: View, Equatable {
    let plan: FloorPlan
    let dimensions: [PlanEditDimension]
    /// `nil` while something is dragged: the live layer draws the selection then.
    let selection: PlanEditSelection?
    let movingEnd: PlanWallEnd
    let labelGap: Double
    let transform: PlanLayout.ViewTransform

    nonisolated static func == (lhs: PlanEditStaticLayer, rhs: PlanEditStaticLayer) -> Bool {
        lhs.selection == rhs.selection
            && lhs.movingEnd == rhs.movingEnd
            && lhs.labelGap == rhs.labelGap
            && lhs.transform == rhs.transform
            && lhs.dimensions == rhs.dimensions
            && lhs.plan == rhs.plan
    }

    var body: some View {
        let plan = self.plan
        let dimensions = self.dimensions
        let selection = self.selection
        let movingEnd = self.movingEnd
        let gap = labelGap
        let transform = self.transform
        Canvas { context, _ in
            for wall in plan.walls {
                context.stroke(
                    PlanEditDrawing.line(from: transform.viewPoint(wall.start), to: transform.viewPoint(wall.end)),
                    with: .color(PlanEditDrawing.Style.paper),
                    lineWidth: PlanEditDrawing.Style.thinLine
                )
            }
            let lookup = PlanEditWallLookup(plan: plan)
            for dimension in dimensions {
                let wall = lookup.wall(from: dimension.start, to: dimension.end)
                let placement = PlanEditShapes.labelPlacement(
                    from: dimension.start, to: dimension.end, wall: wall, in: plan, gap: gap, transform: transform
                )
                guard let placement else { continue }
                PlanEditDrawing.drawDimension(
                    dimension, at: placement, isSelected: Self.isSelected(wall, by: selection), in: context
                )
            }
            if let selection {
                PlanEditDrawing.drawSelection(
                    selection, in: plan, movingEnd: movingEnd, transform: transform, context: context
                )
            }
        }
        .accessibilityHidden(true)
    }

    nonisolated static func isSelected(_ wall: FloorPlan.Wall?, by selection: PlanEditSelection?) -> Bool {
        guard let wall, let selection else { return false }
        switch selection {
        case .wall(let wallID), .corner(let wallID, _): return wallID == wall.id
        case .feature: return false
        }
    }
}

/// Hands the static layer the committed values. Reads whether something is dragged, never
/// where it is, so it runs again only when a gesture starts or ends.
struct PlanEditStaticHost: View {
    let model: PlanEditorViewModel
    let transform: PlanLayout.ViewTransform

    // The same gap as the plan's own labels (`FloorPlan2DView`), so the chips line up.
    @ScaledMetric(relativeTo: .caption2) private var labelGap = PlanLayout.dimensionLabelGap

    var body: some View {
        PlanEditStaticLayer(
            plan: model.state.plan,
            dimensions: model.dimensions,
            selection: model.interaction.isGestureActive ? nil : model.selection,
            movingEnd: model.movingEnd,
            labelGap: labelGap,
            transform: transform
        )
        .equatable()
    }
}

// MARK: - Before and after

/// The marks of the before/after view. On the scanned plan, demolished walls get a dashed
/// frame, a cross and the word; on the edited plan, new walls are hatched and get the
/// word. Never colour alone. Redrawn only when the changes or the shown plan change.
struct PlanChangeMarksLayer: View, Equatable {
    enum Mark: Equatable, Sendable {
        case demolished
        case new

        var word: String {
            switch self {
            case .demolished: PlanEditText.demolishedLabel
            case .new: PlanEditText.newLabel
            }
        }
    }

    let mark: Mark
    let walls: [FloorPlan.Wall]
    /// The plan that is shown.
    let plan: FloorPlan
    let labelGap: Double
    let transform: PlanLayout.ViewTransform

    nonisolated static func == (lhs: PlanChangeMarksLayer, rhs: PlanChangeMarksLayer) -> Bool {
        lhs.mark == rhs.mark
            && lhs.labelGap == rhs.labelGap
            && lhs.transform == rhs.transform
            && lhs.walls == rhs.walls
            && lhs.plan == rhs.plan
    }

    var body: some View {
        let mark = self.mark
        let walls = self.walls
        let plan = self.plan
        let gap = labelGap
        let transform = self.transform
        Canvas { context, _ in
            for wall in walls {
                let band = PlanEditShapes.band(
                    from: wall.start, to: wall.end, thickness: wall.thickness,
                    minimumWidth: PlanEditShapes.minimumMarkWidth, transform: transform
                )
                Self.draw(mark, band: band, center: transform.viewPoint(wall.midpoint), in: context)
                let placement = PlanEditShapes.labelPlacement(
                    from: wall.start, to: wall.end, wall: wall, in: plan, gap: gap, isInside: true,
                    transform: transform
                )
                if let placement {
                    PlanEditDrawing.drawWord(mark.word, at: placement.anchor, angle: placement.angle, in: context)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// One marked wall; also the sample in the legend.
    nonisolated static func draw(_ mark: Mark, band: [CGPoint], center: CGPoint, in context: GraphicsContext) {
        let outline = PlanEditDrawing.polygon(band)
        context.fill(outline, with: .color(PlanEditDrawing.Style.paper))
        switch mark {
        case .demolished:
            context.stroke(
                outline,
                with: .color(PlanEditDrawing.Style.demolished),
                style: StrokeStyle(lineWidth: PlanEditDrawing.Style.line, dash: PlanEditDrawing.Style.dash)
            )
            context.stroke(
                PlanEditDrawing.path(PlanEditShapes.cross(at: center, side: PlanEditDrawing.Style.crossSide)),
                with: .color(PlanEditDrawing.Style.demolished),
                lineWidth: PlanEditDrawing.Style.thickLine
            )
        case .new:
            context.stroke(
                PlanEditDrawing.path(PlanEditShapes.hatch(across: band, spacing: PlanEditDrawing.Style.hatchSpacing)),
                with: .color(PlanEditDrawing.Style.accent),
                lineWidth: PlanEditDrawing.Style.thinLine
            )
            context.stroke(outline, with: .color(PlanEditDrawing.Style.accent), lineWidth: PlanEditDrawing.Style.line)
        }
    }
}

/// Picks the marks for the plan that is shown. Draws nothing without wall works.
struct PlanChangeMarksHost: View {
    let model: PlanEditorViewModel
    let transform: PlanLayout.ViewTransform

    @ScaledMetric(relativeTo: .caption2) private var labelGap = PlanLayout.dimensionLabelGap

    var body: some View {
        let showsScan = model.isShowingScan
        let walls = showsScan ? model.changes.demolishedWalls : model.changes.newWalls
        if !walls.isEmpty {
            PlanChangeMarksLayer(
                mark: showsScan ? .demolished : .new,
                walls: walls,
                plan: model.displayedPlan,
                labelGap: labelGap,
                transform: transform
            )
            .equatable()
        }
    }
}

extension PlanEditorViewModel {
    /// The before/after switch is on "Scanned" and there is something to compare. After
    /// "Reset to scan" the switch is gone, so it no longer counts.
    var isShowingScan: Bool { showsScannedPlan && isChangedFromScan }
}
