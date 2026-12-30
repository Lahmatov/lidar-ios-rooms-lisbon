import UIKit
import ScanSpaceKit

/// One repeating cell of a tile or plank pattern: its real size and the rows of pieces in
/// it. Every row holds exactly one piece per cell width, so the cell repeats seamlessly.
struct FinishPatternLayout: Equatable {
    struct Row: Equatable {
        /// Where the row's piece starts, as a fraction (0..<1) of the cell width; the part
        /// past the right edge continues at the left one.
        var offset: Double
        /// Brightness factor of the piece, so neighbouring boards can be told apart.
        var shade: Double
    }

    /// Metres: along the rows, across the rows.
    var cellSize: SIMD2<Double>
    var rows: [Row]
    /// The pattern is turned by 45 degrees (by the material's texture transform; the
    /// image is the same).
    var isDiagonal: Bool

    /// `nil` for a plain surface and for piece sizes that cannot be drawn.
    /// The longer side of a piece runs along the rows, which are horizontal on walls and
    /// follow the plan's x axis on floors.
    init?(_ pattern: Scene3DSurfacePattern) {
        let sides: SIMD2<Double>
        switch pattern {
        case .plain:
            return nil
        case .tiles(let width, let length, let isStaggered, let isDiagonal):
            sides = SIMD2<Double>(width, length)
            rows = isStaggered ? [Row(offset: 0, shade: 1), Row(offset: 0.5, shade: 1)] : [Row(offset: 0, shade: 1)]
            self.isDiagonal = isDiagonal
        case .planks(let width, let length, let isDiagonal):
            sides = SIMD2<Double>(width, length)
            rows = [
                Row(offset: 0, shade: 1),
                Row(offset: 1.0 / 3, shade: 0.94),
                Row(offset: 2.0 / 3, shade: 0.97),
            ]
            self.isDiagonal = isDiagonal
        }
        guard sides.x.isFinite, sides.y.isFinite, sides.x > 0, sides.y > 0 else { return nil }
        let along = Swift.max(sides.x, sides.y)
        let across = Swift.min(sides.x, sides.y)
        cellSize = SIMD2<Double>(along, across * Double(rows.count))
    }
}

/// What a pattern image depends on. A diagonal pattern uses the image of the straight one.
struct FinishPatternImageKey: Hashable {
    let color: FurnitureColor
    let pattern: Scene3DSurfacePattern

    init(_ look: Scene3DSurfaceLook) {
        color = look.color
        switch look.pattern {
        case .plain:
            pattern = .plain
        case .tiles(let width, let length, let isStaggered, _):
            pattern = .tiles(width: width, length: length, isStaggered: isStaggered, isDiagonal: false)
        case .planks(let width, let length, _):
            pattern = .planks(width: width, length: length, isDiagonal: false)
        }
    }
}

/// Draws the repeating cell of a pattern as a small opaque image (no texture files).
@MainActor
enum FinishPatternImageRenderer {
    /// Pixels of the cell's longer side: at most 256 KB per image.
    static let longSidePixels: Double = 256
    /// Keeps extreme shapes (a 3 m by 1 cm strip) drawable.
    static let minimumSidePixels: Double = 16
    /// Display only; the estimate has its own joint width.
    static let jointWidthMeters: Double = 0.003
    /// A joint never takes more than this share of a piece's side (small mosaics).
    static let maximumJointFraction: Double = 0.2

    static func image(for layout: FinishPatternLayout, color: FurnitureColor) -> UIImage {
        let size = pixelSize(of: layout.cellSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let rowHeight = size.height / CGFloat(Swift.max(layout.rows.count, 1))
        let jointX = joint(sidePixels: size.width, pixelsPerMeter: Double(size.width) / layout.cellSize.x)
        let jointY = joint(sidePixels: rowHeight, pixelsPerMeter: Double(size.height) / layout.cellSize.y)
        let jointFill = ParametricSceneKitMaterials.uiColor(jointColor(for: color))
        let rowFills = layout.rows.map { ParametricSceneKitMaterials.uiColor(scaled(color, by: $0.shade)) }

        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            jointFill.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            for (index, row) in layout.rows.enumerated() {
                rowFills[index].setFill()
                let start = CGFloat(row.offset) * size.width
                let top = CGFloat(index) * rowHeight
                // The piece and the part of it that wraps around to the left edge.
                for x in [start, start - size.width] {
                    context.fill(CGRect(
                        x: x + jointX / 2, y: top + jointY / 2, width: size.width - jointX, height: rowHeight - jointY
                    ))
                }
            }
        }
    }

    /// The cell's image size: the longer side has `longSidePixels`.
    static func pixelSize(of cell: SIMD2<Double>) -> CGSize {
        let scale = longSidePixels / Swift.max(cell.x, cell.y)
        let width = Swift.max((cell.x * scale).rounded(), minimumSidePixels)
        let height = Swift.max((cell.y * scale).rounded(), minimumSidePixels)
        return CGSize(width: width, height: height)
    }

    /// Joints are darker than light pieces and lighter than dark ones.
    static func jointColor(for color: FurnitureColor) -> FurnitureColor {
        let brightness = 0.2126 * color.red + 0.7152 * color.green + 0.0722 * color.blue
        guard brightness < 0.3 else { return scaled(color, by: 0.72) }
        let lift = 0.25
        return FurnitureColor(red: color.red + lift, green: color.green + lift, blue: color.blue + lift)
    }

    private static func scaled(_ color: FurnitureColor, by factor: Double) -> FurnitureColor {
        FurnitureColor(red: color.red * factor, green: color.green * factor, blue: color.blue * factor)
    }

    /// At least one pixel, so the joint is drawn at all.
    private static func joint(sidePixels: CGFloat, pixelsPerMeter: Double) -> CGFloat {
        let wanted = Swift.max(jointWidthMeters * pixelsPerMeter, 1)
        return CGFloat(Swift.min(wanted, Double(sidePixels) * maximumJointFraction))
    }
}
