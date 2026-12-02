import SwiftUI
import UIKit
import ScanSpaceKit

/// The proposed furniture on top of `FloorPlan2DView` (use inside `planOverlay`).
/// Problem areas are hatched; placements with problems get a thick dashed outline and a
/// warning glyph, so colour is never the only cue. The violation list names the same items.
struct ProposalPlanOverlayView: View {
    let preview: LayoutAssistantPreview
    let transform: PlanLayout.ViewTransform

    var body: some View {
        let shapes = LayoutPlanOverlay.shapes(for: preview.resolved, transform: transform)
        let violating = preview.violatingPlacementIDs
        let regions = preview.report.violations.map { regionPoints($0.region) }.filter { $0.count >= 3 }
        Canvas { context, _ in
            for region in regions { Self.drawRegion(region, in: context) }
            for shape in shapes { Self.drawShape(shape, isViolating: violating.contains(shape.id), in: context) }
        }
        .accessibilityHidden(true)
    }

    private func regionPoints(_ region: [PlanPoint]) -> [CGPoint] {
        region.map { transform.viewPoint($0) }
    }

    // MARK: Drawing

    private enum Style {
        static let fillOpacity = 0.85
        static let outlineWidth: CGFloat = 1
        static let frontWidth: CGFloat = 3
        static let violationWidth: CGFloat = 4
        static let violationDash: [CGFloat] = [8, 4]
        static let hatchSpacing: CGFloat = 8
        static let glyphSize: CGFloat = 16
        static let glyphInset: CGFloat = 2
        static let regionColor = Color.red
    }

    private static func drawRegion(_ points: [CGPoint], in context: GraphicsContext) {
        let path = polygon(points)
        context.fill(path, with: .color(Style.regionColor.opacity(0.18)))
        var clipped = context
        clipped.clip(to: path)
        let box = path.boundingRect
        var hatch = Path()
        var x = box.minX - box.height
        while x < box.maxX {
            hatch.move(to: CGPoint(x: x, y: box.maxY))
            hatch.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            x += Style.hatchSpacing
        }
        clipped.stroke(hatch, with: .color(Style.regionColor.opacity(0.7)), lineWidth: 1)
        context.stroke(path, with: .color(Style.regionColor), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
    }

    private static func drawShape(_ shape: PlacementShape, isViolating: Bool, in context: GraphicsContext) {
        let outline = polygon(shape.corners)
        let color = Color(.sRGB, red: shape.color.red, green: shape.color.green, blue: shape.color.blue, opacity: 1)
        let ink = Color(uiColor: .label).opacity(0.6)
        context.fill(outline, with: .color(color.opacity(Style.fillOpacity)))
        context.stroke(outline, with: .color(ink), lineWidth: Style.outlineWidth)
        var front = Path()
        front.move(to: shape.frontStart)
        front.addLine(to: shape.frontEnd)
        context.stroke(front, with: .color(ink), style: StrokeStyle(lineWidth: Style.frontWidth, lineCap: .round))
        drawLabel(shape, in: context)
        guard isViolating else { return }
        context.stroke(
            outline,
            with: .color(Style.regionColor),
            style: StrokeStyle(lineWidth: Style.violationWidth, lineJoin: .round, dash: Style.violationDash)
        )
        drawGlyph(for: shape, in: context)
    }

    private static func drawLabel(_ shape: PlacementShape, in context: GraphicsContext) {
        let luminance = 0.2126 * shape.color.red + 0.7152 * shape.color.green + 0.0722 * shape.color.blue
        let textColor: Color = luminance > 0.55 ? .black : .white
        let text = context.resolve(Text(verbatim: shape.label).font(.caption2).foregroundStyle(textColor))
        let size = text.measure(in: CGSize(width: 10_000, height: 10_000))
        guard Double(size.width + 8) <= shape.labelLength, Double(size.height) <= shape.labelThickness else { return }
        var labelContext = context
        labelContext.translateBy(x: shape.center.x, y: shape.center.y)
        labelContext.rotate(by: .radians(shape.labelAngle))
        labelContext.draw(text, at: .zero, anchor: .center)
    }

    /// A warning triangle at the shape's top-left corner of its bounding box.
    private static func drawGlyph(for shape: PlacementShape, in context: GraphicsContext) {
        let minX = shape.corners.map(\.x).min() ?? shape.center.x
        let minY = shape.corners.map(\.y).min() ?? shape.center.y
        var glyph = context.resolve(Image(systemName: "exclamationmark.triangle.fill"))
        glyph.shading = .color(Style.regionColor)
        let rect = CGRect(
            x: minX + Style.glyphInset,
            y: minY + Style.glyphInset,
            width: Style.glyphSize,
            height: Style.glyphSize
        )
        context.draw(glyph, in: rect)
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count >= 2 else { return }
            path.addLines(points)
            path.closeSubpath()
        }
    }
}
