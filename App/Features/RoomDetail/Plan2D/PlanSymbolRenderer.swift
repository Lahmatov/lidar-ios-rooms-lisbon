import SwiftUI
import UIKit
import ScanSpaceKit

/// Draws a `PlanSymbol` inside the exact footprint of a `PlacementShape` or of a scanned
/// object.
///
/// The symbol is in item-local metres (x along the width, z along the depth). The context
/// is moved to the footprint centre, turned so local x points along the footprint's width
/// edge (`corners[1] - corners[0]`, see `LayoutMath.footprint`) and scaled to points. The
/// width axis is read from the corners, not computed from the rotation, so the symbol can
/// never disagree with the footprint outline.
enum PlanSymbolRenderer {
    private static let outlineColor = Color(uiColor: .label).opacity(0.35)
    private static let outlineWidth: CGFloat = 0.75

    static func draw(_ symbol: PlanSymbol, in shape: PlacementShape, scale: Double, context: GraphicsContext) {
        draw(symbol, corners: shape.corners, center: shape.center, scale: scale, context: context)
    }

    /// `corners` in the order of `LayoutMath.footprint` and `FloorPlan.ExistingObject.footprint`.
    static func draw(
        _ symbol: PlanSymbol, corners: [CGPoint], center: CGPoint, scale: Double, context: GraphicsContext
    ) {
        guard corners.count == 4, scale.isFinite, scale > 0 else { return }
        let first = corners[0]
        let second = corners[1]
        let angle = atan2(Double(second.y - first.y), Double(second.x - first.x))
        guard angle.isFinite else { return }
        var local = context
        local.translateBy(x: center.x, y: center.y)
        local.rotate(by: .radians(angle))
        local.scaleBy(x: scale, y: scale)
        // Stroke widths are given in points; the context is scaled to metres.
        let lineWidth = outlineWidth / CGFloat(scale)
        for item in symbol.shapes {
            draw(item, lineWidth: lineWidth, in: local)
        }
    }

    private static func draw(_ shape: PlanSymbolShape, lineWidth: CGFloat, in context: GraphicsContext) {
        switch shape {
        case .rectangle(let rectangle):
            fill(path(for: rectangle), with: rectangle.fill, lineWidth: lineWidth, in: context)
        case .ellipse(let ellipse):
            fill(path(for: ellipse), with: ellipse.fill, lineWidth: lineWidth, in: context)
        case .line(let line):
            var path = Path()
            path.move(to: point(line.start))
            path.addLine(to: point(line.end))
            context.stroke(path, with: .color(outlineColor), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
        }
    }

    private static func fill(_ path: Path, with fill: PlanSymbolFill?, lineWidth: CGFloat, in context: GraphicsContext) {
        if let fill {
            let surface = fill.role.surface
            let color = PlacementItemRenderer.color(fill.color).opacity(surface.opacity)
            context.fill(path, with: .color(color))
        }
        context.stroke(path, with: .color(outlineColor), lineWidth: lineWidth)
    }

    /// The shape's path in the symbol's local space. A shape turned by `yaw` (the
    /// model's convention, local x towards `(cos yaw, -sin yaw)`) is turned by `-yaw` on
    /// screen, because plan z points down the screen.
    private static func path(for rectangle: PlanSymbolRectangle) -> Path {
        let box = CGRect(
            x: -rectangle.width / 2, y: -rectangle.depth / 2,
            width: rectangle.width, height: rectangle.depth
        )
        let base: Path = rectangle.cornerRadius > 0
            ? Path(roundedRect: box, cornerRadius: CGFloat(rectangle.cornerRadius))
            : Path(box)
        return base.applying(placement(center: rectangle.center, yaw: rectangle.yawRadians))
    }

    private static func path(for ellipse: PlanSymbolEllipse) -> Path {
        let box = CGRect(x: -ellipse.width / 2, y: -ellipse.depth / 2, width: ellipse.width, height: ellipse.depth)
        return Path(ellipseIn: box).applying(placement(center: ellipse.center, yaw: ellipse.yawRadians))
    }

    /// Turns by `-yaw` first, then moves to `center`.
    private static func placement(center: SIMD2<Double>, yaw: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: CGFloat(center.x), y: CGFloat(center.y)).rotated(by: CGFloat(-yaw))
    }

    private static func point(_ value: SIMD2<Double>) -> CGPoint {
        CGPoint(x: value.x, y: value.y)
    }
}
