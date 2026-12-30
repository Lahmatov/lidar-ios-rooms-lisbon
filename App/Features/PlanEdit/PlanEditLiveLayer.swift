import SwiftUI
import ScanSpaceKit

/// Everything that moves during a drag: the changed rooms, walls, doors, windows and
/// openings of the preview, their lengths, the snap guides, the wall being drawn and the
/// reason when the move is refused. The ONLY view that reads `interaction.preview`, so a
/// drag tick re-evaluates nothing else. No animation: the plan follows the finger.
struct PlanEditLiveLayer: View {
    let model: PlanEditorViewModel
    let transform: PlanLayout.ViewTransform

    @ScaledMetric(relativeTo: .caption2) private var labelGap = PlanLayout.dimensionLabelGap
    @State private var haptics = PlanHapticTicker()

    var body: some View {
        let preview = model.interaction.preview
        let refusal = preview?.refusal
        let feedback = PlanEditDragFeedback(hasGuides: preview?.guides.isEmpty == false, isRefused: refusal != nil)
        let scene = preview.map { shown in
            PlanEditLiveScene(
                preview: shown,
                committed: model.state.plan,
                committedDimensions: model.dimensions,
                selection: model.interaction.isGestureActive ? model.selection : nil,
                movingEnd: model.movingEnd,
                labelGap: labelGap,
                transform: transform
            )
        }
        Canvas { context, _ in
            scene?.draw(in: context)
        }
        .transaction { $0.animation = nil }
        .overlay(alignment: .top) {
            if let refusal { PlanEditRefusalLabel(text: refusal) }
        }
        // The refusal is announced; it is gone when the finger lifts, so it is no element.
        .accessibilityHidden(true)
        .onChange(of: feedback) { old, new in
            if PlanEditDragFeedback.shouldTick(from: old, to: new) { haptics.tick() }
        }
        .onChange(of: refusal) { _, reason in
            if let reason { AccessibilityNotification.Announcement(reason).post() }
        }
        .onChange(of: model.interaction.isGestureActive) { _, isActive in
            if isActive { haptics.prepare() }
        }
    }
}

/// Why the plan cannot stay like this, at the top of the plan while the finger is down.
private struct PlanEditRefusalLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.retroSmall)
            .foregroundStyle(RetroColor.errorText)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RetroMetrics.insetPadding)
            .padding(.vertical, RetroMetrics.spacingSmall)
            .background(RetroColor.tooltip)
            .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
            .padding(RetroMetrics.spacingSmall)
    }
}

/// One tick as plain values, drawn by the live canvas.
struct PlanEditLiveScene {
    let preview: PlanEditPreview
    let committed: FloorPlan
    let committedDimensions: [PlanEditDimension]
    let selection: PlanEditSelection?
    let movingEnd: PlanWallEnd
    let labelGap: Double
    let transform: PlanLayout.ViewTransform

    private typealias Style = PlanEditDrawing.Style

    private enum Ghost {
        /// How much of the wall's old place shows through while it moves.
        static let coverOpacity: Double = 0.75
        static let roomFillOpacity: Double = 0.15
        static let oldGapOpacity: Double = 0.4
        static let draftFillOpacity: Double = 0.4
        static let guideMarkSide: Double = 10
    }

    func draw(in context: GraphicsContext) {
        fadeOldPlaces(in: context)
        drawRooms(in: context)
        drawWalls(in: context)
        drawFeatures(in: context)
        drawGuides(in: context)
        drawDraftWall(in: context)
        if let selection {
            PlanEditDrawing.drawSelection(
                selection, in: preview.plan, movingEnd: movingEnd, transform: transform, context: context
            )
        }
        drawDimensions(in: context)
    }

    // MARK: The old place

    /// The static plan below still shows the walls where they were: they turn pale, and
    /// their old lengths are covered.
    private func fadeOldPlaces(in context: GraphicsContext) {
        for wall in committed.walls where preview.changedWallIDs.contains(wall.id) {
            let band = PlanEditShapes.band(
                from: wall.start, to: wall.end, thickness: wall.thickness,
                minimumWidth: PlanEditShapes.minimumMarkWidth, extendsEnds: true, transform: transform
            )
            context.fill(PlanEditDrawing.polygon(band), with: .color(Style.paper.opacity(Ghost.coverOpacity)))
        }
        for feature in committed.wallFeatures where isMovingAlongWall(feature) {
            let band = featureBand(feature, in: committed)
            context.fill(PlanEditDrawing.polygon(band), with: .color(Style.text.opacity(Ghost.oldGapOpacity)))
        }
        guard !preview.changedWallIDs.isEmpty else { return }
        let lookup = PlanEditWallLookup(plan: committed)
        for dimension in committedDimensions {
            guard let wall = lookup.wall(from: dimension.start, to: dimension.end),
                  preview.changedWallIDs.contains(wall.id),
                  let placement = labelPlacement(of: dimension, wall: wall, in: committed)
            else { continue }
            PlanEditDrawing.eraseDimension(dimension, at: placement, in: context)
        }
    }

    /// A feature that moves while its wall stays: its old gap is filled in.
    private func isMovingAlongWall(_ feature: FloorPlan.WallFeature) -> Bool {
        guard preview.changedFeatureIDs.contains(feature.id) else { return false }
        guard let wallID = feature.wallID else { return true }
        return !preview.changedWallIDs.contains(wallID)
    }

    // MARK: The new place

    private func drawRooms(in context: GraphicsContext) {
        for room in preview.plan.rooms where preview.changedRoomIDs.contains(room.id) {
            let outline = PlanEditDrawing.polygon(room.polygon.map(transform.viewPoint))
            context.fill(outline, with: .color(Style.accent.opacity(Ghost.roomFillOpacity)))
        }
    }

    private func drawWalls(in context: GraphicsContext) {
        for wall in preview.plan.walls where preview.changedWallIDs.contains(wall.id) {
            let band = PlanEditShapes.band(
                from: wall.start, to: wall.end, thickness: wall.thickness, extendsEnds: true, transform: transform
            )
            context.fill(PlanEditDrawing.polygon(band), with: .color(Style.accent))
        }
    }

    /// Doors as a gap with the leaf, windows as a framed double line, openings dashed:
    /// the same differences as on the plan itself.
    private func drawFeatures(in context: GraphicsContext) {
        for feature in preview.plan.wallFeatures where isShown(feature) {
            let outline = PlanEditDrawing.polygon(featureBand(feature, in: preview.plan))
            let centerLine = PlanEditDrawing.line(
                from: transform.viewPoint(feature.start), to: transform.viewPoint(feature.end)
            )
            context.fill(outline, with: .color(Style.paper))
            switch feature.kind {
            case .door:
                context.stroke(doorLeaf(of: feature), with: .color(Style.accent), lineWidth: Style.line)
            case .window:
                context.stroke(outline, with: .color(Style.accent), lineWidth: Style.thinLine)
                context.stroke(centerLine, with: .color(Style.accent), lineWidth: Style.thinLine)
            case .opening:
                context.stroke(
                    centerLine, with: .color(Style.accent),
                    style: StrokeStyle(lineWidth: Style.thinLine, dash: Style.guideDash)
                )
            }
        }
    }

    private func isShown(_ feature: FloorPlan.WallFeature) -> Bool {
        if preview.changedFeatureIDs.contains(feature.id) { return true }
        guard let wallID = feature.wallID else { return false }
        return preview.changedWallIDs.contains(wallID)
    }

    private func featureBand(_ feature: FloorPlan.WallFeature, in plan: FloorPlan) -> [CGPoint] {
        let wall = feature.wallID.flatMap { plan.wall(id: $0) }
        return PlanEditShapes.band(
            from: feature.start, to: feature.end, thickness: wall?.thickness ?? 0,
            minimumWidth: PlanEditShapes.minimumMarkWidth, transform: transform
        )
    }

    /// The open leaf from the hinge, or the closed one when the swing is unknown.
    private func doorLeaf(of feature: FloorPlan.WallFeature) -> Path {
        guard let swing = preview.plan.doors.first(where: { $0.id == feature.id })?.swing,
              let direction = PlanGeometry.direction(from: feature.start, to: feature.end)
        else {
            return PlanEditDrawing.line(
                from: transform.viewPoint(feature.start), to: transform.viewPoint(feature.end)
            )
        }
        let hinge = swing.hinge == .start ? feature.start : feature.end
        let tip = hinge + PlanGeometry.normal(of: direction, side: swing.side) * feature.length
        return PlanEditDrawing.line(from: transform.viewPoint(hinge), to: transform.viewPoint(tip))
    }

    // MARK: Guides, draft, lengths

    /// Angles are dashed lines, lines in line with a wall are solid, corners get a square
    /// mark: the kinds differ in shape.
    private func drawGuides(in context: GraphicsContext) {
        for guide in preview.guides {
            let start = transform.viewPoint(guide.start)
            let end = transform.viewPoint(guide.end)
            let dash: [CGFloat] = guide.kind == .angle ? Style.guideDash : []
            context.stroke(
                PlanEditDrawing.line(from: start, to: end),
                with: .color(Style.accent),
                style: StrokeStyle(lineWidth: Style.line, dash: dash)
            )
            if guide.kind == .corner {
                let mark = PlanEditShapes.handle(at: guide.end, side: Ghost.guideMarkSide, transform: transform)
                context.stroke(Path(mark), with: .color(Style.accent), lineWidth: Style.line)
            }
        }
    }

    private func drawDraftWall(in context: GraphicsContext) {
        guard let draft = preview.draftWall else { return }
        let band = PlanEditShapes.band(
            from: draft.start, to: draft.end, thickness: PlanFeatureDefaults.partitionThickness,
            minimumWidth: PlanEditShapes.minimumMarkWidth, transform: transform
        )
        let outline = PlanEditDrawing.polygon(band)
        context.fill(outline, with: .color(Style.accent.opacity(Ghost.draftFillOpacity)))
        context.stroke(outline, with: .color(Style.accent), lineWidth: Style.line)
        // Also shown alone after the first tap, when the wall has no length yet.
        let start = Path(PlanEditShapes.handle(at: draft.start, side: Style.handleSide, transform: transform))
        context.fill(start, with: .color(Style.accent))
        context.stroke(start, with: .color(Style.paper), lineWidth: Style.line)
    }

    private func drawDimensions(in context: GraphicsContext) {
        let lookup = PlanEditWallLookup(plan: preview.plan)
        for dimension in preview.dimensions {
            let wall = lookup.wall(from: dimension.start, to: dimension.end)
            guard let placement = labelPlacement(of: dimension, wall: wall, in: preview.plan) else { continue }
            // Live lengths are what the drag is about: a short one is shown, too.
            PlanEditDrawing.drawDimension(dimension, at: placement, isSelected: true, in: context)
        }
    }

    private func labelPlacement(
        of dimension: PlanEditDimension, wall: FloorPlan.Wall?, in plan: FloorPlan
    ) -> PlanEditLabelPlacement? {
        PlanEditShapes.labelPlacement(
            from: dimension.start, to: dimension.end, wall: wall, in: plan, gap: labelGap, transform: transform
        )
    }
}
