import SwiftUI
import ScanSpaceKit

/// The moving item and everything around it while a drag or rotation runs: the item at
/// its live pose, snap guides, distances to the walls and the collision highlight. The
/// only plan layer that reads `LayoutInteractionState`; it draws nothing when no gesture
/// runs. No animation: the item follows the finger.
///
/// Phase 7: this is the only view whose `body` runs per drag tick (with the tiny
/// `StaticPlacementsHost`, whose equatable layer compares unchanged arrays by buffer
/// identity and is not redrawn). The distance texts come from `PlanDimensionTextMemo`,
/// formatted once per display step, not once per label per tick; haptics fire once per
/// event (`PlanFeedbackHaptics`), never per tick.
struct LivePlacementLayer: View {
    let viewModel: LayoutEditorViewModel
    let transform: PlanLayout.ViewTransform
    let symbolCache: PlanSymbolCache

    @Environment(\.locale) private var locale
    @State private var haptics = PlanHapticTicker()
    @State private var dimensionTexts = PlanDimensionTextMemo()

    var body: some View {
        let interaction = viewModel.interaction
        let feedback = interaction.feedback
        let moving = viewModel.liveResolvedPlacement
        let selectedID = viewModel.selectedPlacementID
        let movingShapes = moving.map {
            LayoutPlanOverlay.shapes(for: [$0], transform: transform, selectedID: selectedID)
        } ?? []
        let collisionShapes = Self.collisionShapes(
            feedback: feedback,
            movingShapes: movingShapes,
            others: moving == nil ? [] : viewModel.overlayPlacements,
            transform: transform
        )
        let symbols = symbolCache.symbols(for: movingShapes)
        let scene = LivePlanScene(
            movingShapes: movingShapes,
            symbols: symbols,
            collisionShapes: collisionShapes,
            guides: feedback.guides,
            dimensions: dimensionLabels(feedback.dimensions),
            transform: transform
        )
        Canvas { context, _ in
            scene.draw(in: context)
        }
        .transaction { $0.animation = nil }
        .accessibilityHidden(true)
        .onChange(of: feedback) { old, new in
            if PlanFeedbackHaptics.shouldTick(from: old, to: new) { haptics.tick() }
        }
        .onChange(of: interaction.isActive) { _, active in
            if active { haptics.prepare() }
        }
    }

    /// The distance labels with their texts, or none when distances are switched off.
    private func dimensionLabels(_ labels: [PlanDimensionLabel]) -> [LiveDimensionLabel] {
        guard viewModel.snapSettings.showsDimensions, !labels.isEmpty else { return [] }
        let unit = viewModel.lengthUnit
        return labels.map { label in
            LiveDimensionLabel(
                label: label,
                text: dimensionTexts.text(forMeters: label.distanceMeters, unit: unit, locale: locale)
            )
        }
    }

    /// Shapes of every colliding item: the moving one at its live pose, the others at
    /// their committed pose.
    private static func collisionShapes(
        feedback: LayoutDragFeedback,
        movingShapes: [PlacementShape],
        others: [ResolvedPlacement],
        transform: PlanLayout.ViewTransform
    ) -> [PlacementShape] {
        guard !feedback.collidingPlacementIDs.isEmpty else { return [] }
        let movingIDs = Set(movingShapes.map(\.id))
        let live = movingShapes.filter { feedback.collidingPlacementIDs.contains($0.id) }
        let resting = others.filter {
            feedback.collidingPlacementIDs.contains($0.id) && !movingIDs.contains($0.id)
        }
        return live + LayoutPlanOverlay.shapes(for: resting, transform: transform)
    }
}

/// One distance label with its text, prepared before the canvas draws.
private struct LiveDimensionLabel {
    let label: PlanDimensionLabel
    let text: String
}

/// Everything the live canvas draws for one tick, as plain values.
private struct LivePlanScene {
    let movingShapes: [PlacementShape]
    let symbols: [ParametricModelRequest: PlanSymbol]
    let collisionShapes: [PlacementShape]
    let guides: [SnapGuide]
    /// Empty when distances are switched off.
    let dimensions: [LiveDimensionLabel]
    let transform: PlanLayout.ViewTransform

    private enum Style {
        static let guideWidth: CGFloat = 1.5
        static let guideDash: [CGFloat] = [6, 4]
        static let dimensionWidth: CGFloat = 1
        static let tickLength: CGFloat = 4
        static let textPadding: CGFloat = 4
        static let chipInset: CGFloat = 3
        static let collisionWidth: CGFloat = 3
        static let measureSize = CGSize(width: 10_000, height: 10_000)
        static let guideColor = Color.accentColor
        static let dimensionColor = Color(uiColor: .label)
        /// Opaque white with square corners, like every label chip on the plan.
        static let chip = RetroColor.window
    }

    func draw(in context: GraphicsContext) {
        for shape in movingShapes {
            let symbol = shape.parametric.flatMap { symbols[$0] }
            PlacementItemRenderer.draw(shape, symbol: symbol, scale: transform.scale, in: context)
        }
        for shape in collisionShapes {
            PlacementItemRenderer.drawWarning(shape, outlineWidth: Style.collisionWidth, in: context)
        }
        for guide in guides { draw(guide, in: context) }
        for dimension in dimensions { draw(dimension, in: context) }
    }

    /// A wall guide is solid, item guides are dashed: the style differs, not only the colour.
    private func draw(_ guide: SnapGuide, in context: GraphicsContext) {
        var path = Path()
        path.move(to: transform.viewPoint(guide.start))
        path.addLine(to: transform.viewPoint(guide.end))
        let dash: [CGFloat] = guide.kind == .wall ? [] : Style.guideDash
        context.stroke(
            path,
            with: .color(Style.guideColor),
            style: StrokeStyle(lineWidth: Style.guideWidth, lineCap: .round, dash: dash)
        )
    }

    /// A thin line from the item's edge to the wall with the distance at its middle; left
    /// out when the text does not fit along the line.
    private func draw(_ dimension: LiveDimensionLabel, in context: GraphicsContext) {
        let label = dimension.label
        let start = transform.viewPoint(label.start)
        let end = transform.viewPoint(label.end)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        let text = context.resolve(
            Text(verbatim: dimension.text)
                .font(.caption2).monospacedDigit().foregroundStyle(Style.dimensionColor)
        )
        let size = text.measure(in: Style.measureSize)
        let needed = abs(dx) >= abs(dy) ? size.width : size.height
        guard length >= needed + 2 * Style.textPadding else { return }
        var line = Path()
        line.move(to: start)
        line.addLine(to: end)
        context.stroke(line, with: .color(Style.dimensionColor), lineWidth: Style.dimensionWidth)
        drawTick(at: start, along: (dx, dy), length: length, in: context)
        drawTick(at: end, along: (dx, dy), length: length, in: context)
        let middle = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        let chip = CGRect(
            x: middle.x - size.width / 2 - Style.chipInset,
            y: middle.y - size.height / 2,
            width: size.width + 2 * Style.chipInset,
            height: size.height
        )
        context.fill(Path(chip), with: .color(Style.chip))
        context.draw(text, at: middle, anchor: .center)
    }

    /// A short mark across the line's end.
    private func drawTick(at point: CGPoint, along direction: (CGFloat, CGFloat), length: CGFloat, in context: GraphicsContext) {
        guard length > 0 else { return }
        let normalX = -direction.1 / length * Style.tickLength
        let normalY = direction.0 / length * Style.tickLength
        var tick = Path()
        tick.move(to: CGPoint(x: point.x - normalX, y: point.y - normalY))
        tick.addLine(to: CGPoint(x: point.x + normalX, y: point.y + normalY))
        context.stroke(tick, with: .color(Style.dimensionColor), lineWidth: Style.dimensionWidth)
    }
}
