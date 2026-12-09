import SwiftUI
import ScanSpaceKit

extension RetroRect {
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

/// A filled box with a 3D border: one `Canvas`, a handful of filled strips. No strokes,
/// blur, shadows or materials, so it costs almost nothing to draw.
struct RetroBevelBackground: View {
    var style: RetroBevelStyle
    /// `nil` draws the border only.
    var fill: Color?

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let style = self.style
        let fill = self.fill
        let line = PixelAlignment.lineWidth(points: Double(RetroMetrics.lineWidth), scale: Double(displayScale))
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            if let fill {
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(fill))
            }
            let edges = RetroBevelGeometry.edges(
                width: Double(size.width), height: Double(size.height), lineWidth: line, style: style
            )
            for edge in edges {
                context.fill(Path(edge.rect.cgRect), with: .color(RetroColor.tone(edge.tone)))
            }
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Draws a bevel behind the view. The view must keep its content off the border:
    /// pad by `retroBorderWidth(_:)` or use a component that does.
    func retroBevel(_ style: RetroBevelStyle = .raised, fill: Color? = RetroColor.face) -> some View {
        background { RetroBevelBackground(style: style, fill: fill) }
    }
}

/// Border thickness of `style` in points (before pixel snapping).
func retroBorderWidth(_ style: RetroBevelStyle) -> CGFloat {
    CGFloat(style.lineCount) * RetroMetrics.lineWidth
}
