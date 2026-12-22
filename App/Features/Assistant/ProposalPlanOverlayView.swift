import SwiftUI
import UIKit
import ScanSpaceKit

/// The proposed furniture on top of `FloorPlan2DView` (use inside `planOverlay`).
/// Problem areas are hatched; placements with problems get a thick dashed outline and a
/// warning glyph, so colour is never the only cue. The violation list names the same items.
///
/// Phase 7: Equatable over the proposal and the transform; with `.equatable()` its `body`
/// (shapes, symbols, hatched regions) runs once per proposal and plan size, not on every
/// evaluation of the plan around it. Symbols come from `PlanSymbolCache.shared`.
struct ProposalPlanOverlayView: View, Equatable {
    let preview: LayoutAssistantPreview
    let transform: PlanLayout.ViewTransform

    nonisolated static func == (lhs: ProposalPlanOverlayView, rhs: ProposalPlanOverlayView) -> Bool {
        lhs.transform == rhs.transform && lhs.preview == rhs.preview
    }

    var body: some View {
        let shapes = LayoutPlanOverlay.shapes(for: preview.resolved, transform: transform)
        let symbols = PlanSymbolCache.shared.symbols(for: shapes)
        let scale = transform.scale
        let violating = preview.violatingPlacementIDs
        let viewTransform = transform
        let regions = preview.report.violations
            .map { violation in violation.region.map { viewTransform.viewPoint($0) } }
            .filter { $0.count >= 3 }
        Canvas { context, _ in
            for region in regions { Self.drawRegion(region, in: context) }
            for shape in shapes {
                let symbol = shape.parametric.flatMap { symbols[$0] }
                Self.drawShape(shape, symbol: symbol, scale: scale, isViolating: violating.contains(shape.id), in: context)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Drawing

    private enum Style {
        static let violationWidth: CGFloat = 4
        static let hatchSpacing: CGFloat = 8
        /// Upper bound of hatch lines per region (16 000 pt of width plus height), so a
        /// placement proposed far outside the plan cannot stall drawing.
        static let maximumHatchLines: CGFloat = 2_000
        static let regionColor = Color.red
    }

    private static func drawRegion(_ points: [CGPoint], in context: GraphicsContext) {
        let path = polygon(points)
        context.fill(path, with: .color(Style.regionColor.opacity(0.18)))
        var clipped = context
        clipped.clip(to: path)
        clipped.stroke(hatchLines(in: path.boundingRect), with: .color(Style.regionColor.opacity(0.7)), lineWidth: 1)
        context.stroke(path, with: .color(Style.regionColor), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
    }

    /// Diagonal lines across `box`, `Style.hatchSpacing` apart. The number of lines is
    /// bounded, and a box that is not finite (a proposal with broken coordinates) gets none.
    private static func hatchLines(in box: CGRect) -> Path {
        var hatch = Path()
        let values = [box.minX, box.minY, box.width, box.height]
        guard values.allSatisfy(\.isFinite), box.width >= 0, box.height >= 0 else { return hatch }
        let wanted = ((box.width + box.height) / Style.hatchSpacing).rounded(.up)
        guard wanted.isFinite else { return hatch }
        let lineCount = Int(Swift.min(wanted, Style.maximumHatchLines))
        for index in 0..<lineCount {
            let x = box.minX - box.height + CGFloat(index) * Style.hatchSpacing
            hatch.move(to: CGPoint(x: x, y: box.maxY))
            hatch.addLine(to: CGPoint(x: x + box.height, y: box.minY))
        }
        return hatch
    }

    private static func drawShape(
        _ shape: PlacementShape,
        symbol: PlanSymbol?,
        scale: Double,
        isViolating: Bool,
        in context: GraphicsContext
    ) {
        // The same renderer as the editor, so the preview shows the same symbols.
        var drawn = shape
        drawn.isSelected = false
        PlacementItemRenderer.draw(drawn, symbol: symbol, scale: scale, in: context)
        guard isViolating else { return }
        PlacementItemRenderer.drawWarning(shape, outlineWidth: Style.violationWidth, in: context)
    }

    private static func polygon(_ points: [CGPoint]) -> Path {
        Path { path in
            guard points.count >= 2 else { return }
            path.addLines(points)
            path.closeSubpath()
        }
    }
}
