import SwiftUI
import ScanSpaceKit

/// A `RetroPixelIcon` drawn in one `Canvas`: every grid cell is a filled square on whole
/// device pixels (no smoothing, no strokes), so the icon stays crisp at any size. Purely
/// decorative: it is hidden from accessibility, and the control or label around it carries
/// the name (`RetroMessageIcon` adds the kind's label).
struct RetroPixelIconView: View {
    let icon: RetroPixelIcon
    /// The drawn side in points; small icons use `RetroMetrics.iconSide`, large ones
    /// `RetroMetrics.largeIconSide`. Callers scale it with `@ScaledMetric` where it should
    /// follow Dynamic Type.
    var side: CGFloat = RetroMetrics.iconSide

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let icon = self.icon
        let scale = Double(displayScale)
        Canvas(opaque: false, rendersAsynchronously: false) { context, size in
            let cells = RetroPixelIcon.side
            let cellWidth = Double(size.width) / Double(cells)
            let cellHeight = Double(size.height) / Double(cells)
            for row in 0..<cells {
                for column in 0..<cells {
                    guard let color = icon.color(row: row, column: column) else { continue }
                    let rect = Self.cellRect(
                        row: row, column: column, cellWidth: cellWidth, cellHeight: cellHeight, scale: scale
                    )
                    context.fill(Path(rect), with: .color(Color(retro: color)))
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    /// The rectangle of one cell with its edges rounded to device pixels, so neighbouring
    /// cells share an edge exactly (no gaps, no overlaps).
    static func cellRect(
        row: Int, column: Int, cellWidth: Double, cellHeight: Double, scale: Double
    ) -> CGRect {
        let safeScale: Double = scale.isFinite && scale > 0 ? scale : 1
        func snapped(_ value: Double) -> Double { (value * safeScale).rounded() / safeScale }
        let left = snapped(Double(column) * cellWidth)
        let right = snapped(Double(column + 1) * cellWidth)
        let top = snapped(Double(row) * cellHeight)
        let bottom = snapped(Double(row + 1) * cellHeight)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

#Preview("Pixel icons") {
    VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
        HStack {
            ForEach(RetroPixelIcon.all, id: \.name) { icon in
                RetroPixelIconView(icon: icon)
            }
        }
        HStack {
            ForEach(RetroPixelIcon.all, id: \.name) { icon in
                RetroPixelIconView(icon: icon, side: RetroMetrics.largeIconSide)
            }
        }
    }
    .padding(RetroMetrics.screenMargin)
    .background(RetroColor.face)
}
