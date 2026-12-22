import SwiftUI
import UIKit
import ScanSpaceKit

/// Draws one placed item on the 2D plan: the footprint in the item's colour, its top-view
/// symbol (when it has one), the exact footprint outline, the thicker front edge, the name
/// when it fits, the selection outline and a lock glyph. Shared by the editor layers and
/// the AI proposal preview. Pure drawing: it reads only its arguments.
enum PlacementItemRenderer {
    enum Style {
        static let fillOpacity = 0.85
        static let outline = Color(uiColor: .label).opacity(0.6)
        static let symbolOutline = Color(uiColor: .label).opacity(0.35)
        static let selection = Color.accentColor
        static let warning = Color.red
        static let outlineWidth: CGFloat = 1
        static let symbolLineWidth: CGFloat = 0.75
        static let frontWidth: CGFloat = 3
        static let selectionWidth: CGFloat = 3
        static let selectionDash: [CGFloat] = [6, 3]
        static let warningWidth: CGFloat = 4
        static let warningDash: [CGFloat] = [8, 4]
        static let labelInset: CGFloat = 4
        /// Opaque white with square corners (Phase 7 design rules).
        static let labelChip = RetroColor.window
        static let labelChipPadding: CGFloat = 2
        static let glyphSize: CGFloat = 16
        static let glyphInset: CGFloat = 2
        static let measureSize = CGSize(width: 10_000, height: 10_000)
        /// Above this relative luminance the label is dark, below it light.
        static let darkTextLuminance = 0.55
    }

    /// - Parameters:
    ///   - symbol: the item's top view, or `nil` for the plain rectangle.
    ///   - scale: view points per metre (`PlanLayout.ViewTransform.scale`).
    static func draw(
        _ shape: PlacementShape,
        symbol: PlanSymbol?,
        scale: Double,
        in context: GraphicsContext
    ) {
        let outline = polygon(shape.corners)
        context.fill(outline, with: .color(color(shape.color).opacity(Style.fillOpacity)))
        if let symbol {
            PlanSymbolRenderer.draw(symbol, in: shape, scale: scale, context: context)
        }
        context.stroke(outline, with: .color(Style.outline), lineWidth: Style.outlineWidth)
        context.stroke(
            line(from: shape.frontStart, to: shape.frontEnd),
            with: .color(Style.outline),
            style: StrokeStyle(lineWidth: Style.frontWidth, lineCap: .round)
        )
        drawLabel(shape, hasSymbol: symbol != nil, in: context)
        if shape.isSelected {
            context.stroke(
                outline,
                with: .color(Style.selection),
                style: StrokeStyle(lineWidth: Style.selectionWidth, lineJoin: .round, dash: Style.selectionDash)
            )
        }
        if shape.isLocked {
            drawGlyph("lock.fill", color: Color(uiColor: .label), at: bottomRightCorner(of: shape), in: context)
        }
    }

    /// A dashed red outline and a warning triangle: the item has a problem. The outline
    /// and the glyph are the cue; red alone is never the only one.
    static func drawWarning(
        _ shape: PlacementShape,
        outlineWidth: CGFloat = Style.warningWidth,
        in context: GraphicsContext
    ) {
        context.stroke(
            polygon(shape.corners),
            with: .color(Style.warning),
            style: StrokeStyle(lineWidth: outlineWidth, lineJoin: .round, dash: Style.warningDash)
        )
        drawBadge(shape, in: context)
    }

    /// Only the warning triangle: the quiet marker of an item with a problem in the last
    /// full validation.
    static func drawBadge(_ shape: PlacementShape, in context: GraphicsContext) {
        drawGlyph("exclamationmark.triangle.fill", color: Style.warning, at: topLeftCorner(of: shape), in: context)
    }

    // MARK: Label

    private static func drawLabel(_ shape: PlacementShape, hasSymbol: Bool, in context: GraphicsContext) {
        let luminance = 0.2126 * shape.color.red + 0.7152 * shape.color.green + 0.0722 * shape.color.blue
        // Over a symbol the colours underneath vary, so the text sits on its own chip.
        let textColor: Color = hasSymbol ? Color(uiColor: .label) : (luminance > Style.darkTextLuminance ? .black : .white)
        let text = context.resolve(Text(verbatim: shape.label).font(.caption2).foregroundStyle(textColor))
        let size = text.measure(in: Style.measureSize)
        guard Double(size.width + 2 * Style.labelInset) <= shape.labelLength,
              Double(size.height) <= shape.labelThickness
        else { return }
        var labelContext = context
        labelContext.translateBy(x: shape.center.x, y: shape.center.y)
        labelContext.rotate(by: .radians(shape.labelAngle))
        if hasSymbol {
            let pad = Style.labelChipPadding
            let chip = CGRect(
                x: -size.width / 2 - pad, y: -size.height / 2 - pad,
                width: size.width + 2 * pad, height: size.height + 2 * pad
            )
            labelContext.fill(Path(chip), with: .color(Style.labelChip))
        }
        labelContext.draw(text, at: .zero, anchor: .center)
    }

    // MARK: Glyphs

    private static func drawGlyph(_ systemName: String, color: Color, at origin: CGPoint, in context: GraphicsContext) {
        var glyph = context.resolve(Image(systemName: systemName))
        glyph.shading = .color(color)
        let rect = CGRect(x: origin.x, y: origin.y, width: Style.glyphSize, height: Style.glyphSize)
        context.draw(glyph, in: rect)
    }

    private static func topLeftCorner(of shape: PlacementShape) -> CGPoint {
        let extent = Self.extent(of: shape)
        return CGPoint(x: extent.minX + Style.glyphInset, y: extent.minY + Style.glyphInset)
    }

    private static func bottomRightCorner(of shape: PlacementShape) -> CGPoint {
        let extent = Self.extent(of: shape)
        return CGPoint(
            x: extent.maxX - Style.glyphInset - Style.glyphSize,
            y: extent.maxY - Style.glyphInset - Style.glyphSize
        )
    }

    /// The corners' bounding box in one pass (no temporary arrays per frame); the centre
    /// for a shape without corners.
    private static func extent(of shape: PlacementShape) -> (minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat) {
        var minX = shape.center.x
        var minY = shape.center.y
        var maxX = minX
        var maxY = minY
        for (index, corner) in shape.corners.enumerated() {
            if index == 0 {
                minX = corner.x
                maxX = corner.x
                minY = corner.y
                maxY = corner.y
            } else {
                minX = Swift.min(minX, corner.x)
                maxX = Swift.max(maxX, corner.x)
                minY = Swift.min(minY, corner.y)
                maxY = Swift.max(maxY, corner.y)
            }
        }
        return (minX, minY, maxX, maxY)
    }

    // MARK: Helpers

    static func color(_ color: FurnitureColor) -> Color {
        Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: 1)
    }

    static func polygon(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count >= 2 else { return }
            path.addLines(points)
            path.closeSubpath()
        }
    }

    static func line(from start: CGPoint, to end: CGPoint) -> Path {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
    }
}
