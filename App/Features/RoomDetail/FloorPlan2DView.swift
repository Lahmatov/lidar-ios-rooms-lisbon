import SwiftUI
import UIKit
import ScanSpaceKit

/// Top-down drawing of a `FloorPlan`: walls, doors (with swing arcs when known), windows,
/// openings, objects, room names with areas, and dimension labels in `unit`.
///
/// The view sizes itself to the space it is given and only draws; all geometry comes
/// from `PlanLayout` in ScanSpaceKit. It always fits the whole plan (no gestures of its own).
///
/// `planOverlay(_:)` adds a layer on top that receives the exact plan-to-view mapping the
/// plan was drawn with, so the layout editor draws placed furniture in the same coordinates.
///
/// Phase 7: `body` never lays out the plan. One `GeometryReader` reads the size; the
/// layout for (plan, size bucket, unit, locale, text size) is made off the main actor
/// by `PlanLayoutLoader` (recorded as `.planLayout`) and cached in `PlanLayoutCache`.
/// The overlay is a generic parameter, not an `AnyView`.
struct FloorPlan2DView<Overlay: View>: View {
    let plan: FloorPlan
    /// Unit for dimension labels (from Settings).
    let unit: LengthUnit
    /// `false` hides the scanned furniture and shows only the empty shell.
    var showsObjects = true
    /// When set, the drawing is one VoiceOver element with this label (and
    /// `planAccessibilityValue`) instead of a container that reads every wall and object.
    var planAccessibilityLabel: String?
    var planAccessibilityValue: String?
    /// Drawn above the plan, in the plan's view coordinates (see `planOverlay(_:)`).
    private let overlay: (@MainActor (PlanLayout.ViewTransform) -> Overlay)?

    @Environment(\.locale) private var locale
    // These grow with Dynamic Type, so larger labels need longer elements: the layout then
    // drops labels that would not fit instead of shrinking the text.
    @ScaledMetric(relativeTo: .caption2) private var minimumLabelLength = PlanLayout.defaultMinimumLabelLength
    @ScaledMetric(relativeTo: .caption2) private var labelGap = PlanLayout.dimensionLabelGap
    @ScaledMetric(relativeTo: .caption2) private var padding = PlanLayout.defaultPadding

    fileprivate init(
        plan: FloorPlan,
        unit: LengthUnit,
        showsObjects: Bool,
        planAccessibilityLabel: String?,
        planAccessibilityValue: String?,
        overlay: (@MainActor (PlanLayout.ViewTransform) -> Overlay)?
    ) {
        self.plan = plan
        self.unit = unit
        self.showsObjects = showsObjects
        self.planAccessibilityLabel = planAccessibilityLabel
        self.planAccessibilityValue = planAccessibilityValue
        self.overlay = overlay
    }

    /// Adds a layer above the plan built from the `PlanLayout.ViewTransform` the plan is
    /// drawn with. It fills the same frame, so `transform.viewPoint(_:)` lands on the plan.
    func planOverlay<Content: View>(
        @ViewBuilder _ content: @escaping @MainActor (PlanLayout.ViewTransform) -> Content
    ) -> FloorPlan2DView<Content> {
        FloorPlan2DView<Content>(
            plan: plan,
            unit: unit,
            showsObjects: showsObjects,
            planAccessibilityLabel: planAccessibilityLabel,
            planAccessibilityValue: planAccessibilityValue,
            overlay: content
        )
    }

    var body: some View {
        if plan.isEmpty {
            RetroEmptyState("No floor plan", message: "This scan has no walls, doors, windows or objects to draw.")
        } else {
            // The one place that reads the size; everything below gets the bucketed key.
            GeometryReader { proxy in
                FloorPlanLayoutHost(
                    key: layoutKey(for: proxy.size),
                    singleLabel: planAccessibilityLabel,
                    singleValue: planAccessibilityValue,
                    overlay: overlay
                )
            }
            .releasesPlanCachesOnMemoryWarning()
        }
    }

    private func layoutKey(for size: CGSize) -> PlanLayoutKey {
        PlanLayoutKey(
            plan: plan,
            size: size,
            unit: unit,
            locale: locale,
            showsObjects: showsObjects,
            padding: padding,
            minimumLabelLength: minimumLabelLength,
            labelGap: labelGap
        )
    }
}

extension FloorPlan2DView where Overlay == EmptyView {
    init(
        plan: FloorPlan,
        unit: LengthUnit,
        showsObjects: Bool = true,
        planAccessibilityLabel: String? = nil,
        planAccessibilityValue: String? = nil
    ) {
        self.init(
            plan: plan,
            unit: unit,
            showsObjects: showsObjects,
            planAccessibilityLabel: planAccessibilityLabel,
            planAccessibilityValue: planAccessibilityValue,
            overlay: nil
        )
    }
}

/// Shows the layout for `key` (or the previous one while it is being made) with the
/// overlay on top, both at the exact size the layout was made for.
private struct FloorPlanLayoutHost<Overlay: View>: View {
    let key: PlanLayoutKey
    let singleLabel: String?
    let singleValue: String?
    let overlay: (@MainActor (PlanLayout.ViewTransform) -> Overlay)?

    @State private var loader = PlanLayoutLoader()

    var body: some View {
        let shown = loader.displayed(for: key)
        ZStack(alignment: .topLeading) {
            if let shown {
                let size = shown.key.size
                // Equatable: the static plan is not redrawn while an item moves above it.
                FloorPlanCanvas(layout: shown.layout, singleLabel: singleLabel, singleValue: singleValue)
                    .equatable()
                    .frame(width: size.width, height: size.height)
                if let overlay, let transform = shown.layout.transform {
                    overlay(transform)
                        .frame(width: size.width, height: size.height)
                }
            } else {
                placeholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: key) { await loader.load(key) }
    }

    /// The empty drawing area for the first moments, with the plan's VoiceOver label.
    @ViewBuilder
    private var placeholder: some View {
        if let singleLabel {
            Color.clear
                .accessibilityElement()
                .accessibilityLabel(singleLabel)
                .accessibilityValue(singleValue ?? "")
        } else {
            Color.clear
                .accessibilityHidden(true)
        }
    }
}

/// The `Canvas` for one layout, exposed to VoiceOver as a single "Floor plan" element whose
/// children read every room, wall, door, window and object, or (with `singleLabel`) as
/// one plain element.
private struct FloorPlanCanvas: View, Equatable {
    let layout: PlanLayout
    var singleLabel: String?
    var singleValue: String?

    nonisolated static func == (lhs: FloorPlanCanvas, rhs: FloorPlanCanvas) -> Bool {
        lhs.singleLabel == rhs.singleLabel
            && lhs.singleValue == rhs.singleValue
            && lhs.layout == rhs.layout
    }

    var body: some View {
        if let singleLabel {
            canvas
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(singleLabel)
                .accessibilityValue(singleValue ?? layout.accessibilitySummary)
        } else {
            itemizedCanvas
        }
    }

    private var canvas: some View {
        let layout = self.layout
        let symbols = PlanSymbolCache.shared.symbols(for: layout.objects)
        return Canvas { context, _ in
            FloorPlanRenderer(layout: layout, symbols: symbols).draw(in: context)
        }
        // NOTE: Verify on device that `drawingGroup()` keeps the text crisp and that
        // dragging an item stays smooth; remove it if labels look soft.
        .drawingGroup()
    }

    private var itemizedCanvas: some View {
        let layout = self.layout
        return canvas
            .accessibilityElement()
            .accessibilityLabel("Floor plan")
            .accessibilityValue(layout.accessibilitySummary)
            // NOTE: Verify with VoiceOver that the container's value is spoken. The summary is
            // also the first child so it is reachable even if the container value is not read.
            .accessibilityChildren {
                let lines = [layout.accessibilitySummary] + layout.accessibilityItems
                ForEach(Array(lines.enumerated()), id: \.offset) { line in
                    Text(line.element)
                }
            }
    }
}

// MARK: - Drawing

/// Strokes and fills a `PlanLayout`. Doors, windows and openings differ by line style,
/// not only by colour: doors have a solid leaf and a thin arc, windows a framed double
/// line, openings a dashed line.
private struct FloorPlanRenderer {
    let layout: PlanLayout
    /// Top views of the scanned objects that have a furniture model.
    let symbols: [ParametricModelRequest: PlanSymbol]

    private enum Style {
        static let roomFill = Color.accentColor.opacity(0.10)
        static let wall = Color(uiColor: .label)
        static let objectFill = Color(uiColor: .tertiarySystemFill)
        static let objectStroke = Color(uiColor: .secondaryLabel)
        static let doorLeaf = Color(uiColor: .label)
        static let doorArc = Color(uiColor: .secondaryLabel)
        static let window = Color(uiColor: .label)
        static let opening = Color(uiColor: .secondaryLabel)
        static let primaryText = Color(uiColor: .label)
        static let secondaryText = Color(uiColor: .secondaryLabel)
        /// Opaque white with square corners (Phase 7 design rules).
        static let labelChip = RetroColor.window

        static let doorLeafWidth: CGFloat = 2
        static let thinLine: CGFloat = 1
        static let openingDash: [CGFloat] = [4, 3]
        static let chipInset: CGFloat = 3
        static let objectLabelInset: CGFloat = 4
        /// Scanned furniture is paler than the items the user places on top of it.
        static let objectSymbolOpacity: Double = 0.6
        static let measureSize = CGSize(width: 10_000, height: 10_000)
    }

    func draw(in context: GraphicsContext) {
        drawRooms(in: context)
        drawObjects(in: context)
        drawWalls(in: context)
        drawWindowsAndOpenings(in: context)
        drawDoors(in: context)
        drawRoomLabels(in: context)
        drawDimensionLabels(in: context)
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count >= 2 else { return }
            path.addLines(points)
            path.closeSubpath()
        }
    }

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }

    /// The background of a label of `size` centred on the origin.
    private static func labelChip(for size: CGSize) -> CGRect {
        CGRect(
            x: -size.width / 2 - Style.chipInset,
            y: -size.height / 2,
            width: size.width + 2 * Style.chipInset,
            height: size.height
        )
    }

    private func drawRooms(in context: GraphicsContext) {
        for room in layout.rooms {
            context.fill(Self.polygon(room.outline), with: .color(Style.roomFill))
        }
    }

    private func drawObjects(in context: GraphicsContext) {
        for object in layout.objects {
            let outline = Self.polygon(object.corners)
            context.fill(outline, with: .color(Style.objectFill))
            let hasSymbol = drawObjectSymbol(object, in: context)
            context.stroke(outline, with: .color(Style.objectStroke), lineWidth: Style.thinLine)
            drawObjectLabel(object, onChip: hasSymbol, in: context)
        }
    }

    /// The top view of the object's furniture model; `false` when it has none.
    private func drawObjectSymbol(_ object: PlanLayout.ObjectShape, in context: GraphicsContext) -> Bool {
        guard let request = object.parametric, let symbol = symbols[request], let transform = layout.transform else {
            return false
        }
        var symbolContext = context
        symbolContext.opacity = Style.objectSymbolOpacity
        PlanSymbolRenderer.draw(
            symbol, corners: object.corners, center: object.center, scale: transform.scale, context: symbolContext
        )
        return true
    }

    /// The category name along the object's longer side, only when it fits inside; on a
    /// chip when it would cross the lines of the symbol.
    private func drawObjectLabel(_ object: PlanLayout.ObjectShape, onChip: Bool, in context: GraphicsContext) {
        let text = context.resolve(Text(object.label).font(.caption2).foregroundStyle(Style.secondaryText))
        let size = text.measure(in: Style.measureSize)
        guard Double(size.width + 2 * Style.objectLabelInset) <= object.labelLength,
              Double(size.height) <= object.labelThickness
        else { return }
        var labelContext = context
        labelContext.translateBy(x: object.center.x, y: object.center.y)
        labelContext.rotate(by: .radians(object.labelAngle))
        if onChip {
            labelContext.fill(Path(Self.labelChip(for: size)), with: .color(Style.labelChip))
        }
        labelContext.draw(text, at: .zero, anchor: .center)
    }

    /// Walls are filled solid, with door gaps, windows and openings clipped out so the
    /// drawing works on any background.
    private func drawWalls(in context: GraphicsContext) {
        let cutouts = Path { path in
            for door in layout.doors { path.addPath(Self.polygon(door.gap)) }
            for feature in layout.windows + layout.openings { path.addPath(Self.polygon(feature.corners)) }
        }
        var wallContext = context
        wallContext.clip(to: cutouts, options: .inverse)
        // One fill per wall, so overlapping corners can never cancel out.
        for wall in layout.walls {
            wallContext.fill(Self.polygon(wall.corners), with: .color(Style.wall))
        }
    }

    private func drawWindowsAndOpenings(in context: GraphicsContext) {
        for window in layout.windows {
            context.stroke(Self.polygon(window.corners), with: .color(Style.window), lineWidth: Style.thinLine)
            context.stroke(
                Self.line(from: window.start, to: window.end),
                with: .color(Style.window),
                lineWidth: Style.thinLine
            )
        }
        for opening in layout.openings {
            context.stroke(
                Self.line(from: opening.start, to: opening.end),
                with: .color(Style.opening),
                style: StrokeStyle(lineWidth: Style.thinLine, dash: Style.openingDash)
            )
        }
    }

    private func drawDoors(in context: GraphicsContext) {
        for door in layout.doors {
            context.stroke(
                Self.line(from: door.leafStart, to: door.leafEnd),
                with: .color(Style.doorLeaf),
                style: StrokeStyle(lineWidth: Style.doorLeafWidth, lineCap: .round)
            )
            guard let arc = door.arc else { continue }
            // NOTE: `clockwise` follows the CoreGraphics maths convention (false = towards
            // increasing angles), which PlanLayout.DoorArc documents. Check on screen that the
            // arc is a quarter circle from the closed position to the open leaf.
            let arcPath = Path { path in
                path.addArc(
                    center: arc.center,
                    radius: CGFloat(arc.radius),
                    startAngle: .radians(arc.startAngle),
                    endAngle: .radians(arc.endAngle),
                    clockwise: arc.clockwise
                )
            }
            context.stroke(arcPath, with: .color(Style.doorArc), lineWidth: Style.thinLine)
        }
    }

    private func drawRoomLabels(in context: GraphicsContext) {
        for room in layout.rooms {
            guard let label = room.label else { continue }
            let name = context.resolve(
                Text(label.name).font(.subheadline.weight(.semibold)).foregroundStyle(Style.primaryText)
            )
            let area = context.resolve(Text(label.areaText).font(.caption).foregroundStyle(Style.secondaryText))
            context.draw(name, at: label.anchor, anchor: .bottom)
            context.draw(area, at: label.anchor, anchor: .top)
        }
    }

    private func drawDimensionLabels(in context: GraphicsContext) {
        for label in layout.dimensionLabels {
            let text = context.resolve(
                Text(label.text).font(.caption2).monospacedDigit().foregroundStyle(Style.secondaryText)
            )
            let size = text.measure(in: Style.measureSize)
            // The layout already drops labels of short elements; this also skips (never
            // shrinks) one whose text is longer than its element at the current text size.
            guard Double(size.width) <= label.elementLength else { continue }
            var labelContext = context
            labelContext.translateBy(x: label.anchor.x, y: label.anchor.y)
            labelContext.rotate(by: .radians(label.angle))
            labelContext.fill(Path(Self.labelChip(for: size)), with: .color(Style.labelChip))
            labelContext.draw(text, at: .zero, anchor: .center)
        }
    }
}

// MARK: - Previews

/// A small two-room flat drawn by hand, so the preview does not depend on the bundled sample.
private enum FloorPlan2DPreviewData {
    static let plan: FloorPlan = {
        let living = UUID()
        let bedroom = UUID()
        let livingNorth = UUID()
        let shared = UUID()
        let livingSouth = UUID()
        let bedroomEast = UUID()
        func point(_ x: Double, _ z: Double) -> PlanPoint { PlanPoint(x: x, z: z) }
        func wall(_ id: UUID, _ room: UUID?, _ start: PlanPoint, _ end: PlanPoint) -> FloorPlan.Wall {
            FloorPlan.Wall(id: id, roomID: room, start: start, end: end, thickness: 0.12, height: 2.6)
        }
        return FloorPlan(
            rooms: [
                FloorPlan.Room(
                    id: living, name: "Living room",
                    polygon: [point(0, 0), point(4, 0), point(4, 3), point(0, 3)]
                ),
                FloorPlan.Room(
                    id: bedroom, name: "Bedroom",
                    polygon: [point(4, 0), point(6.5, 0), point(6.5, 3), point(4, 3)]
                ),
            ],
            walls: [
                wall(livingNorth, living, point(0, 0), point(4, 0)),
                wall(shared, nil, point(4, 0), point(4, 3)),
                wall(livingSouth, living, point(4, 3), point(0, 3)),
                wall(UUID(), living, point(0, 3), point(0, 0)),
                wall(UUID(), bedroom, point(4, 0), point(6.5, 0)),
                wall(bedroomEast, bedroom, point(6.5, 0), point(6.5, 3)),
                wall(UUID(), bedroom, point(6.5, 3), point(4, 3)),
            ],
            doors: [
                FloorPlan.Door(
                    wallID: livingSouth, start: point(1.4, 3), end: point(0.5, 3), height: 2,
                    swing: DoorSwing(hinge: .end, side: .right)
                ),
                FloorPlan.Door(
                    wallID: shared, start: point(4, 1), end: point(4, 1.8), height: 2,
                    swing: DoorSwing(hinge: .end, side: .left)
                ),
            ],
            windows: [
                FloorPlan.Window(
                    wallID: livingNorth, start: point(1, 0), end: point(2.5, 0), height: 1.2, sillHeight: 0.9
                ),
                FloorPlan.Window(
                    wallID: bedroomEast, start: point(6.5, 1), end: point(6.5, 2), height: 1.2, sillHeight: 0.9
                ),
            ],
            objects: [
                FloorPlan.ExistingObject(
                    category: PlanObjectCategory.sofa, roomID: living, center: point(2, 2.4),
                    width: 2, depth: 0.9, height: 0.8
                ),
                FloorPlan.ExistingObject(
                    category: PlanObjectCategory.table, roomID: living, center: point(1.5, 1.1),
                    width: 1.2, depth: 0.8, height: 0.75, rotationDegrees: 30
                ),
                FloorPlan.ExistingObject(
                    category: PlanObjectCategory.bed, roomID: bedroom, center: point(5.6, 1.5),
                    width: 1.4, depth: 2, height: 0.5
                ),
            ]
        )
    }()
}

#Preview("Two rooms, cm") {
    FloorPlan2DView(plan: FloorPlan2DPreviewData.plan, unit: .cm)
}

#Preview("Two rooms, mm, no objects") {
    FloorPlan2DView(plan: FloorPlan2DPreviewData.plan, unit: .mm, showsObjects: false)
}

#Preview("Sample apartment") {
    if let plan = try? SampleFloorPlan.apartment() {
        FloorPlan2DView(plan: plan, unit: .cm)
    } else {
        RetroEmptyState("Sample unavailable", kind: .error)
    }
}

#Preview("Empty plan") {
    FloorPlan2DView(plan: .empty, unit: .cm)
}
