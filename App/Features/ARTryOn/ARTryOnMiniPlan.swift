import SwiftUI
import ScanSpaceKit

/// Where the corners land on the small plan. Pure.
enum ARTryOnMiniPlanLayout {
    /// Space around the outlines, for the numbered marks.
    static let padding: Double = 24

    /// Fits all `corners` into `size`; `nil` when there is nothing to fit or no room.
    static func transform(for corners: [PlanAlignmentCorner], in size: CGSize) -> PlanLayout.ViewTransform? {
        guard let bounds = PlanBounds(points: corners.map(\.point)) else { return nil }
        return PlanLayout.ViewTransform.fit(bounds: bounds, in: size, padding: padding)
    }

    /// The view point of every corner; empty when nothing can be drawn.
    static func points(
        for corners: [PlanAlignmentCorner], in size: CGSize
    ) -> [PlanAlignmentCorner.ID: CGPoint] {
        guard let mapping = transform(for: corners, in: size) else { return [:] }
        var result: [PlanAlignmentCorner.ID: CGPoint] = [:]
        for corner in corners { result[corner.id] = mapping.viewPoint(corner.point) }
        return result
    }

    /// The corner nearest to a tap, at most `reach` points away. Of corners at the same
    /// place (rooms that share one) the first in plan order wins.
    static func corner(
        at location: CGPoint, among corners: [PlanAlignmentCorner], in size: CGSize, reach: CGFloat
    ) -> PlanAlignmentCorner.ID? {
        let placed = points(for: corners, in: size)
        var best: (id: PlanAlignmentCorner.ID, distance: CGFloat)?
        for corner in corners {
            guard let point = placed[corner.id] else { continue }
            let distance = hypot(point.x - location.x, point.y - location.y)
            guard distance <= reach, distance < (best?.distance ?? CGFloat.infinity) else { continue }
            best = (id: corner.id, distance: distance)
        }
        return best?.id
    }
}

/// The room outlines with their corners: corner 1 is a navy disc with "1", corner 2 a dark
/// red square with "2", so they differ in colour, shape and number. A tap picks the nearest
/// corner; for VoiceOver every corner is a button of its own.
struct ARTryOnMiniPlan: View {
    let rooms: [FloorPlan.Room]
    let corners: [PlanAlignmentCorner]
    let firstID: PlanAlignmentCorner.ID?
    let secondID: PlanAlignmentCorner.ID?
    /// The wall for the second mark, when a wall is used instead of corner 2.
    let wall: ARTryOnViewModel.WallSegment?
    let hint: String
    let onSelect: (PlanAlignmentCorner.ID) -> Void

    private static let height: CGFloat = 150

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            ZStack(alignment: .topLeading) {
                drawing(size: size)
                    .contentShape(Rectangle())
                    .gesture(tapGesture(size: size))
                    .accessibilityHidden(true)
                cornerElements(points: ARTryOnMiniPlanLayout.points(for: corners, in: size))
            }
        }
        .frame(height: Self.height)
        .retroSunkenFrame(fill: RetroColor.window)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ARTryOnTexts.miniPlanLabel)
    }

    private func tapGesture(size: CGSize) -> some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                let nearest = ARTryOnMiniPlanLayout.corner(
                    at: value.location, among: corners, in: size, reach: RetroMetrics.minimumHitTarget
                )
                if let nearest { onSelect(nearest) }
            }
    }

    private func drawing(size: CGSize) -> some View {
        let painter = ARTryOnMiniPlanPainter(
            transform: ARTryOnMiniPlanLayout.transform(for: corners, in: size),
            outlines: rooms.map(\.polygon),
            corners: corners.map(\.point),
            first: corners.first { $0.id == firstID }?.point,
            second: corners.first { $0.id == secondID }?.point,
            wall: wall
        )
        return Canvas { context, _ in painter.draw(in: context) }
            .frame(width: size.width, height: size.height)
    }

    /// One invisible VoiceOver button per corner. Touches go to the drawing below, where
    /// the nearest corner wins, so elements that overlap do not hide one another.
    private func cornerElements(points: [PlanAlignmentCorner.ID: CGPoint]) -> some View {
        ForEach(corners) { corner in
            if let point = points[corner.id] {
                let isFirst = corner.id == firstID
                let isSecond = corner.id == secondID
                Color.clear
                    .frame(width: RetroMetrics.minimumHitTarget, height: RetroMetrics.minimumHitTarget)
                    // NOTE: As in `LayoutPlanEditorView`: hit testing is off, VoiceOver still
                    // finds the element. Verify on a device.
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel(ARTryOnTexts.cornerLabel(
                        index: corner.id.index, roomName: rooms.first { $0.id == corner.id.roomID }?.name
                    ))
                    .accessibilityValue(ARTryOnTexts.cornerValue(isFirst: isFirst, isSecond: isSecond))
                    .accessibilityHint(hint)
                    .accessibilityAddTraits(isFirst || isSecond ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { onSelect(corner.id) }
                    // Last, so the element's frame is the corner's and not the whole plan's.
                    .position(point)
            }
        }
    }
}

/// Draws the small plan.
private struct ARTryOnMiniPlanPainter {
    let transform: PlanLayout.ViewTransform?
    let outlines: [[PlanPoint]]
    let corners: [PlanPoint]
    let first: PlanPoint?
    let second: PlanPoint?
    let wall: ARTryOnViewModel.WallSegment?

    private enum Style {
        static let outlineWidth: CGFloat = 2
        static let wallWidth: CGFloat = 6
        static let wallDash: [CGFloat] = [8, 4]
        static let dotSide: CGFloat = 8
        static let markSide: CGFloat = 24
    }

    func draw(in context: GraphicsContext) {
        guard let transform else { return }
        for outline in outlines {
            var path = Path()
            path.addLines(outline.filter { $0.x.isFinite && $0.z.isFinite }.map { transform.viewPoint($0) })
            path.closeSubpath()
            context.stroke(path, with: .color(RetroColor.text), lineWidth: Style.outlineWidth)
        }
        if let wall {
            var path = Path()
            path.move(to: transform.viewPoint(wall.start))
            path.addLine(to: transform.viewPoint(wall.end))
            context.stroke(
                path,
                with: .color(RetroColor.errorText),
                style: StrokeStyle(lineWidth: Style.wallWidth, dash: Style.wallDash)
            )
        }
        for corner in corners {
            let dot = Path(square(around: transform.viewPoint(corner), side: Style.dotSide))
            context.fill(dot, with: .color(RetroColor.window))
            context.stroke(dot, with: .color(RetroColor.text), lineWidth: Style.outlineWidth)
        }
        if let first {
            let point = transform.viewPoint(first)
            let shape = Path(ellipseIn: square(around: point, side: Style.markSide))
            mark(shape, number: "1", at: point, color: RetroColor.selection, in: context)
        }
        if let second {
            let point = transform.viewPoint(second)
            let shape = Path(square(around: point, side: Style.markSide))
            mark(shape, number: "2", at: point, color: RetroColor.errorText, in: context)
        }
    }

    private func mark(_ shape: Path, number: String, at point: CGPoint, color: Color, in context: GraphicsContext) {
        context.fill(shape, with: .color(color))
        let text = Text(number).font(.caption.weight(.bold)).foregroundStyle(RetroColor.selectionText)
        context.draw(text, at: point)
    }

    private func square(around center: CGPoint, side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }
}

#Preview("Small plan") {
    let room = FloorPlan.Room(name: "Living room", polygon: [
        PlanPoint(x: 0, z: 0), PlanPoint(x: 5, z: 0), PlanPoint(x: 5, z: 3), PlanPoint(x: 0, z: 3),
    ])
    let corners = PlanAlignmentCorners.corners(in: FloorPlan(rooms: [room]))
    ARTryOnMiniPlan(
        rooms: [room],
        corners: corners,
        firstID: corners.first?.id,
        secondID: corners.last?.id,
        wall: nil,
        hint: "",
        onSelect: { _ in }
    )
    .padding()
    .background(RetroColor.face)
}
