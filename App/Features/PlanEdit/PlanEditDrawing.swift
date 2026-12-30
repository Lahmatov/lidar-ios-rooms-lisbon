import SwiftUI
import ScanSpaceKit

/// Draws the plan editor's marks into a `Canvas`. Shared by the static and the live layer
/// and by the before/after marks, so a wall looks the same in all of them. Reads only its
/// arguments. Every state has a shape or a word as well as a colour.
enum PlanEditDrawing {
    enum Style {
        static let accent = RetroColor.accent
        static let text = RetroColor.text
        static let paper = RetroColor.window
        static let demolished = RetroColor.errorText
        static let thinLine: CGFloat = 1
        static let line: CGFloat = 2
        static let thickLine: CGFloat = 3
        static let dash: [CGFloat] = [6, 3]
        static let guideDash: [CGFloat] = [6, 4]
        static let handleSide: Double = 14
        static let selectedHandleSide: Double = 20
        static let selectionMargin: Double = 6
        static let chipInset: CGFloat = 4
        static let lockSide: CGFloat = 11
        static let crossSide: Double = 16
        static let hatchSpacing: Double = 6
        static let measureSize = CGSize(width: 10_000, height: 10_000)
        /// Where "Start" and "End" stand inside the selected wall, from its corner.
        static let endLabelInset: Double = 34
        /// Shorter walls (points) get no "Start" and "End".
        static let endLabelMinimumLength: Double = 150
    }

    // MARK: Paths

    static func polygon(_ points: [CGPoint]) -> Path {
        PlacementItemRenderer.polygon(points)
    }

    static func path(_ lines: [PlanEditLine]) -> Path {
        Path { path in
            for line in lines {
                path.move(to: line.start)
                path.addLine(to: line.end)
            }
        }
    }

    static func line(from start: CGPoint, to end: CGPoint) -> Path {
        PlacementItemRenderer.line(from: start, to: end)
    }

    // MARK: Labels

    /// A length on a white chip, with a padlock in front of a locked one. An important one
    /// (the selected wall, a locked length) has a frame and is drawn even when it is
    /// longer than its wall.
    static func drawDimension(
        _ dimension: PlanEditDimension,
        at placement: PlanEditLabelPlacement,
        isSelected: Bool,
        in context: GraphicsContext
    ) {
        let text = context.resolve(
            Text(verbatim: dimension.text).font(.caption2).monospacedDigit().foregroundStyle(Style.text)
        )
        let textSize = text.measure(in: Style.measureSize)
        let lockWidth: CGFloat = dimension.isLocked ? Style.lockSide + Style.chipInset : 0
        let width = textSize.width + lockWidth
        guard PlanEditShapes.showsLabel(
            textWidth: Double(width), elementLength: placement.elementLength,
            isImportant: isSelected || dimension.isLocked
        ) else { return }
        let chip = CGRect(
            x: -width / 2 - Style.chipInset, y: -textSize.height / 2,
            width: width + 2 * Style.chipInset, height: textSize.height
        )
        var label = context
        label.translateBy(x: placement.anchor.x, y: placement.anchor.y)
        label.rotate(by: .radians(placement.angle))
        label.fill(Path(chip), with: .color(Style.paper))
        if isSelected || dimension.isLocked {
            label.stroke(Path(chip), with: .color(Style.text), lineWidth: isSelected ? Style.line : Style.thinLine)
        }
        if dimension.isLocked {
            drawLock(in: CGRect(
                x: -width / 2, y: -Style.lockSide / 2, width: Style.lockSide, height: Style.lockSide
            ), context: label)
        }
        label.draw(text, at: CGPoint(x: lockWidth / 2, y: 0), anchor: .center)
    }

    /// Covers the label of a wall that is being moved, so the old length is not read as
    /// the current one.
    static func eraseDimension(
        _ dimension: PlanEditDimension, at placement: PlanEditLabelPlacement, in context: GraphicsContext
    ) {
        let text = context.resolve(Text(verbatim: dimension.text).font(.caption2).monospacedDigit())
        let size = text.measure(in: Style.measureSize)
        let width = size.width + 2 * Style.chipInset + (dimension.isLocked ? Style.lockSide + Style.chipInset : 0)
        let height = size.height + 2 * Style.thinLine
        var label = context
        label.translateBy(x: placement.anchor.x, y: placement.anchor.y)
        label.rotate(by: .radians(placement.angle))
        label.fill(
            Path(CGRect(x: -width / 2, y: -height / 2, width: width, height: height)), with: .color(Style.paper)
        )
    }

    /// A small padlock made of a filled body and a shackle.
    private static func drawLock(in rect: CGRect, context: GraphicsContext) {
        let body = CGRect(
            x: rect.minX + rect.width * 0.1, y: rect.minY + rect.height * 0.45,
            width: rect.width * 0.8, height: rect.height * 0.55
        )
        let shackle = Path { path in
            path.move(to: CGPoint(x: rect.minX + rect.width * 0.27, y: body.minY))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.1))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.73, y: rect.minY + rect.height * 0.1))
            path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.73, y: body.minY))
        }
        context.fill(Path(body), with: .color(Style.text))
        context.stroke(shackle, with: .color(Style.text), lineWidth: Style.line)
    }

    /// A word on a framed white chip: "Demolished", "New", "Start", "End".
    static func drawWord(
        _ word: String, at anchor: CGPoint, angle: Double, isStrong: Bool = false, in context: GraphicsContext
    ) {
        let text = context.resolve(
            Text(verbatim: word).font(.caption2.weight(isStrong ? .bold : .regular)).foregroundStyle(Style.text)
        )
        let size = text.measure(in: Style.measureSize)
        let chip = CGRect(
            x: -size.width / 2 - Style.chipInset, y: -size.height / 2,
            width: size.width + 2 * Style.chipInset, height: size.height
        )
        var label = context
        label.translateBy(x: anchor.x, y: anchor.y)
        label.rotate(by: .radians(angle))
        label.fill(Path(chip), with: .color(Style.paper))
        label.stroke(Path(chip), with: .color(Style.text), lineWidth: isStrong ? Style.line : Style.thinLine)
        label.draw(text, at: .zero, anchor: .center)
    }

    // MARK: Selection

    /// The outline of the selected element; for a wall also its two corner handles and
    /// the words "Start" and "End" (the end a typed length moves is bold).
    static func drawSelection(
        _ selection: PlanEditSelection,
        in plan: FloorPlan,
        movingEnd: PlanWallEnd,
        transform: PlanLayout.ViewTransform,
        context: GraphicsContext
    ) {
        switch selection {
        case .wall(let wallID):
            guard let wall = plan.wall(id: wallID) else { return }
            drawOutline(from: wall.start, to: wall.end, thickness: wall.thickness, transform: transform, in: context)
            drawEndLabels(of: wall, movingEnd: movingEnd, transform: transform, in: context)
            drawHandle(at: wall.start, isSelected: false, transform: transform, in: context)
            drawHandle(at: wall.end, isSelected: false, transform: transform, in: context)
        case .corner(let wallID, let end):
            guard let wall = plan.wall(id: wallID) else { return }
            drawHandle(at: wall.start, isSelected: end == .start, transform: transform, in: context)
            drawHandle(at: wall.end, isSelected: end == .end, transform: transform, in: context)
        case .feature(let ref):
            guard let feature = plan.wallFeatures.first(where: { $0.id == ref.id && $0.kind == ref.kind }) else {
                return
            }
            let thickness = feature.wallID.flatMap { plan.wall(id: $0) }?.thickness ?? 0
            drawOutline(from: feature.start, to: feature.end, thickness: thickness, transform: transform, in: context)
        }
    }

    private static func drawOutline(
        from start: PlanPoint, to end: PlanPoint, thickness: Double,
        transform: PlanLayout.ViewTransform, in context: GraphicsContext
    ) {
        let width = transform.length(thickness) + 2 * Style.selectionMargin
        let band = PlanEditShapes.band(
            from: start, to: end, thickness: 0, minimumWidth: width, extendsEnds: true, transform: transform
        )
        context.stroke(
            polygon(band),
            with: .color(Style.accent),
            style: StrokeStyle(lineWidth: Style.thickLine, dash: Style.dash)
        )
    }

    /// A white square with a dark frame; the selected corner is larger and filled.
    private static func drawHandle(
        at point: PlanPoint, isSelected: Bool, transform: PlanLayout.ViewTransform, in context: GraphicsContext
    ) {
        let side = isSelected ? Style.selectedHandleSide : Style.handleSide
        let square = Path(PlanEditShapes.handle(at: point, side: side, transform: transform))
        context.fill(square, with: .color(isSelected ? Style.accent : Style.paper))
        context.stroke(square, with: .color(isSelected ? Style.paper : Style.accent), lineWidth: Style.line)
    }

    private static func drawEndLabels(
        of wall: FloorPlan.Wall, movingEnd: PlanWallEnd, transform: PlanLayout.ViewTransform, in context: GraphicsContext
    ) {
        guard transform.length(wall.length) >= Style.endLabelMinimumLength,
              let direction = PlanGeometry.direction(from: wall.start, to: wall.end)
        else { return }
        let inset = Style.endLabelInset / transform.scale
        let angle = PlanEditShapes.uprightAngle(atan2(direction.z, direction.x))
        drawWord(
            PlanEditScreenText.title(of: .start), at: transform.viewPoint(wall.start + direction * inset),
            angle: angle, isStrong: movingEnd == .start, in: context
        )
        drawWord(
            PlanEditScreenText.title(of: .end), at: transform.viewPoint(wall.end - direction * inset),
            angle: angle, isStrong: movingEnd == .end, in: context
        )
    }
}
